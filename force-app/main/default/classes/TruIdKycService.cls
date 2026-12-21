/**
 * TruIdKycService
 * Story: KYC via TruID OCR (plan story, not in Jira) - builds on BBB-19, BBB-21, BBB-22
 *
 * What it does for each application:
 *   1. Finds the uploaded PAN and Aadhaar files (TruIdDocumentFinder).
 *      A missing file gives a clear error on the record and NO callout.
 *   2. Sends each file to TruID OCR (TruIdOcrClient) - one call per document.
 *   3. Compares the name and numbers TruID read with what the applicant typed.
 *   4. Saves the result fields on the ApplicationForm (masked PAN, only the last 4 Aadhaar
 *      digits - never the full Aadhaar number) and one Integration_Log__c row per call.
 *   5. Decides what happens next (retry table in PROJECT_DOCUMENTATION.md):
 *        - temporary problem (HTTP 408/429/500/502/503/504, timeout, matchStatus PENDING / IN_PROGRESS /
 *          UNABLE_TO_READ - even on HTTP 422) -> retried later by TruIdKycRetryJob, at most 3 times (Retry_Count__c 1..3)
 *        - retries used up -> "Retry limit reached" (+ "re-upload" advice), KYC Result = Manual Review
 *        - final answer -> both documents Verified = Match, otherwise Manual Review; then RiskRatingService
 *        - problem a retry cannot fix (400/401/403/404, 422 without a retryable matchStatus, missing file)
 *          -> KYC Status = Failed with a clear message
 *   All paths, headers, body field names, response keys and status values come from TruID_Setting__mdt
 *   (placeholder contract in docs/truid-ocr-api.md section 2).
 *
 * Who calls it:
 *   - Flow "BD360 Application Submitted" (async path) when TruID_Setting Default.Use_TruID__c = true
 *   - Screen flows "BD360 TruID KYC Check" and "BD360 Retry KYC" (quick actions)
 *   - TruIdKycRetryJob (automatic retries)
 *
 * Salesforce rule: callouts must happen BEFORE any record is saved in the same transaction,
 * so the code first makes all calls (keeping results in memory) and saves everything at the end.
 */
