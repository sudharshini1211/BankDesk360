/**
 * TruIdOkycService
 * Story: KYC via Aadhaar OKYC (TruID) - plan story, not in Jira. A third KYC route beside OCR and DigiLocker (A65).
 *
 * How Aadhaar OKYC works (the customer must be present, their mobile is linked to Aadhaar):
 *   1. GenerateOtp: the officer types the customer's Aadhaar number -> TruID sends an OTP to the linked mobile
 *      and returns a session_id. The session id stays in the screen flow only (it is not saved).
 *   2. VerifyOtp:   the customer reads the OTP out / types it -> TruID returns the e-KYC data (name, DOB, masked
 *      Aadhaar). We compare name / DOB / Aadhaar last 4 with the application and save the result in the same
 *      KYC result fields as OCR and DigiLocker, with KYC Method = OKYC.
 *   OKYC checks the Aadhaar only. A Match also needs a verified PAN (user decision 3 Dec, A66): when the PAN has
 *   not been checked yet, KYC stays Pending with "PAN still needs to be checked" (then run TruID KYC Check).
 *
 * Who calls it: screen flow BD360_TruID_OKYC ("Verify with Aadhaar OTP" quick action on the ApplicationForm).
 *
 * Rules:
 *   - Nothing is called while TruID_Setting Default.Use_OKYC__c is off.
 *   - Retries (429 / 502 / 503 / timeout, max 3) and redacted logging are done by TruIdDigiLockerClient.
 *   - Wrong OTP, expired session, Aadhaar without a linked mobile: no retry, a clear message instead.
 *   - Privacy: the full Aadhaar number and the OTP are never saved or logged (only "XXXX XXXX 1234").
 *     Only the name, Aadhaar last 4 and match flags are saved; address and gender stay in memory only.
 */
