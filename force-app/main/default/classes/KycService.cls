/**
 * KycService
 * Jira: BBB-19 (KYC check on submit), BBB-21 (logging), BBB-22 (KYC retry)
 *
 * What it does:
 *   1. Sends each application's details to the KYC service over REST
 *      (Named Credential "BD360_KYC", so no URL or password is in the code).
 *   2. Saves the result (Match / Manual Review / No Match, PEP flag, score) on the application.
 *   3. Writes one Integration_Log__c row per call, including failures.
 *   4. Hands the successful applications to RiskRatingService (BBB-20).
 *
 * Who calls it:
 *   - Flow "BD360 Application Submitted" (asynchronous path) when Status = Submitted.
 *   - Flow "BD360 Retry KYC" (quick action) when KYC failed (BBB-22).
 *
 * Simulator mode (documented assumption):
 *   The new org has no external mock KYC server yet. When the custom metadata setting
 *   BD360_Setting__mdt.Default.Use_KYC_Simulator__c is true, the same request is built and
 *   logged, but the answer comes from simulate() instead of a real HTTP call. Turn the
 *   setting off once MockKycService (or a hosted mock) is reachable through the Named Credential.
 *
 * Simulator / mock rules (last character of the Identity Number):
 *   X = No Match, M = Manual Review, P = Match + PEP flag, F = service failure, anything else = Match.
 */
