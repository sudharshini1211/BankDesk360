/**
 * TruIdDigiLockerService
 * Story: KYC via DigiLocker (TruID) - plan story, not in Jira. A second KYC route beside OCR (A25).
 *
 * How DigiLocker KYC works (the customer must be present and give consent):
 *   1. startSession    -> TruID "initiate" returns a DigiLocker link; we keep its "state" on the application.
 *   2. The customer opens the link, signs in to DigiLocker and allows sharing PAN + Aadhaar.
 *      DigiLocker sends the browser back to our redirect URL with ?code=...&codeVerifier=...&state=...
 *   3. completeSession -> takes that callback URL, checks the state, calls "complete" (code -> reference_key),
 *      then fetches PAN and Aadhaar with the reference_key, compares name / date of birth / numbers with the
 *      application and saves the result in the same KYC result fields as OCR (masked PAN, Aadhaar last 4 only).
 *
 * Who calls it:
 *   - Screen flows BD360_DigiLocker_Verify ("Verify with DigiLocker") and BD360_DigiLocker_Complete
 *     ("Complete DigiLocker") on the ApplicationForm page - one invocable action with step = Start / Complete.
 *   - Phase 3A portal form (later) - same methods.
 *
 * Rules:
 *   - Nothing is called while TruID_Setting Default.Use_DigiLocker__c is off.
 *   - Retries (429 / 502 / 503 / timeout, max 3) and logging are done by TruIdDigiLockerClient.
 *   - Consent declined, state mismatch or an expired session: no retry, the application stays as it was and
 *     the message tells the officer / customer to start again.
 *   - Mock TruID (TruID_Setting "Mock" profile, A65): the mock has no initiate / complete / PAN calls.
 *       blank Initiate path -> no call: the "link" is our own redirect URL with a mock code + state, so the officer
 *                              can open it and paste it back exactly like a real DigiLocker callback;
 *       blank Complete path -> no call: the saved state is sent as the DigiLocker token;
 *       blank PAN path      -> PAN is not fetched; the PAN result already on the application is used.
 *   - No Match without a verified PAN (user decision 3 Dec, A66): Aadhaar verified + PAN not checked yet ->
 *     KYC stays Pending with "PAN still needs to be checked".
 *   - Privacy: only name, masked PAN, Aadhaar last 4 and match flags are saved. Photo, PDF, address, DOB and
 *     full numbers stay in memory only and are never saved (DigiLocker live-test privacy rule).
 */