public with sharing class TruIdOkycService {

    public static final String SERVICE_NAME = 'TruID OKYC';
    public static final String STEP_GENERATE = 'GenerateOtp';
    public static final String STEP_VERIFY = 'VerifyOtp';

    /** Input from Flow. */
    public class Request {
        @InvocableVariable(label='Step' description='GenerateOtp = send the OTP; VerifyOtp = check the OTP and save the result.' required=true)
        public String step;
        @InvocableVariable(label='Application Form Id' required=true)
        public Id applicationId;
        @InvocableVariable(label='Customer consent given' description='GenerateOtp only: the customer is present and agrees to Aadhaar e-KYC.')
        public Boolean consentGiven;
        @InvocableVariable(label='Aadhaar Number' description='GenerateOtp only: 12 digits, spaces allowed. Never saved.')
        public String aadhaarNumber;
        @InvocableVariable(label='Session Id' description='VerifyOtp only: the session id GenerateOtp returned.')
        public String sessionId;
        @InvocableVariable(label='OTP' description='VerifyOtp only: the OTP the customer received. Never saved.')
        public String otp;
    }

    /** Output to Flow (the result screen uses truIdKycResult). */
    public class Result {
        @InvocableVariable(label='Success') public Boolean success = false;
        @InvocableVariable(label='Application Number') public String applicationName;
        @InvocableVariable(label='KYC Method') public String kycMethod = 'OKYC';
        @InvocableVariable(label='Session Id') public String sessionId;
        @InvocableVariable(label='Masked Aadhaar') public String maskedAadhaar;
        @InvocableVariable(label='Message') public String message;
        @InvocableVariable(label='Aadhaar Status') public String aadhaarStatus;
        @InvocableVariable(label='Name on Aadhaar') public String ocrName;
        @InvocableVariable(label='Aadhaar Last 4') public String aadhaarLast4;
        @InvocableVariable(label='Name Match') public Boolean nameMatch;
        @InvocableVariable(label='DOB Match') public Boolean dobMatch;
        @InvocableVariable(label='Retry Count') public Integer retryCount = 0;
        @InvocableVariable(label='Max Retries') public Integer maxRetries = 3;
        @InvocableVariable(label='Error Message') public String errorMessage;
        @InvocableVariable(label='Checked On') public Datetime checkedOn;
        @InvocableVariable(label='KYC Status') public String kycStatus;
    }

    /**
     * Flow entry point. Handles ONE application per call (the screen flow always sends one):
     * a second request would need a callout after the first one's save, which Salesforce does not allow.
     */
    @InvocableMethod(label='BD360: Aadhaar OKYC' description='GenerateOtp = TruID sends an OTP to the Aadhaar-linked mobile; VerifyOtp = check the OTP, compare the e-KYC data with the application and save the result.' callout=true)
    public static List<Result> run(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Integer i = 0; i < requests.size(); i++) {
            Request request = requests[i];
            if (i > 0) {
                Result skipped = new Result();
                skipped.errorMessage = 'Only one application can be checked at a time.';
                results.add(skipped);
            } else if (request.step == STEP_VERIFY) {
                results.add(verifyOtp(request.applicationId, request.sessionId, request.otp));
            } else {
                results.add(generateOtp(request.applicationId, request.aadhaarNumber, request.consentGiven == true));
            }
        }
        return results;
    }

    // ------------------------------------------------------------------ Step 1

    /** Asks TruID to send an OTP. The Aadhaar number is checked locally first and never saved. */
    public static Result generateOtp(Id applicationId, String aadhaarNumber, Boolean consentGiven) {
        TruID_Setting__mdt setting = TruIdKycService.getSetting();
        ApplicationForm application = loadApplication(applicationId);
        Result result = newResult(application, setting);
        if (!checkReady(result, application, setting)) {
            return result;
        }
        if (!consentGiven) {
            result.errorMessage = 'The customer must agree to Aadhaar e-KYC before an OTP is sent.';
            return result;
        }
        // Postel's law: accept spaces and dashes, then insist on exactly 12 digits
        String digits = aadhaarNumber == null ? '' : aadhaarNumber.replaceAll('[^0-9]', '');
        if (digits.length() != 12) {
            result.errorMessage = 'Enter the 12-digit Aadhaar number.';
            return result;
        }

        String masked = maskAadhaar(digits);
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        TruIdDigiLockerClient.CallResult call = TruIdDigiLockerClient.send(SERVICE_NAME, setting.OKYC_Generate_OTP_Path__c,
            new Map<String, Object>{ 'aadhaar_number' => digits },
            'generate-otp | aadhaar_number=' + masked + ' (full number not logged)', application.Id, TruIdDocumentFinder.AADHAAR, setting, logs);
        result.retryCount = call.retriesUsed;
        result.maskedAadhaar = masked;

        if (call.isSuccess() && call.data.get('session_id') != null) {
            result.success = true;
            result.sessionId = String.valueOf(call.data.get('session_id'));
            result.message = 'OTP sent to the mobile number linked to Aadhaar ' + masked + '.';
        } else if (call.reason == 'MOBILE_NOT_LINKED') {
            result.errorMessage = 'No mobile number is linked to Aadhaar ' + masked
                + ', so no OTP can be sent. Use "Verify with DigiLocker" or upload PAN and Aadhaar instead.';
        } else {
            result.errorMessage = describeFailure('send the OTP', call);
        }
        IntegrationLogger.saveLogs(logs);
        return result;
    }

    // ------------------------------------------------------------------ Step 2

    /** Checks the OTP, compares the e-KYC data with the application and saves the result. */
    public static Result verifyOtp(Id applicationId, String sessionId, String otp) {
        TruID_Setting__mdt setting = TruIdKycService.getSetting();
        ApplicationForm application = loadApplication(applicationId);
        Result result = newResult(application, setting);
        if (!checkReady(result, application, setting)) {
            return result;
        }
        if (String.isBlank(sessionId)) {
            result.errorMessage = 'No OTP session. Start again with "Verify with Aadhaar OTP".';
            return result;
        }
        String cleanOtp = otp == null ? '' : otp.replaceAll('[^0-9]', '');
        if (String.isBlank(cleanOtp)) {
            result.errorMessage = 'Enter the OTP the customer received.';
            return result;
        }
        Applicant person = loadApplicant(application.Id);

        // ---- 1. The callout (before any save)
        Map<String, Object> body = new Map<String, Object>{ 'session_id' => sessionId, 'otp' => cleanOtp };
        body.putAll(TruIdKycService.applicantFields(setting, person, null, null));
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        TruIdDigiLockerClient.CallResult call = TruIdDigiLockerClient.send(SERVICE_NAME, setting.OKYC_Get_Result_Path__c, body,
            'get-result | session_id=[present] | otp=[redacted]', application.Id, TruIdDocumentFinder.AADHAAR, setting, logs);
        result.retryCount = call.retriesUsed;

        if (!call.isSuccess()) {
            if (call.reason == 'INVALID_OTP') {
                result.errorMessage = 'The OTP is not correct. Ask the customer to check the SMS and try again.';
            } else if (call.reason == 'SESSION_EXPIRED' || call.reason == 'INVALID_SESSION' || call.statusCode == 410) {
                result.errorMessage = 'The OTP session has expired. Start again with "Verify with Aadhaar OTP".';
            } else {
                result.errorMessage = describeFailure('verify the OTP', call);
            }
            IntegrationLogger.saveLogs(logs); // the application itself is not changed
            return result;
        }

        // ---- 2. Compare (address and gender are read but never saved)
        String name = call.data.get('name') == null ? null : String.valueOf(call.data.get('name'));
        String last4 = TruIdDigiLockerClient.lastFourDigits(
            call.data.get('aadhaar_masked') == null ? null : String.valueOf(call.data.get('aadhaar_masked')));
        Date documentDob = parseDate(call.data.get('dob') == null ? null : String.valueOf(call.data.get('dob')));
        Boolean nameMatch = TruIdKycService.namesMatch(name, person);
        Boolean dobMatch = documentDob != null && person != null && documentDob == person.BirthDate;

        List<String> differences = new List<String>();
        if (!nameMatch) {
            differences.add('name');
        }
        if (documentDob != null && person != null && person.BirthDate != null && !dobMatch) {
            differences.add('date of birth');
        }
        if (String.isNotBlank(application.Aadhaar_Last4__c) && String.isNotBlank(last4) && application.Aadhaar_Last4__c != last4) {
            differences.add('Aadhaar last 4 digits');
        }
        String status = differences.isEmpty() ? TruIdKycService.VERIFIED : TruIdKycService.MISMATCH;

        // ---- 3. Save the result fields and the KYC decision
        ApplicationForm row = new ApplicationForm(Id = application.Id, KYC_Method__c = 'OKYC');
        row.Aadhaar_OCR_Status__c = status;
        row.OCR_Name__c = IntegrationLogger.shorten(name, 120);
        row.OCR_Aadhaar_Last4__c = String.isBlank(last4) ? null : last4; // never the full number
        row.OCR_Name_Match__c = nameMatch;
        row.OCR_DOB_Match__c = dobMatch;
        row.OCR_Checked_On__c = System.now();
        row.OCR_Retry_Count__c = call.retriesUsed;
        row.OCR_Error__c = differences.isEmpty() ? null
            : IntegrationLogger.shorten('Aadhaar (OKYC): ' + String.join(differences, ', ') + ' does not match the application.', 255);

        Boolean rate = false;
        if (application.Status__c == 'Submitted') {
            String decision = TruIdKycService.decideWithPan(application.PAN_OCR_Status__c, status);
            if (decision == null) {
                // Aadhaar verified, PAN not checked yet: no Match without the PAN (user decision 3 Dec)
                row.KYC_Status__c = 'Pending';
                row.OCR_Error__c = TruIdKycService.PAN_STILL_NEEDED;
            } else {
                // Both verified = Match; a difference = a person decides (same rule as OCR, A19)
                row.KYC_Status__c = 'Completed';
                row.KYC_Result__c = decision;
                row.PEP_Flag__c = false;
                row.KYC_Checked_On__c = System.now();
                rate = true;
            }
        }

        result.success = true;
        result.aadhaarStatus = status;
        result.ocrName = row.OCR_Name__c;
        result.aadhaarLast4 = row.OCR_Aadhaar_Last4__c;
        result.nameMatch = nameMatch;
        result.dobMatch = dobMatch;
        result.errorMessage = row.OCR_Error__c;
        result.checkedOn = row.OCR_Checked_On__c;
        result.kycStatus = row.KYC_Status__c != null ? row.KYC_Status__c : application.KYC_Status__c;

        Database.SaveResult saved = Database.update(row, false);
        if (!saved.isSuccess()) {
            result.success = false;
            result.errorMessage = 'Result could not be saved on the application: ' + saved.getErrors()[0].getMessage();
            rate = false;
        }
        IntegrationLogger.saveLogs(logs);
        if (rate) {
            RiskRatingService.rateApplications(new Set<Id>{ application.Id });
        }
        return result;
    }

    // ------------------------------------------------------------------ helpers

    /** Refuses when the switch is off or the application is missing. */
    private static Boolean checkReady(Result result, ApplicationForm application, TruID_Setting__mdt setting) {
        if (application == null) {
            result.errorMessage = 'Application not found.';
            return false;
        }
        if (setting.Use_OKYC__c != true) {
            result.errorMessage = 'Aadhaar OKYC is switched off (TruID Setting "Use OKYC"). No call was made.';
            return false;
        }
        return true;
    }

    /** "XXXX XXXX 1234" from a 12-digit number. */
    @TestVisible
    private static String maskAadhaar(String digits) {
        return 'XXXX XXXX ' + digits.right(4);
    }

    /** yyyy-MM-dd or dd-MM-yyyy; null when unreadable. */
    @TestVisible
    private static Date parseDate(String value) {
        if (String.isBlank(value)) {
            return null;
        }
        try {
            List<String> parts = value.trim().left(10).split('[-/]');
            if (parts[0].length() == 4) {
                return Date.newInstance(Integer.valueOf(parts[0]), Integer.valueOf(parts[1]), Integer.valueOf(parts[2]));
            }
            return Date.newInstance(Integer.valueOf(parts[2]), Integer.valueOf(parts[1]), Integer.valueOf(parts[0]));
        } catch (Exception error) {
            return null;
        }
    }

    /** Plain-language message for a failed call. */
    private static String describeFailure(String whatWeTried, TruIdDigiLockerClient.CallResult call) {
        if (call.calloutError != null) {
            return 'Could not ' + whatWeTried + ': no answer from TruID (' + call.calloutError + ').';
        }
        String text = 'Could not ' + whatWeTried + ': HTTP ' + call.statusCode
            + (call.reason == null ? '' : ' ' + call.reason) + (call.message == null ? '' : ' - ' + call.message);
        if (call.limitReached) {
            text = 'Retry limit reached (' + call.retriesUsed + ' of ' + call.retriesUsed + '). ' + text;
        }
        return text;
    }

    private static ApplicationForm loadApplication(Id applicationId) {
        List<ApplicationForm> rows = [
            SELECT Id, Name, Status__c, KYC_Status__c, Aadhaar_Last4__c, PAN_OCR_Status__c FROM ApplicationForm WHERE Id = :applicationId
        ];
        return rows.isEmpty() ? null : rows[0];
    }

    private static Applicant loadApplicant(Id applicationId) {
        List<Applicant> people = [SELECT FirstName, LastName, BirthDate FROM Applicant WHERE ApplicationFormId = :applicationId LIMIT 1];
        return people.isEmpty() ? null : people[0];
    }

    private static Result newResult(ApplicationForm application, TruID_Setting__mdt setting) {
        Result result = new Result();
        result.applicationName = application == null ? null : application.Name;
        result.maxRetries = setting.Max_Retries__c == null ? 3 : setting.Max_Retries__c.intValue();
        result.kycStatus = application == null ? null : application.KYC_Status__c;
        return result;
    }
}