public with sharing class KycService {

    public static final String SERVICE_NAME = 'KYC Check';

    // At most 3 retries after the first call (Integration_Log__c.Retry_Count__c 0..3)
    public static final Integer MAX_RETRIES = 3;

    // Tests can force the real HTTP path (with a mock) even when the simulator is switched on.
    @TestVisible
    private static Boolean forceHttpCallout = false;

    /** Input from Flow: one application per request. */
    public class Request {
        @InvocableVariable(label='Application Form Id' required=true)
        public Id applicationId;
    }

    /** The KYC answer in a simple shape (also used by MockKycService). */
    public class KycResponse {
        public String result;
        public Boolean pepFlag;
        public Integer score;
    }

    @InvocableMethod(label='BD360: Run KYC Check' description='Calls the KYC service, saves the result, logs the call and calculates the risk rating.' callout=true)
    public static void runKycCheck(List<Request> requests) {
        Set<Id> applicationIds = new Set<Id>();
        for (Request request : requests) {
            if (request.applicationId != null) {
                applicationIds.add(request.applicationId);
            }
        }
        checkApplications(applicationIds);
    }

    /**
     * Main logic. Callouts happen first, all saving happens at the end.
     */
    public static void checkApplications(Set<Id> applicationIds) {
        if (applicationIds == null || applicationIds.isEmpty()) {
            return;
        }

        // ---- 1. Read everything we need (queries are allowed before callouts)
        List<ApplicationForm> applications = [
            SELECT Id, Name, Identity_Type__c, Identity_Number__c, Employment_Type__c
            FROM ApplicationForm
            WHERE Id IN :applicationIds
        ];

        Map<Id, Applicant> applicantByApplication = new Map<Id, Applicant>();
        for (Applicant person : [
            SELECT ApplicationFormId, FirstName, LastName, BirthDate
            FROM Applicant
            WHERE ApplicationFormId IN :applicationIds
        ]) {
            applicantByApplication.put(person.ApplicationFormId, person);
        }

        // How many times have we already called KYC for each application? (retry count, BBB-22)
        Map<Id, Integer> previousCalls = new Map<Id, Integer>();
        for (AggregateResult row : [
            SELECT Application_Form__c appId, COUNT(Id) total
            FROM Integration_Log__c
            WHERE Application_Form__c IN :applicationIds AND Service_Name__c = :SERVICE_NAME
            GROUP BY Application_Form__c
        ]) {
            previousCalls.put((Id) row.get('appId'), (Integer) row.get('total'));
        }

        BD360_Setting__mdt setting = BD360_Setting__mdt.getInstance('Default');
        Boolean useSimulator = (setting == null || setting.Use_KYC_Simulator__c) && !forceHttpCallout;
        String namedCredential = (setting != null && String.isNotBlank(setting.KYC_Named_Credential__c))
            ? setting.KYC_Named_Credential__c : 'BD360_KYC';
        String endpoint = useSimulator ? 'SIMULATOR (no external call)' : 'callout:' + namedCredential + '/verify';

        List<ApplicationForm> applicationsToUpdate = new List<ApplicationForm>();
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        Set<Id> completedIds = new Set<Id>();

        // ---- 2. Call KYC once per application (no DML inside this loop)
        for (ApplicationForm application : applications) {
            // Retry rule (same as KYC via TruID): first call + at most 3 retries.
            // A 5th call would need Retry_Count__c = 4, which the validation rule Retry_Count_Max_3 refuses.
            Integer callsSoFar = previousCalls.containsKey(application.Id) ? previousCalls.get(application.Id) : 0;
            if (callsSoFar > MAX_RETRIES) {
                continue; // limit reached: no call, no change (the Retry KYC screen explains this)
            }
            String requestBody = buildRequestBody(application, applicantByApplication.get(application.Id));
            Integration_Log__c log = IntegrationLogger.newLog(SERVICE_NAME, endpoint, 'POST', requestBody);
            log.Application_Form__c = application.Id;
            log.Retry_Count__c = previousCalls.containsKey(application.Id) ? previousCalls.get(application.Id) : 0;

            ApplicationForm updateRow = new ApplicationForm(Id = application.Id);
            Long startTime = System.currentTimeMillis();
            try {
                KycResponse answer;
                if (useSimulator) {
                    answer = simulate(application.Identity_Number__c);
                    log.Status_Code__c = 200;
                    log.Response_Body__c = JSON.serialize(answer);
                } else {
                    HttpResponse response = sendRequest(endpoint, requestBody);
                    log.Status_Code__c = response.getStatusCode();
                    log.Response_Body__c = IntegrationLogger.shorten(response.getBody(), 32000);
                    if (response.getStatusCode() != 200) {
                        throw new CalloutException('KYC service returned HTTP ' + response.getStatusCode());
                    }
                    answer = (KycResponse) JSON.deserialize(response.getBody(), KycResponse.class);
                }

                updateRow.KYC_Status__c = 'Completed';
                updateRow.KYC_Method__c = 'Simulator'; // which KYC route gave the result (OCR / DigiLocker / Simulator)
                updateRow.KYC_Result__c = answer.result;
                updateRow.PEP_Flag__c = answer.pepFlag == true;
                updateRow.KYC_Score__c = answer.score;
                updateRow.KYC_Checked_On__c = System.now();
                log.Success__c = true;
                completedIds.add(application.Id);
            } catch (Exception error) {
                // The application is NOT lost: it stays Submitted with KYC Status = Failed,
                // and the officer can press "Retry KYC" (BBB-22).
                updateRow.KYC_Status__c = 'Failed';
                log.Success__c = false;
                log.Error_Message__c = error.getMessage();
            }
            log.Duration_ms__c = System.currentTimeMillis() - startTime;
            logs.add(log);
            applicationsToUpdate.add(updateRow);
        }

        // ---- 3. Save results and logs (after all callouts)
        update applicationsToUpdate;
        IntegrationLogger.saveLogs(logs);

        // ---- 4. Rate the applications that got a KYC answer (BBB-20)
        if (!completedIds.isEmpty()) {
            RiskRatingService.rateApplications(completedIds);
        }
    }

    /** Builds the JSON body sent to the KYC service. Only synthetic data is ever used. */
    @TestVisible
    private static String buildRequestBody(ApplicationForm application, Applicant person) {
        Map<String, Object> body = new Map<String, Object>();
        body.put('applicationNumber', application.Name);
        body.put('identityType', application.Identity_Type__c);
        body.put('identityNumber', application.Identity_Number__c);
        if (person != null) {
            body.put('firstName', person.FirstName);
            body.put('lastName', person.LastName);
            body.put('birthDate', person.BirthDate);
        }
        return JSON.serialize(body);
    }

    private static HttpResponse sendRequest(String endpoint, String requestBody) {
        HttpRequest request = new HttpRequest();
        request.setEndpoint(endpoint);
        request.setMethod('POST');
        request.setHeader('Content-Type', 'application/json');
        request.setTimeout(20000); // 20 seconds
        request.setBody(requestBody);
        return new Http().send(request);
    }

    /**
     * Same rules as MockKycService, so the demo behaves the same with or without the mock server.
     */
    public static KycResponse simulate(String identityNumber) {
        KycResponse answer = new KycResponse();
        answer.result = 'Match';
        answer.pepFlag = false;
        answer.score = 90;

        if (String.isBlank(identityNumber)) {
            answer.result = 'Manual Review';
            answer.score = 50;
            return answer;
        }

        String lastCharacter = identityNumber.trim().right(1).toUpperCase();
        if (lastCharacter == 'F') {
            throw new CalloutException('Simulated KYC service outage');
        } else if (lastCharacter == 'X') {
            answer.result = 'No Match';
            answer.score = 10;
        } else if (lastCharacter == 'M') {
            answer.result = 'Manual Review';
            answer.score = 55;
        } else if (lastCharacter == 'P') {
            answer.pepFlag = true;
            answer.score = 80;
        }
        return answer;
    }
}