public with sharing class TruIdKycService {

    public static final String SERVICE_NAME = 'TruID OCR';

    // Our own result words for PAN_OCR_Status__c / Aadhaar_OCR_Status__c
    public static final String VERIFIED = 'Verified';
    public static final String MISMATCH = 'Mismatch';
    public static final String UNREADABLE = 'Unreadable';
    public static final String RETRYING = 'Retrying';
    public static final String ERROR_STATUS = 'Error';
    public static final String MISSING = 'Document Missing';

    // Files bigger than this are not sent (same limit as the portal upload)
    public static final Integer MAX_FILE_BYTES = 5 * 1024 * 1024;

    // Documents are always checked in this order (PAN first)
    private static final List<String> DOCUMENT_ORDER = new List<String>{ TruIdDocumentFinder.PAN, TruIdDocumentFinder.AADHAAR };

    // Tests use their own settings so they never depend on the values typed in Setup
    @TestVisible
    private static TruID_Setting__mdt testSetting;

    /** Input from Flow. */
    public class Request {
        @InvocableVariable(label='Application Form Id' required=true)
        public Id applicationId;

        @InvocableVariable(label='Start a new check' description='True = fresh check with retry count 0 (used when the application is submitted). Empty/false = a retry of the last check.')
        public Boolean startNewCheck;
    }

    /** Output to Flow (shown by the truIdKycResult LWC). */
    public class Result {
        @InvocableVariable(label='Application Number') public String applicationName;
        @InvocableVariable(label='PAN OCR Status') public String panStatus;
        @InvocableVariable(label='Aadhaar OCR Status') public String aadhaarStatus;
        @InvocableVariable(label='OCR Name') public String ocrName;
        @InvocableVariable(label='Masked PAN') public String maskedPan;
        @InvocableVariable(label='Aadhaar Last 4') public String aadhaarLast4;
        @InvocableVariable(label='Name Match') public Boolean nameMatch;
        @InvocableVariable(label='Retry Count') public Integer retryCount;
        @InvocableVariable(label='Max Retries') public Integer maxRetries;
        @InvocableVariable(label='Error Message') public String errorMessage;
        @InvocableVariable(label='Checked On') public Datetime checkedOn;
        @InvocableVariable(label='KYC Status') public String kycStatus;
        @InvocableVariable(label='Retry Scheduled') public Boolean retryScheduled;
    }

    /** What happened to one document (kept in memory until everything is saved). */
    private class DocumentOutcome {
        String status;
        String name;
        String documentNumber;
        String error;
        Boolean needsRetry = false;
    }

    /**
     * Flow entry point. Works out the retry number for each application, then runs the check.
     * Returns one Result per request, in the same order (Flow requires this).
     */
    @InvocableMethod(label='BD360: Run TruID KYC OCR' description='Reads the uploaded PAN and Aadhaar with TruID OCR, compares them with the application, saves the result, logs every call and retries temporary failures (max 3).' callout=true)
    public static List<Result> runCheck(List<Request> requests) {
        Map<Id, Integer> retryNumberByApp = new Map<Id, Integer>();
        Set<Id> retryIds = new Set<Id>();
        for (Request request : requests) {
            if (request.applicationId == null) {
                continue;
            }
            if (request.startNewCheck == true) {
                retryNumberByApp.put(request.applicationId, 0);
            } else {
                retryIds.add(request.applicationId);
            }
        }

        // A retry continues the counter of the last TruID call for that application
        Map<Id, Integer> lastRetry = latestRetryCounts(retryIds);
        for (Id applicationId : retryIds) {
            retryNumberByApp.put(applicationId, lastRetry.containsKey(applicationId) ? lastRetry.get(applicationId) + 1 : 0);
        }

        Map<Id, Result> resultById = checkApplications(retryNumberByApp, null);
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            Result result = resultById.get(request.applicationId);
            results.add(result != null ? result : new Result());
        }
        return results;
    }

    /**
     * Main logic, also used by TruIdKycRetryJob.
     * retryNumberByApp: application Id -> retry number for this run (0 = first call).
     * typesByApp: which documents to check per application (null = both PAN and Aadhaar).
     */
    public static Map<Id, Result> checkApplications(Map<Id, Integer> retryNumberByApp, Map<Id, Set<String>> typesByApp) {
        Map<Id, Result> results = new Map<Id, Result>();
        if (retryNumberByApp == null || retryNumberByApp.isEmpty()) {
            return results;
        }
        TruID_Setting__mdt setting = getSetting();
        Integer maxRetries = setting.Max_Retries__c == null ? 3 : setting.Max_Retries__c.intValue();

        // ---- 1. Read everything we need (queries are allowed before callouts)
        Map<Id, ApplicationForm> applications = new Map<Id, ApplicationForm>([
            SELECT Id, Name, Status__c, KYC_Status__c, Identity_Type__c, Identity_Number__c, Aadhaar_Last4__c,
                   PAN_OCR_Status__c, Aadhaar_OCR_Status__c, OCR_Name__c, OCR_PAN_Number__c, OCR_Aadhaar_Last4__c, KYC_Method__c
            FROM ApplicationForm
            WHERE Id IN :retryNumberByApp.keySet()
        ]);
        Map<Id, Applicant> applicantByApp = new Map<Id, Applicant>();
        for (Applicant person : [
            SELECT ApplicationFormId, FirstName, LastName, BirthDate FROM Applicant WHERE ApplicationFormId IN :applications.keySet()
        ]) {
            applicantByApp.put(person.ApplicationFormId, person);
        }

        List<ApplicationForm> applicationsToUpdate = new List<ApplicationForm>();
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        Set<Id> completedIds = new Set<Id>();
        Map<Id, Integer> nextRetryNumber = new Map<Id, Integer>();
        Map<Id, Set<String>> nextRetryTypes = new Map<Id, Set<String>>();

        // ---- 2. Call TruID (no DML inside this loop)
        for (ApplicationForm application : applications.values()) {
            Integer retryNumber = retryNumberByApp.get(application.Id);
            Applicant person = applicantByApp.get(application.Id);
            Result result = newResult(application, retryNumber, maxRetries);
            results.put(application.Id, result);

            // Never go past the limit (the Retry KYC button relies on this too)
            if (retryNumber > maxRetries) {
                result.retryCount = maxRetries;
                result.errorMessage = 'Retry limit reached (' + maxRetries + ' of ' + maxRetries + '). No new call was made; the application needs a manual review.';
                continue;
            }

            Set<String> types = (typesByApp != null && typesByApp.containsKey(application.Id))
                ? typesByApp.get(application.Id)
                : new Set<String>(DOCUMENT_ORDER);
            // Aadhaar already verified by Aadhaar OTP / DigiLocker: only the PAN still needs the OCR check (A66)
            Boolean aadhaarDoneElsewhere = application.Aadhaar_OCR_Status__c == VERIFIED
                && (application.KYC_Method__c == 'OKYC' || application.KYC_Method__c == 'DigiLocker');
            if (aadhaarDoneElsewhere && (typesByApp == null || !typesByApp.containsKey(application.Id))) {
                types = new Set<String>{ TruIdDocumentFinder.PAN };
            }
            Map<String, ContentVersion> files = TruIdDocumentFinder.findDocuments(application.Id);

            Map<String, DocumentOutcome> outcomes = new Map<String, DocumentOutcome>();
            for (String documentType : DOCUMENT_ORDER) {
                if (types.contains(documentType)) {
                    outcomes.put(documentType, checkDocument(documentType, files.get(documentType), application, person,
                                                             setting, retryNumber, maxRetries, logs));
                }
            }

            // ---- 3. Turn the outcomes into field values and the next step
            ApplicationForm row = buildUpdate(application, person, outcomes, retryNumber);
            String panStatus = row.PAN_OCR_Status__c != null ? row.PAN_OCR_Status__c : application.PAN_OCR_Status__c;
            String aadhaarStatus = row.Aadhaar_OCR_Status__c != null ? row.Aadhaar_OCR_Status__c : application.Aadhaar_OCR_Status__c;
            Boolean stillWaitingForKyc = application.Status__c == 'Submitted';

            Set<String> retryTypes = new Set<String>();
            for (String documentType : outcomes.keySet()) {
                if (outcomes.get(documentType).needsRetry) {
                    retryTypes.add(documentType);
                }
            }

            if (!retryTypes.isEmpty()) {
                // Temporary problem: try again later, only for the documents that need it
                nextRetryNumber.put(application.Id, retryNumber + 1);
                nextRetryTypes.put(application.Id, retryTypes);
                result.retryScheduled = true;
                if (stillWaitingForKyc) {
                    row.KYC_Status__c = 'Pending';
                }
            } else if (isProblem(panStatus) || isProblem(aadhaarStatus)) {
                // A retry cannot fix this (missing file, bad credentials, bad request)
                if (stillWaitingForKyc) {
                    row.KYC_Status__c = 'Failed';
                }
            } else if (stillWaitingForKyc) {
                // Both documents have a final answer -> KYC result, then risk rating (BBB-20)
                row.KYC_Status__c = 'Completed';
                row.KYC_Result__c = kycResultFor(panStatus, aadhaarStatus);
                if (!aadhaarDoneElsewhere) {
                    row.KYC_Method__c = 'OCR'; // otherwise keep OKYC / DigiLocker: that route checked the Aadhaar
                }
                row.PEP_Flag__c = false;          // OCR does not screen for PEP
                row.KYC_Checked_On__c = System.now();
                completedIds.add(application.Id);
            }

            applicationsToUpdate.add(row);
            fillResult(result, application, row, panStatus, aadhaarStatus);
        }

        // ---- 4. Save (after all callouts). allOrNone = false: an application locked by its
        //         approval must not stop the others; its error is shown in the result instead.
        Database.SaveResult[] saveResults = Database.update(applicationsToUpdate, false);
        for (Integer i = 0; i < saveResults.size(); i++) {
            if (!saveResults[i].isSuccess()) {
                Result result = results.get(applicationsToUpdate[i].Id);
                result.errorMessage = 'Result could not be saved on the application: ' + saveResults[i].getErrors()[0].getMessage();
                completedIds.remove(applicationsToUpdate[i].Id);
            }
        }
        IntegrationLogger.saveLogs(logs);

        if (!completedIds.isEmpty()) {
            RiskRatingService.rateApplications(completedIds);
        }
        if (!nextRetryNumber.isEmpty()) {
            TruIdKycRetryJob.schedule(nextRetryNumber, nextRetryTypes);
        }
        return results;
    }

    /**
     * Checks one document: missing file / too big -> no callout; otherwise calls TruID,
     * classifies the answer (retry or not) and adds one log row to the logs list.
     */
    private static DocumentOutcome checkDocument(String documentType, ContentVersion file, ApplicationForm application,
                                                 Applicant person, TruID_Setting__mdt setting, Integer retryNumber,
                                                 Integer maxRetries, List<Integration_Log__c> logs) {
        DocumentOutcome outcome = new DocumentOutcome();
        if (file == null) {
            outcome.status = MISSING;
            outcome.error = documentType + ' file not found. Upload the ' + documentType + ' card with "' + documentType + '" in the file name.';
            return outcome;
        }
        if (file.ContentSize > MAX_FILE_BYTES) {
            outcome.status = ERROR_STATUS;
            outcome.error = documentType + ' file is larger than 5 MB. Upload a smaller file.';
            return outcome;
        }

        // Extra fields only the mock TruID uses (blank field names in the setting = nothing extra is sent)
        String numberOnApplication = documentType == TruIdDocumentFinder.PAN
            ? (application.Identity_Type__c == 'PAN' ? application.Identity_Number__c : null)
            : application.Aadhaar_Last4__c;
        Map<String, Object> extraFields = applicantFields(setting, person, numberOnApplication,
            ocrScenario(scenarioLetter(application.Identity_Number__c)));
        TruIdOcrClient.OcrResponse response = TruIdOcrClient.readDocument(documentType, file.Id, application.Id, setting, extraFields);
        classify(outcome, response, documentType, application, person, setting);

        // Retries used up? Then stop retrying and send the application to manual review.
        if (outcome.needsRetry && retryNumber >= maxRetries) {
            outcome.needsRetry = false;
            outcome.status = UNREADABLE;
            outcome.error = 'Retry limit reached (' + maxRetries + ' of ' + maxRetries + '): ' + outcome.error;
            if (response.calloutError == null && String.isNotBlank(response.matchStatus)) {
                // TruID answered but could not read the image: a new upload is the fix
                outcome.error += ' Please ask the applicant to re-upload a clear ' + documentType + ' image.';
            }
        }

        Integration_Log__c log = IntegrationLogger.newLog(SERVICE_NAME, response.endpoint, 'POST', response.requestSummary);
        log.Application_Form__c = application.Id;
        log.Document_Type__c = documentType;
        log.Status_Code__c = response.statusCode;
        log.Match_Status__c = IntegrationLogger.shorten(response.matchStatus, 50);
        log.Response_Body__c = response.responseForLog;
        log.Retry_Count__c = retryNumber;
        log.Success__c = response.statusCode != null && response.statusCode >= 200 && response.statusCode < 300;
        log.Error_Message__c = outcome.error;
        log.Duration_ms__c = response.durationMs;
        logs.add(log);
        return outcome;
    }

    /**
     * The retry rule (see Assumptions A16), checked in this order:
     *   1. callout failed  -> retry only if it timed out, otherwise error
     *   2. HTTP code in Retryable_Status_Codes__c (408/429/5xx) -> retry
     *   3. matchStatus in Retryable_Match_Statuses__c (PENDING, IN_PROGRESS, UNABLE_TO_READ) -> retry,
     *      whatever the HTTP code: the placeholder contract sends "HTTP 422 + UNABLE_TO_READ" for a blurred image
     *   4. any other non-2xx code (400/401/403/404/422 without a retryable matchStatus) -> error, no retry
     *   5. matchStatus in Match_Statuses__c -> compared with the application; Mismatch_Statuses__c -> mismatch
     *   6. anything else -> unreadable (final)
     */
    private static void classify(DocumentOutcome outcome, TruIdOcrClient.OcrResponse response, String documentType,
                                 ApplicationForm application, Applicant person, TruID_Setting__mdt setting) {
        Set<String> retryCodes = toSet(setting.Retryable_Status_Codes__c);
        Set<String> matchStatuses = toSet(setting.Match_Statuses__c);
        Set<String> mismatchStatuses = toSet(setting.Mismatch_Statuses__c);
        Set<String> retryStatuses = toSet(setting.Retryable_Match_Statuses__c);

        if (response.calloutError != null) {
            outcome.needsRetry = response.timedOut;
            outcome.status = response.timedOut ? RETRYING : ERROR_STATUS;
            outcome.error = 'Could not reach TruID: ' + response.calloutError;
        } else if (retryCodes.contains(String.valueOf(response.statusCode))) {
            outcome.needsRetry = true;
            outcome.status = RETRYING;
            outcome.error = 'TruID is temporarily unavailable (HTTP ' + response.statusCode + ').';
        } else if (retryStatuses.contains(response.matchStatus)) {
            outcome.needsRetry = true;
            outcome.status = RETRYING;
            outcome.error = 'TruID could not read the ' + documentType + ' yet (' + response.matchStatus + ').';
        } else if (response.statusCode < 200 || response.statusCode > 299) {
            outcome.status = ERROR_STATUS;
            outcome.error = describeHttpError(response.statusCode);
        } else if (matchStatuses.contains(response.matchStatus)) {
            outcome.name = response.name;
            outcome.documentNumber = response.documentNumber;
            List<String> differences = findDifferences(documentType, response, application, person);
            outcome.status = differences.isEmpty() ? VERIFIED : MISMATCH;
            outcome.error = differences.isEmpty() ? null
                : documentType + ': ' + String.join(differences, ', ') + ' does not match the application.';
        } else if (mismatchStatuses.contains(response.matchStatus)) {
            outcome.name = response.name;
            outcome.documentNumber = response.documentNumber;
            outcome.status = MISMATCH;
            outcome.error = 'TruID says the ' + documentType + ' does not match (' + response.matchStatus + ').';
        } else {
            outcome.status = UNREADABLE;
            outcome.error = 'TruID returned an unknown result "' + response.matchStatus + '" for the ' + documentType + '.';
        }
    }

    /** Compares what TruID read with what the applicant typed. Returns the list of differences. */
    private static List<String> findDifferences(String documentType, TruIdOcrClient.OcrResponse response,
                                                ApplicationForm application, Applicant person) {
        List<String> differences = new List<String>();
        if (!namesMatch(response.name, person)) {
            differences.add('name');
        }
        if (documentType == TruIdDocumentFinder.PAN && application.Identity_Type__c == 'PAN'
            && String.isNotBlank(application.Identity_Number__c) && String.isNotBlank(response.documentNumber)
            && !numbersMatch(application.Identity_Number__c, response.documentNumber)) {
            differences.add('PAN number');
        }
        if (documentType == TruIdDocumentFinder.AADHAAR && String.isNotBlank(application.Aadhaar_Last4__c)
            && String.isNotBlank(response.documentNumber)
            && application.Aadhaar_Last4__c != lastDigits(response.documentNumber)) {
            differences.add('Aadhaar last 4 digits');
        }
        return differences;
    }

    /** Builds the ApplicationForm update from the document outcomes (only checked documents change). */
    private static ApplicationForm buildUpdate(ApplicationForm application, Applicant person,
                                               Map<String, DocumentOutcome> outcomes, Integer retryNumber) {
        ApplicationForm row = new ApplicationForm(Id = application.Id);
        List<String> errors = new List<String>();
        String ocrName;

        DocumentOutcome pan = outcomes.get(TruIdDocumentFinder.PAN);
        if (pan != null) {
            row.PAN_OCR_Status__c = pan.status;
            if (String.isNotBlank(pan.documentNumber)) {
                row.OCR_PAN_Number__c = maskPan(pan.documentNumber);
            }
            ocrName = pan.name;
        }
        DocumentOutcome aadhaar = outcomes.get(TruIdDocumentFinder.AADHAAR);
        if (aadhaar != null) {
            row.Aadhaar_OCR_Status__c = aadhaar.status;
            if (String.isNotBlank(aadhaar.documentNumber)) {
                row.OCR_Aadhaar_Last4__c = lastDigits(aadhaar.documentNumber); // never the full number
            }
            if (String.isBlank(ocrName)) {
                ocrName = aadhaar.name;
            }
        }
        for (String documentType : DOCUMENT_ORDER) {
            if (outcomes.containsKey(documentType) && outcomes.get(documentType).error != null) {
                errors.add(outcomes.get(documentType).error);
            }
        }

        if (String.isNotBlank(ocrName)) {
            row.OCR_Name__c = IntegrationLogger.shorten(ocrName, 120);
        }
        String currentName = String.isNotBlank(row.OCR_Name__c) ? row.OCR_Name__c : application.OCR_Name__c;
        row.OCR_Name_Match__c = namesMatch(currentName, person);
        row.OCR_Checked_On__c = System.now();
        row.OCR_Retry_Count__c = retryNumber;
        row.OCR_Error__c = errors.isEmpty() ? null : IntegrationLogger.shorten(String.join(errors, ' | '), 255);
        return row;
    }

    /** Copies the final values into the Result shown on the screen. */
    private static void fillResult(Result result, ApplicationForm application, ApplicationForm row,
                                   String panStatus, String aadhaarStatus) {
        result.panStatus = panStatus;
        result.aadhaarStatus = aadhaarStatus;
        result.ocrName = row.OCR_Name__c != null ? row.OCR_Name__c : application.OCR_Name__c;
        result.maskedPan = row.OCR_PAN_Number__c != null ? row.OCR_PAN_Number__c : application.OCR_PAN_Number__c;
        result.aadhaarLast4 = row.OCR_Aadhaar_Last4__c != null ? row.OCR_Aadhaar_Last4__c : application.OCR_Aadhaar_Last4__c;
        result.nameMatch = row.OCR_Name_Match__c;
        result.errorMessage = row.OCR_Error__c;
        result.checkedOn = row.OCR_Checked_On__c;
        result.kycStatus = row.KYC_Status__c != null ? row.KYC_Status__c : application.KYC_Status__c;
    }

    /** A new Result with the values known before any call. */
    private static Result newResult(ApplicationForm application, Integer retryNumber, Integer maxRetries) {
        Result result = new Result();
        result.applicationName = application.Name;
        result.retryCount = retryNumber;
        result.maxRetries = maxRetries;
        result.retryScheduled = false;
        result.panStatus = application.PAN_OCR_Status__c;
        result.aadhaarStatus = application.Aadhaar_OCR_Status__c;
        result.ocrName = application.OCR_Name__c;
        result.maskedPan = application.OCR_PAN_Number__c;
        result.aadhaarLast4 = application.OCR_Aadhaar_Last4__c;
        result.kycStatus = application.KYC_Status__c;
        return result;
    }

    /**
     * Both verified -> Match. Anything else (a mismatch or an unreadable document) -> Manual Review:
     * the TruID contract says a NO_MATCH / MISMATCH is "final -> Manual Review", and a name that differs
     * may only be a spelling difference, so a person decides (A19).
     */
    @TestVisible
    private static String kycResultFor(String panStatus, String aadhaarStatus) {
        if (panStatus == VERIFIED && aadhaarStatus == VERIFIED) {
            return 'Match';
        }
        return 'Manual Review';
    }

    /** Message used while the Aadhaar is verified but the PAN has not been checked yet (A66). */
    public static final String PAN_STILL_NEEDED = 'Aadhaar verified. PAN still needs to be checked: upload the PAN card and run "TruID KYC Check".';

    /**
     * KYC decision for routes that verify the Aadhaar only (Aadhaar OTP, DigiLocker without a PAN fetch).
     * User decision (3 Dec): the PAN must be checked before a Match.
     *   Aadhaar mismatch / unreadable          -> Manual Review (a person decides)
     *   Aadhaar verified + PAN verified        -> Match
     *   Aadhaar verified + PAN mismatch/unreadable -> Manual Review
     *   Aadhaar verified + PAN not checked yet -> null = no decision yet (KYC stays Pending)
     */
    public static String decideWithPan(String panStatus, String aadhaarStatus) {
        if (aadhaarStatus != VERIFIED) {
            return 'Manual Review';
        }
        if (panStatus == VERIFIED) {
            return 'Match';
        }
        if (panStatus == MISMATCH || panStatus == UNREADABLE) {
            return 'Manual Review';
        }
        return null;
    }

    /** Error, missing file or never checked = cannot give a KYC result. */
    private static Boolean isProblem(String status) {
        return status == null || status == ERROR_STATUS || status == MISSING;
    }

    /** Plain-language message for an HTTP error that a retry cannot fix. */
    @TestVisible
    private static String describeHttpError(Integer statusCode) {
        if (statusCode == 401 || statusCode == 403) {
            return 'TruID refused the credentials (HTTP ' + statusCode + '). Check the ApiKey and Password in the External Credential BD360_TruID.';
        }
        if (statusCode == 404) {
            return 'TruID OCR address not found (HTTP 404). Check the paths in TruID Setting.';
        }
        return 'TruID rejected the request (HTTP ' + statusCode + '). Check the uploaded file.';
    }

    /**
     * True when the OCR name contains the applicant's first and last name
     * (case, dots and extra spaces are ignored; middle names on the card are allowed).
     */
    public static Boolean namesMatch(String ocrName, Applicant person) { // also used by TruIdDigiLockerService
        if (String.isBlank(ocrName) || person == null || String.isBlank(person.LastName)) {
            return false;
        }
        Set<String> ocrWords = new Set<String>(ocrName.toUpperCase().replaceAll('[^A-Z ]', ' ').normalizeSpace().split(' '));
        Boolean firstOk = String.isBlank(person.FirstName) || ocrWords.contains(person.FirstName.toUpperCase().trim());
        return firstOk && ocrWords.contains(person.LastName.toUpperCase().trim());
    }

    /** Mock OCR scenario for a simulator letter: X = mismatch, M = unreadable, F = error, else success. */
    @TestVisible
    private static String ocrScenario(String letter) {
        if (letter == 'X') {
            return 'mismatch';
        }
        if (letter == 'M') {
            return 'unreadable';
        }
        return letter == 'F' ? 'error' : 'success';
    }

    /**
     * True when the number on the application equals the number from the provider.
     * Providers may send it masked (XXXXXX234K): then only the visible last 4 characters are compared.
     */
    public static Boolean numbersMatch(String fromApplication, String fromProvider) {
        String mine = cleanNumber(fromApplication);
        String theirs = cleanNumber(fromProvider);
        if (theirs.startsWith('XXXX')) {
            return mine.right(4) == theirs.right(4);
        }
        return mine == theirs;
    }

    /** PAN shown masked: only the last 4 characters visible, e.g. XXXXXX234F. */
    @TestVisible
    private static String maskPan(String pan) {
        String cleaned = cleanNumber(pan);
        return 'XXXXXX' + cleaned.right(4);
    }

    /** Last 4 digits of a number (spaces and dashes ignored). */
    private static String lastDigits(String value) {
        return value.replaceAll('[^0-9]', '').right(4);
    }

    /** Upper case without spaces/dashes, so "abcpt 1234a" equals "ABCPT1234A". */
    private static String cleanNumber(String value) {
        return value.replaceAll('[^A-Za-z0-9]', '').toUpperCase();
    }

    /** "A, b ,C" -> {A, B, C} (upper case, trimmed). */
    private static Set<String> toSet(String commaList) {
        Set<String> values = new Set<String>();
        if (String.isNotBlank(commaList)) {
            for (String value : commaList.split(',')) {
                if (String.isNotBlank(value)) {
                    values.add(value.trim().toUpperCase());
                }
            }
        }
        return values;
    }

    /** Retry count of the latest TruID log row per application (used to continue the counter). */
    private static Map<Id, Integer> latestRetryCounts(Set<Id> applicationIds) {
        Map<Id, Integer> latest = new Map<Id, Integer>();
        if (applicationIds.isEmpty()) {
            return latest;
        }
        for (Integration_Log__c log : [
            SELECT Application_Form__c, Retry_Count__c
            FROM Integration_Log__c
            WHERE Application_Form__c IN :applicationIds AND Service_Name__c = :SERVICE_NAME
            ORDER BY CreatedDate DESC, Name DESC
        ]) {
            if (!latest.containsKey(log.Application_Form__c)) {
                latest.put(log.Application_Form__c, log.Retry_Count__c == null ? 0 : log.Retry_Count__c.intValue());
            }
        }
        return latest;
    }

    /**
     * The TruID setting to use (or the test's own setting).
     * Default.Active_Profile__c chooses the endpoint settings: blank = Default itself (real TruID),
     * "Mock" = the Mock record (the mock TruID API). Switching is a Setup change, not a code change.
     */
    public static TruID_Setting__mdt getSetting() {
        if (testSetting != null) {
            return testSetting;
        }
        TruID_Setting__mdt setting = TruID_Setting__mdt.getInstance('Default');
        if (setting == null) {
            return new TruID_Setting__mdt(Max_Retries__c = 3, Named_Credential__c = 'BD360_TruID');
        }
        return applyProfile(setting, setting.Active_Profile__c == null ? null : TruID_Setting__mdt.getInstance(setting.Active_Profile__c.trim()));
    }

    /**
     * Returns the profile record when there is one, else Default. The on/off switches always come from
     * Default (the flows read them there too), so turning a feature off never depends on the profile.
     */
    @TestVisible
    private static TruID_Setting__mdt applyProfile(TruID_Setting__mdt defaultSetting, TruID_Setting__mdt profile) {
        if (profile == null) {
            return defaultSetting;
        }
        TruID_Setting__mdt chosen = profile.clone(true, true);
        chosen.Use_TruID__c = defaultSetting.Use_TruID__c;
        chosen.Use_DigiLocker__c = defaultSetting.Use_DigiLocker__c;
        chosen.Use_OKYC__c = defaultSetting.Use_OKYC__c;
        return chosen;
    }

    /**
     * Mock TruID only: picks the test scenario from the last letter of the identity number, the same
     * convention as the KYC simulator (X = no match, M = manual review, F = provider outage).
     * Returns X, M, F or null (= normal success). The real TruID never receives it (Scenario_Field_Name__c blank).
     */
    public static String scenarioLetter(String identityNumber) {
        String last = String.isBlank(identityNumber) ? '' : identityNumber.trim().right(1).toUpperCase();
        return (last == 'X' || last == 'M' || last == 'F') ? last : null;
    }

    /**
     * Extra request fields the mock TruID uses (name, date of birth, number on the application, scenario).
     * Only the fields whose names are filled in the setting are added, so the real TruID gets none of them.
     * documentNumber = the PAN, or only the Aadhaar last 4 (the full Aadhaar number is never stored).
     */
    public static Map<String, Object> applicantFields(TruID_Setting__mdt setting, Applicant person, String documentNumber, String scenario) {
        Map<String, Object> fields = new Map<String, Object>();
        if (String.isNotBlank(setting.Applicant_Name_Field_Name__c) && person != null) {
            fields.put(setting.Applicant_Name_Field_Name__c,
                ((person.FirstName == null ? '' : person.FirstName + ' ') + (person.LastName == null ? '' : person.LastName)).trim());
        }
        if (String.isNotBlank(setting.Applicant_DOB_Field_Name__c) && person != null && person.BirthDate != null) {
            fields.put(setting.Applicant_DOB_Field_Name__c, String.valueOf(person.BirthDate)); // yyyy-MM-dd
        }
        if (String.isNotBlank(setting.Applicant_Number_Field_Name__c) && String.isNotBlank(documentNumber)) {
            fields.put(setting.Applicant_Number_Field_Name__c, documentNumber);
        }
        if (String.isNotBlank(setting.Scenario_Field_Name__c) && scenario != null) {
            fields.put(setting.Scenario_Field_Name__c, scenario);
        }
        return fields;
    }
}