public with sharing class TruIdDigiLockerService {

    public static final String STEP_START = 'Start';
    public static final String STEP_COMPLETE = 'Complete';

    /** Input from Flow. */
    public class Request {
        @InvocableVariable(label='Step' description='Start = create the DigiLocker link; Complete = read the callback URL and fetch PAN + Aadhaar.' required=true)
        public String step;
        @InvocableVariable(label='Application Form Id' required=true)
        public Id applicationId;
        @InvocableVariable(label='Customer consent given' description='Start only: the customer is present and agrees to share PAN and Aadhaar from DigiLocker.')
        public Boolean consentGiven;
        @InvocableVariable(label='Callback URL' description='Complete only: the full address DigiLocker sent the customer back to (contains code, codeVerifier and state).')
        public String callbackUrl;
    }

    /** Output to Flow (shown by digiLockerLink and truIdKycResult). */
    public class Result {
        @InvocableVariable(label='Success') public Boolean success = false;
        @InvocableVariable(label='Application Number') public String applicationName;
        @InvocableVariable(label='KYC Method') public String kycMethod = 'DigiLocker';
        @InvocableVariable(label='DigiLocker Link') public String digiLockerUrl;
        @InvocableVariable(label='Link Valid Minutes') public Integer linkValidMinutes;
        @InvocableVariable(label='PAN Status') public String panStatus;
        @InvocableVariable(label='Aadhaar Status') public String aadhaarStatus;
        @InvocableVariable(label='Name on Document') public String ocrName;
        @InvocableVariable(label='Masked PAN') public String maskedPan;
        @InvocableVariable(label='Aadhaar Last 4') public String aadhaarLast4;
        @InvocableVariable(label='Name Match') public Boolean nameMatch;
        @InvocableVariable(label='DOB Match') public Boolean dobMatch;
        @InvocableVariable(label='Retry Count') public Integer retryCount = 0;
        @InvocableVariable(label='Max Retries') public Integer maxRetries = 3;
        @InvocableVariable(label='Error Message') public String errorMessage;
        @InvocableVariable(label='Checked On') public Datetime checkedOn;
        @InvocableVariable(label='KYC Status') public String kycStatus;
    }

    /** What happened to one fetched document (kept in memory only). */
    private class DocumentOutcome {
        String status;
        String name;
        String maskedNumber;
        String lastFour;
        Boolean nameMatch = false;
        Boolean dobMatch = false;
        String error;
        Integer retriesUsed = 0;
        Boolean skipped = false;   // true when this document is not fetched (no path in the setting)
    }

    /**
     * Flow entry point. Handles ONE application per call (the screen flow always sends one):
     * a second request would need a callout after the first one's save, which Salesforce does not allow.
     */
    @InvocableMethod(label='BD360: DigiLocker KYC' description='Start = DigiLocker link; Complete = fetch PAN + Aadhaar from DigiLocker via TruID and save the KYC result. Retries 429/502/503/timeouts (max 3).' callout=true)
    public static List<Result> run(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Integer i = 0; i < requests.size(); i++) {
            Request request = requests[i];
            if (i > 0) {
                Result skipped = new Result();
                skipped.errorMessage = 'Only one application can be checked at a time.';
                results.add(skipped);
            } else if (request.step == STEP_COMPLETE) {
                results.add(completeSession(request.applicationId, request.callbackUrl));
            } else {
                results.add(startSession(request.applicationId, request.consentGiven == true));
            }
        }
        return results;
    }

    // ------------------------------------------------------------------ Start

    /** Step 1: asks TruID for a DigiLocker link and remembers its state on the application. */
    public static Result startSession(Id applicationId, Boolean consentGiven) {
        TruID_Setting__mdt setting = TruIdKycService.getSetting();
        ApplicationForm application = loadApplication(applicationId);
        Result result = newResult(application, setting);
        if (!checkReady(result, application, setting)) {
            return result;
        }
        if (!consentGiven) {
            result.errorMessage = 'The customer must agree to share PAN and Aadhaar from DigiLocker before the link is created.';
            return result;
        }

        // Our own random state; DigiLocker echoes it back in the callback URL
        String state = 'BD360' + EncodingUtil.convertToHex(Crypto.generateAesKey(128));

        // Mock TruID has no "initiate": build the consent link ourselves (no call, nothing to log)
        if (String.isBlank(setting.DigiLocker_Initiate_Path__c)) {
            result.success = true;
            result.digiLockerUrl = setting.DigiLocker_Redirect_URL__c + '?code=MOCKCONSENT&state=' + state;
            result.linkValidMinutes = 10;
            saveAll(new ApplicationForm(Id = application.Id, DigiLocker_Session_Id__c = state, OCR_Error__c = null),
                new List<Integration_Log__c>(), result);
            return result;
        }
        Map<String, Object> body = new Map<String, Object>{
            'consent' => true,
            'consent_purpose' => setting.DigiLocker_Consent_Purpose__c,
            'redirect_url' => setting.DigiLocker_Redirect_URL__c,
            'state' => state
        };
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        TruIdDigiLockerClient.CallResult call = TruIdDigiLockerClient.send(setting.DigiLocker_Initiate_Path__c, body,
            'initiate | consent=true | redirect_url=' + setting.DigiLocker_Redirect_URL__c, application.Id, null, setting, logs);
        result.retryCount = call.retriesUsed;

        ApplicationForm row = new ApplicationForm(Id = application.Id);
        if (call.isSuccess() && call.data.get('url') != null) {
            result.success = true;
            result.digiLockerUrl = String.valueOf(call.data.get('url'));
            Integer seconds = call.data.get('expires_in') == null ? 600 : Integer.valueOf(call.data.get('expires_in'));
            result.linkValidMinutes = seconds / 60;
            row.DigiLocker_Session_Id__c = call.data.get('state') != null ? String.valueOf(call.data.get('state')) : state;
            row.OCR_Error__c = null;
        } else {
            result.errorMessage = describeFailure('start the DigiLocker session', call);
            row.OCR_Error__c = IntegrationLogger.shorten(result.errorMessage, 255);
        }
        saveAll(row, logs, result);
        return result;
    }

    // ------------------------------------------------------------------ Complete

    /** Step 3: reads the callback URL, gets the reference_key, fetches PAN + Aadhaar and saves the result. */
    public static Result completeSession(Id applicationId, String callbackUrl) {
        TruID_Setting__mdt setting = TruIdKycService.getSetting();
        ApplicationForm application = loadApplication(applicationId);
        Result result = newResult(application, setting);
        if (!checkReady(result, application, setting)) {
            return result;
        }

        // ---- 1. Read code / codeVerifier / state from the callback URL (no call yet)
        Map<String, String> params = readCallback(callbackUrl);
        if (params == null) {
            result.errorMessage = 'Paste the full address from the browser after DigiLocker (it starts with ' + setting.DigiLocker_Redirect_URL__c + ').';
            return result;
        }
        if (String.isNotBlank(params.get('error')) || String.isBlank(params.get('code'))) {
            result.errorMessage = 'The customer did not give consent in DigiLocker'
                + (String.isBlank(params.get('error')) ? '' : ' (' + params.get('error') + ')')
                + '. Nothing was fetched - start again with "Verify with DigiLocker".';
            saveAll(new ApplicationForm(Id = application.Id, OCR_Error__c = result.errorMessage), new List<Integration_Log__c>(), result);
            return result;
        }
        if (String.isBlank(application.DigiLocker_Session_Id__c) || params.get('state') != application.DigiLocker_Session_Id__c) {
            result.errorMessage = 'This DigiLocker callback does not belong to the current session of ' + application.Name
                + ' (it may be old or for another application). Start again with "Verify with DigiLocker".';
            return result;
        }

        // ---- 2. All callouts first: complete -> PAN -> Aadhaar
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        ApplicationForm row = new ApplicationForm(Id = application.Id, KYC_Method__c = 'DigiLocker');
        String referenceKey;
        Integer completeRetries = 0;
        if (String.isBlank(setting.DigiLocker_Complete_Path__c)) {
            // Mock TruID has no "complete": the session state itself is the DigiLocker token
            referenceKey = params.get('state');
        } else {
            Map<String, Object> completeBody = new Map<String, Object>{
                'code' => params.get('code'), 'code_verifier' => params.get('codeVerifier'), 'state' => params.get('state')
            };
            TruIdDigiLockerClient.CallResult completeCall = TruIdDigiLockerClient.send(setting.DigiLocker_Complete_Path__c,
                completeBody, 'complete | code=[redacted] | code_verifier=[redacted] | state=' + params.get('state'),
                application.Id, null, setting, logs);
            completeRetries = completeCall.retriesUsed;
            result.retryCount = completeCall.retriesUsed;
            if (!completeCall.isSuccess() || completeCall.data.get('reference_key') == null) {
                result.errorMessage = describeFailure('complete the DigiLocker session', completeCall);
                if (completeCall.statusCode == 400 || completeCall.statusCode == 404 || completeCall.statusCode == 422) {
                    result.errorMessage += ' The session may have expired or the link was already used - start again.';
                }
                row.OCR_Error__c = IntegrationLogger.shorten(result.errorMessage, 255);
                row.DigiLocker_Session_Id__c = null; // a DigiLocker session can be used once
                saveAll(row, logs, result);
                return result;
            }
            referenceKey = String.valueOf(completeCall.data.get('reference_key'));
        }
        Applicant person = loadApplicant(application.Id);
        String tokenField = String.isBlank(setting.DigiLocker_Token_Field_Name__c) ? 'reference_key' : setting.DigiLocker_Token_Field_Name__c;
        String scenario = digiLockerScenario(TruIdKycService.scenarioLetter(application.Identity_Number__c));

        DocumentOutcome pan = new DocumentOutcome();
        pan.skipped = true;
        if (String.isNotBlank(setting.DigiLocker_PAN_Path__c)) {
            Map<String, Object> panBody = new Map<String, Object>{ tokenField => referenceKey };
            panBody.putAll(TruIdKycService.applicantFields(setting, person,
                application.Identity_Type__c == 'PAN' ? application.Identity_Number__c : null, scenario));
            pan = readDocument(TruIdDocumentFinder.PAN, TruIdDigiLockerClient.send(setting.DigiLocker_PAN_Path__c,
                panBody, 'pan | ' + tokenField + '=[redacted]', application.Id, TruIdDocumentFinder.PAN, setting, logs), application, person);
        }
        Map<String, Object> aadhaarBody = new Map<String, Object>{ tokenField => referenceKey };
        aadhaarBody.putAll(TruIdKycService.applicantFields(setting, person, application.Aadhaar_Last4__c, scenario));
        DocumentOutcome aadhaar = readDocument(TruIdDocumentFinder.AADHAAR, TruIdDigiLockerClient.send(setting.DigiLocker_Aadhaar_Path__c,
            aadhaarBody, 'aadhaar | ' + tokenField + '=[redacted]', application.Id, TruIdDocumentFinder.AADHAAR, setting, logs), application, person);

        // ---- 3. Result fields (masked / last 4 only) and the KYC decision
        row.DigiLocker_Session_Id__c = null;
        if (!pan.skipped) {
            row.PAN_OCR_Status__c = pan.status;
            row.OCR_PAN_Number__c = pan.maskedNumber;
        }
        row.Aadhaar_OCR_Status__c = aadhaar.status;
        row.OCR_Name__c = IntegrationLogger.shorten(String.isNotBlank(pan.name) ? pan.name : aadhaar.name, 120);
        row.OCR_Aadhaar_Last4__c = aadhaar.lastFour;
        row.OCR_Name_Match__c = TruIdKycService.namesMatch(row.OCR_Name__c, person);
        row.OCR_DOB_Match__c = pan.dobMatch || aadhaar.dobMatch;
        row.OCR_Checked_On__c = System.now();
        row.OCR_Retry_Count__c = Math.max(completeRetries, Math.max(pan.retriesUsed, aadhaar.retriesUsed));
        List<String> errors = new List<String>();
        for (DocumentOutcome outcome : new List<DocumentOutcome>{ pan, aadhaar }) {
            if (outcome.error != null) {
                errors.add(outcome.error);
            }
        }
        row.OCR_Error__c = errors.isEmpty() ? null : IntegrationLogger.shorten(String.join(errors, ' | '), 255);

        Boolean rate = false;
        if (application.Status__c == 'Submitted') {
            // A skipped PAN (mock TruID has no PAN call) uses the PAN result already on the application (A66)
            String panStatus = pan.skipped ? application.PAN_OCR_Status__c : pan.status;
            String decision = TruIdKycService.decideWithPan(panStatus, aadhaar.status);
            if ((!pan.skipped && isProblem(pan.status)) || isProblem(aadhaar.status)) {
                row.KYC_Status__c = 'Failed';
            } else if (decision == null) {
                // Aadhaar verified, PAN not checked yet: no Match without the PAN (user decision 3 Dec)
                row.KYC_Status__c = 'Pending';
                row.OCR_Error__c = TruIdKycService.PAN_STILL_NEEDED;
            } else {
                row.KYC_Status__c = 'Completed';
                // Both verified = Match; anything else = a person decides (same rule as OCR, A19)
                row.KYC_Result__c = decision;
                row.PEP_Flag__c = false;
                row.KYC_Checked_On__c = System.now();
                rate = true;
            }
        }

        result.success = true;
        result.panStatus = pan.status;
        result.aadhaarStatus = aadhaar.status;
        result.ocrName = row.OCR_Name__c;
        result.maskedPan = row.OCR_PAN_Number__c;
        result.aadhaarLast4 = row.OCR_Aadhaar_Last4__c;
        result.nameMatch = row.OCR_Name_Match__c;
        result.dobMatch = row.OCR_DOB_Match__c;
        result.retryCount = row.OCR_Retry_Count__c.intValue();
        result.errorMessage = row.OCR_Error__c;
        result.checkedOn = row.OCR_Checked_On__c;
        result.kycStatus = row.KYC_Status__c != null ? row.KYC_Status__c : application.KYC_Status__c;

        // ---- 4. Save (after every callout), then risk rating (BBB-20) when KYC is complete
        saveAll(row, logs, result);
        if (rate && result.success) {
            RiskRatingService.rateApplications(new Set<Id>{ application.Id });
        }
        return result;
    }

    /** Turns one fetch answer into a document outcome (compares, masks, never keeps photo / PDF / address). */
    private static DocumentOutcome readDocument(String documentType, TruIdDigiLockerClient.CallResult call,
                                                ApplicationForm application, Applicant person) {
        DocumentOutcome outcome = new DocumentOutcome();
        outcome.retriesUsed = call.retriesUsed;
        if (!call.isSuccess()) {
            if (call.statusCode == 404) {
                outcome.status = TruIdKycService.MISSING;
                outcome.error = documentType + ' is not in the customer\'s DigiLocker. Use "Upload PAN and Aadhaar" instead.';
            } else if (call.limitReached) {
                outcome.status = TruIdKycService.UNREADABLE;
                outcome.error = documentType + ': retry limit reached (' + call.retriesUsed + ' of ' + call.retriesUsed + ') - ' + call.message;
            } else {
                outcome.status = TruIdKycService.ERROR_STATUS;
                outcome.error = describeFailure('fetch the ' + documentType, call);
            }
            return outcome;
        }

        outcome.name = call.data.get('name') == null ? null : String.valueOf(call.data.get('name'));
        outcome.nameMatch = TruIdKycService.namesMatch(outcome.name, person);
        Date documentDob = parseDate(call.data.get('dob') == null ? null : String.valueOf(call.data.get('dob')));
        outcome.dobMatch = documentDob != null && person != null && documentDob == person.BirthDate;
        List<String> differences = new List<String>();
        if (!outcome.nameMatch) {
            differences.add('name');
        }
        if (documentDob != null && person != null && person.BirthDate != null && !outcome.dobMatch) {
            differences.add('date of birth');
        }

        if (documentType == TruIdDocumentFinder.PAN) {
            String panNumber = call.data.get('pan_number') == null ? '' : String.valueOf(call.data.get('pan_number'));
            outcome.maskedNumber = String.isBlank(panNumber) ? null : TruIdDigiLockerClient.maskPan(panNumber);
            if (application.Identity_Type__c == 'PAN' && String.isNotBlank(application.Identity_Number__c) && String.isNotBlank(panNumber)
                && !TruIdKycService.numbersMatch(application.Identity_Number__c, panNumber)) {
                differences.add('PAN number');
            }
        } else {
            Object aadhaarValue = call.data.get('aadhaar_number') != null ? call.data.get('aadhaar_number') : call.data.get('aadhaar_masked');
            String aadhaarNumber = aadhaarValue == null ? '' : String.valueOf(aadhaarValue);
            outcome.lastFour = String.isBlank(aadhaarNumber) ? null : TruIdDigiLockerClient.lastFourDigits(aadhaarNumber);
            if (String.isNotBlank(application.Aadhaar_Last4__c) && String.isNotBlank(outcome.lastFour)
                && application.Aadhaar_Last4__c != outcome.lastFour) {
                differences.add('Aadhaar last 4 digits');
            }
        }
        outcome.status = differences.isEmpty() ? TruIdKycService.VERIFIED : TruIdKycService.MISMATCH;
        outcome.error = differences.isEmpty() ? null
            : documentType + ' (DigiLocker): ' + String.join(differences, ', ') + ' does not match the application.';
        return outcome;
    }

    // ------------------------------------------------------------------ helpers

    /** Mock DigiLocker scenario for a simulator letter: X = consent missing, M = not found, F = error, else success. */
    @TestVisible
    private static String digiLockerScenario(String letter) {
        if (letter == 'X') {
            return 'not_authorized';
        }
        if (letter == 'M') {
            return 'not_found';
        }
        return letter == 'F' ? 'error' : 'success';
    }

    /** Refuses when the switch is off or the application is missing. */
    private static Boolean checkReady(Result result, ApplicationForm application, TruID_Setting__mdt setting) {
        if (application == null) {
            result.errorMessage = 'Application not found.';
            return false;
        }
        if (setting.Use_DigiLocker__c != true) {
            result.errorMessage = 'DigiLocker is switched off (TruID Setting "Use DigiLocker"). No call was made.';
            return false;
        }
        return true;
    }

    /** Reads code, codeVerifier, state and error from the callback URL. Returns null when it is not a URL. */
    @TestVisible
    private static Map<String, String> readCallback(String callbackUrl) {
        if (String.isBlank(callbackUrl) || !callbackUrl.trim().startsWithIgnoreCase('https://') || !callbackUrl.contains('?')) {
            return null;
        }
        Map<String, String> params = new Map<String, String>();
        for (String pair : callbackUrl.trim().substringAfter('?').substringBefore('#').split('&')) {
            String key = EncodingUtil.urlDecode(pair.substringBefore('='), 'UTF-8');
            params.put(key, EncodingUtil.urlDecode(pair.substringAfter('='), 'UTF-8'));
        }
        return params;
    }

    /** PAN dates come as yyyy-MM-dd, Aadhaar dates as dd-MM-yyyy. Returns null when unreadable. */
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
    @TestVisible
    private static String describeFailure(String whatWeTried, TruIdDigiLockerClient.CallResult call) {
        if (call.calloutError != null) {
            return 'Could not ' + whatWeTried + ': no answer from TruID (' + call.calloutError + ').';
        }
        String text = 'Could not ' + whatWeTried + ': HTTP ' + call.statusCode
            + (call.reason == null ? '' : ' ' + call.reason) + (call.message == null ? '' : ' - ' + call.message);
        if (call.reason == 'NO_ACTIVE_SUBSCRIPTION') {
            text += ' Request the DigiLocker API in the TruID dashboard.';
        } else if (call.statusCode == 401) {
            text += ' Check the ApiKey / Password in the External Credential BD360_TruID.';
        } else if (call.statusCode == 403) {
            text += ' (TruID refused the request - IP allow-list or subscription.)';
        }
        if (call.limitReached) {
            text = 'Retry limit reached (' + call.retriesUsed + ' of ' + call.retriesUsed + '). ' + text;
        }
        return text;
    }

    /** Error, missing document or never fetched = no KYC result. */
    private static Boolean isProblem(String status) {
        return status == null || status == TruIdKycService.ERROR_STATUS || status == TruIdKycService.MISSING;
    }

    /** Saves the application row and the logs; a save error is shown in the result. */
    private static void saveAll(ApplicationForm row, List<Integration_Log__c> logs, Result result) {
        Database.SaveResult saved = Database.update(row, false);
        if (!saved.isSuccess()) {
            result.success = false;
            result.errorMessage = 'Result could not be saved on the application: ' + saved.getErrors()[0].getMessage();
        }
        IntegrationLogger.saveLogs(logs);
    }

    private static ApplicationForm loadApplication(Id applicationId) {
        List<ApplicationForm> rows = [
            SELECT Id, Name, Status__c, KYC_Status__c, Identity_Type__c, Identity_Number__c, Aadhaar_Last4__c, DigiLocker_Session_Id__c,
                   PAN_OCR_Status__c
            FROM ApplicationForm WHERE Id = :applicationId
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
