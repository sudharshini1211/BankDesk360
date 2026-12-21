/**
 * TruIdKycServiceTest
 * Tests for TruIdKycService, TruIdOcrClient and TruIdDocumentFinder (KYC via TruID OCR).
 * All data is synthetic; TruID is replaced by TruIdCalloutMock.
 *
 * Note: tests never call Test.stopTest() after a check on a Submitted application, because
 * stopTest would also run the "Application Submitted" flow's own async KYC simulator.
 */
@isTest
private class TruIdKycServiceTest {

    // ---------- helpers ----------

    /** Priya's application (PAN ABCPT1234A, Aadhaar ending 9012) with the given status. */
    private static ApplicationForm makeApplication(String status) {
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPT1234A', 'Salaried', 20000, status, null);
        application.Aadhaar_Last4__c = '9012';
        update application;
        return application;
    }

    private static TruIdKycService.Request request(Id applicationId, Boolean startNewCheck) {
        TruIdKycService.Request request = new TruIdKycService.Request();
        request.applicationId = applicationId;
        request.startNewCheck = startNewCheck;
        return request;
    }

    private static TruIdKycService.Result runOne(Id applicationId, Boolean startNewCheck) {
        return TruIdKycService.runCheck(new List<TruIdKycService.Request>{ request(applicationId, startNewCheck) })[0];
    }

    private static void useMock(TruIdCalloutMock mock) {
        Test.setMock(HttpCalloutMock.class, mock);
        TruIdKycService.testSetting = TruIdCalloutMock.testSetting();
    }

    private static ApplicationForm reload(Id applicationId) {
        return [SELECT Status__c, KYC_Status__c, KYC_Result__c, Risk_Rating__c, PAN_OCR_Status__c, Aadhaar_OCR_Status__c,
                       OCR_Name__c, OCR_PAN_Number__c, OCR_Aadhaar_Last4__c, OCR_Name_Match__c, OCR_Checked_On__c,
                       OCR_Retry_Count__c, OCR_Error__c
                FROM ApplicationForm WHERE Id = :applicationId];
    }

    private static List<Integration_Log__c> logsFor(Id applicationId) {
        return [SELECT Document_Type__c, Status_Code__c, Match_Status__c, Retry_Count__c, Success__c, Error_Message__c,
                       Request_Body__c, Response_Body__c, Service_Name__c
                FROM Integration_Log__c
                WHERE Application_Form__c = :applicationId AND Service_Name__c = :TruIdKycService.SERVICE_NAME
                ORDER BY Document_Type__c]; // picklists sort in value order: PAN, then Aadhaar
    }

    // ---------- scenarios ----------

    @isTest
    static void panAndAadhaarMatchGiveKycMatch() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN card');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar front');
        TruIdCalloutMock mock = new TruIdCalloutMock()
            .addPan(200, TruIdCalloutMock.okBody('PRIYA SHARMA', 'ABCPT1234A', 'MATCH'))
            .addAadhaar(200, TruIdCalloutMock.okBody('Priya Sharma', '1234 5678 9012', 'MATCH'));
        useMock(mock);

        Test.startTest();
        TruIdKycService.Result result = runOne(application.Id, true);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Verified', saved.PAN_OCR_Status__c);
        Assert.areEqual('Verified', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('XXXXXX234A', saved.OCR_PAN_Number__c, 'PAN is stored masked');
        Assert.areEqual('9012', saved.OCR_Aadhaar_Last4__c, 'only the last 4 Aadhaar digits are stored');
        Assert.isTrue(saved.OCR_Name_Match__c);
        Assert.areEqual('Completed', saved.KYC_Status__c);
        Assert.areEqual('Match', saved.KYC_Result__c);
        Assert.areEqual('Under Review', saved.Status__c, 'risk rating ran and moved the application on');
        Assert.isNotNull(saved.Risk_Rating__c);
        Assert.areEqual(0, saved.OCR_Retry_Count__c);

        List<Integration_Log__c> logs = logsFor(application.Id);
        Assert.areEqual(2, logs.size(), 'one log row per document');
        for (Integration_Log__c log : logs) {
            Assert.areEqual(0, log.Retry_Count__c);
            Assert.isTrue(log.Success__c);
            Assert.areEqual(200, log.Status_Code__c);
            Assert.areEqual('MATCH', log.Match_Status__c);
            Assert.isTrue(log.Request_Body__c.contains('file content not logged'));
            Assert.isFalse(log.Request_Body__c.contains(EncodingUtil.base64Encode(Blob.valueOf('synthetic test image'))), 'no image in the log');
        }
        Assert.areEqual('PAN', logs[0].Document_Type__c);
        Assert.isFalse(logs[1].Response_Body__c.contains('5678'), 'full Aadhaar number never stored');
        Assert.isTrue(logs[1].Response_Body__c.contains('XXXX XXXX 9012'));

        Assert.isFalse(result.retryScheduled);
        Assert.areEqual(3, result.maxRetries);
        Assert.isNull(TruIdKycRetryJob.lastScheduledJob, 'nothing to retry');
        Assert.areEqual('{!$Credential.BD360_TruID.ApiKey}', mock.lastRequest.getHeader('x-test-key'), 'secret comes from the External Credential');
        Assert.areEqual('{!$Credential.BD360_TruID.Password}', mock.lastRequest.getHeader('x-test-secret'));

        // Request body built from the setting's field names (placeholder contract)
        Assert.areEqual('POST', mock.lastRequest.getMethod());
        Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(mock.lastRequest.getBody());
        Assert.areEqual(EncodingUtil.base64Encode(Blob.valueOf('synthetic test image')), body.get('document'));
        Assert.areEqual('Aadhaar front.jpg', body.get('fileName'));
        Assert.areEqual(String.valueOf(application.Id), body.get('referenceId'), 'our ApplicationForm Id is the reference');
        Assert.areEqual('AADHAAR', body.get('documentType'));
    }

    @isTest
    static void unreadableImageOn422IsRetried() {
        // Contract sample: HTTP 422 + matchStatus UNABLE_TO_READ ("Image is blurred") -> the matchStatus decides: retry
        ApplicationForm application = makeApplication('Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar');
        useMock(new TruIdCalloutMock()
            .addPan(422, TruIdCalloutMock.failBody(422, 'UNABLE_TO_READ', 'Image is blurred'))
            .addAadhaar(200, TruIdCalloutMock.okBody('Priya Sharma', '1234 5678 9012', 'MATCH')));

        Test.startTest();
        TruIdKycService.Result result = runOne(application.Id, true);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Retrying', saved.PAN_OCR_Status__c);
        Assert.areEqual('Pending', saved.KYC_Status__c);
        Assert.isTrue(result.retryScheduled);
        Integration_Log__c log = logsFor(application.Id)[0];
        Assert.areEqual(422, log.Status_Code__c);
        Assert.areEqual('UNABLE_TO_READ', log.Match_Status__c);
    }

    @isTest
    static void badRequest422WithoutMatchStatusIsNotRetried() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar');
        useMock(new TruIdCalloutMock()
            .addPan(422, TruIdCalloutMock.failBody(422, null, 'Unsupported file type'))
            .addAadhaar(400, '{"message":"Bad request"}'));

        Test.startTest();
        runOne(application.Id, true);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Error', saved.PAN_OCR_Status__c);
        Assert.areEqual('Error', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Failed', saved.KYC_Status__c);
        Assert.isNull(TruIdKycRetryJob.lastScheduledJob, '422 / 400 without a retryable matchStatus are never retried');
    }

    @isTest
    static void aadhaarMatchOnlyChangesOcrFieldsWhenNotWaitingForKyc() {
        ApplicationForm application = makeApplication('Under Review');
        TruIdCalloutMock.attachFile(application.Id, 'aadhar_card');
        useMock(new TruIdCalloutMock().addAadhaar(200, TruIdCalloutMock.okBody('Priya Sharma', '123456789012', 'MATCH')));

        Test.startTest();
        TruIdKycService.checkApplications(new Map<Id, Integer>{ application.Id => 0 },
            new Map<Id, Set<String>>{ application.Id => new Set<String>{ 'Aadhaar' } });
        Test.stopTest();

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Verified', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('9012', saved.OCR_Aadhaar_Last4__c);
        Assert.areEqual('Priya Sharma', saved.OCR_Name__c);
        Assert.isNull(saved.PAN_OCR_Status__c, 'PAN was not part of this check');
        Assert.areEqual('Under Review', saved.Status__c);
        Assert.isNull(saved.KYC_Result__c, 'KYC result is only set while the application waits for KYC');
    }

    @isTest
    static void nameMismatchGivesNoMatch() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar');
        useMock(new TruIdCalloutMock()
            .addPan(200, TruIdCalloutMock.okBody('Rohan Gupta', 'ABCPT1234A', 'MATCH'))
            .addAadhaar(200, TruIdCalloutMock.okBody('Rohan Gupta', '1234 5678 1111', 'MATCH')));

        Test.startTest();
        TruIdKycService.Result result = runOne(application.Id, true);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Mismatch', saved.PAN_OCR_Status__c);
        Assert.areEqual('Mismatch', saved.Aadhaar_OCR_Status__c, 'name and last 4 digits differ');
        Assert.isFalse(saved.OCR_Name_Match__c);
        Assert.areEqual('Manual Review', saved.KYC_Result__c, 'a mismatch is final and goes to manual review (contract + A19)');
        Assert.isTrue(saved.OCR_Error__c.contains('name'));
        Assert.isTrue(saved.OCR_Error__c.contains('Aadhaar last 4 digits'));
        Assert.isFalse(result.nameMatch);
    }

    @isTest
    static void panNumberMismatchIsCaught() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar');
        useMock(new TruIdCalloutMock()
            .addPan(200, TruIdCalloutMock.okBody('Priya Sharma', 'ZZZPT9999Z', 'MATCH'))
            .addAadhaar(200, TruIdCalloutMock.okBody('Priya Sharma', '1234 5678 9012', 'MATCH')));

        Test.startTest();
        runOne(application.Id, true);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Mismatch', saved.PAN_OCR_Status__c);
        Assert.isTrue(saved.OCR_Error__c.contains('PAN number'));
        Assert.areEqual('Manual Review', saved.KYC_Result__c, 'a mismatch is final and goes to manual review (contract + A19)');
    }

    @isTest
    static void missingDocumentGivesClearErrorAndNoCallout() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN card');          // no Aadhaar uploaded
        TruIdCalloutMock.attachFile(application.Id, 'Company letter');    // not an identity document
        TruIdCalloutMock mock = new TruIdCalloutMock()
            .addPan(200, TruIdCalloutMock.okBody('Priya Sharma', 'ABCPT1234A', 'MATCH'));
        useMock(mock);

        Test.startTest();
        runOne(application.Id, true);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Verified', saved.PAN_OCR_Status__c);
        Assert.areEqual('Document Missing', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Failed', saved.KYC_Status__c);
        Assert.isTrue(saved.OCR_Error__c.contains('Aadhaar file not found'));
        Assert.areEqual(1, mock.panCalls);
        Assert.areEqual(0, mock.aadhaarCalls, 'no callout for a missing document');
        Assert.areEqual(1, logsFor(application.Id).size());
    }

    @isTest
    static void unauthorizedIsLoggedAndNotRetried() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar');
        useMock(new TruIdCalloutMock().addPan(401, '{"message":"Unauthorized"}').addAadhaar(401, '{"message":"Unauthorized"}'));

        Test.startTest();
        TruIdKycService.Result result = runOne(application.Id, true);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Error', saved.PAN_OCR_Status__c);
        Assert.areEqual('Failed', saved.KYC_Status__c);
        Assert.isTrue(saved.OCR_Error__c.contains('credentials'));
        Assert.isNull(TruIdKycRetryJob.lastScheduledJob, '401 is never retried');
        Assert.isFalse(result.retryScheduled);
        for (Integration_Log__c log : logsFor(application.Id)) {
            Assert.areEqual(401, log.Status_Code__c);
            Assert.isFalse(log.Success__c);
            Assert.areEqual(0, log.Retry_Count__c);
        }
    }

    @isTest
    static void finalMismatchAndUnknownStatusAreNotRetried() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar');
        useMock(new TruIdCalloutMock()
            .addPan(200, TruIdCalloutMock.okBody('Priya Sharma', 'ABCPT1234A', 'NO_MATCH'))
            .addAadhaar(200, TruIdCalloutMock.okBody('Priya Sharma', '1234 5678 9012', 'SOMETHING_NEW')));

        Test.startTest();
        runOne(application.Id, true);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Mismatch', saved.PAN_OCR_Status__c);
        Assert.areEqual('Unreadable', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Manual Review', saved.KYC_Result__c, 'a mismatch is final and goes to manual review (contract + A19)');
        Assert.isNull(TruIdKycRetryJob.lastScheduledJob);
    }

    @isTest
    static void unreadableAnswerWithBadJsonGivesManualReview() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar');
        useMock(new TruIdCalloutMock().addPan(200, 'this is not json').addAadhaar(200, '{"data":"no fields"}'));

        Test.startTest();
        runOne(application.Id, true);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Unreadable', saved.PAN_OCR_Status__c);
        Assert.areEqual('Unreadable', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Manual Review', saved.KYC_Result__c);
    }

    @isTest
    static void timeoutIsRetriedButOtherCalloutErrorIsNot() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar');
        useMock(new TruIdCalloutMock().addPan(-1, null).addAadhaar(-2, null));

        Test.startTest();
        TruIdKycService.Result result = runOne(application.Id, true);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Retrying', saved.PAN_OCR_Status__c);
        Assert.areEqual('Error', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Pending', saved.KYC_Status__c, 'waits for the retry first');
        Assert.isTrue(result.retryScheduled);
        TruIdKycRetryJob job = TruIdKycRetryJob.lastScheduledJob;
        Assert.areEqual(1, job.retryNumberByApp.get(application.Id));
        Assert.areEqual(new Set<String>{ 'PAN' }, job.typesByApp.get(application.Id), 'only the timed-out document is retried');
    }

    @isTest
    static void retryContinuesTheCounterAndStopsAtTheLimit() {
        ApplicationForm counting = makeApplication('Under Review');
        ApplicationForm used = BD360TestData.createApplication('Ravi', 'Kumar', 'ABCPR1111A', 'Salaried', 20000, 'Under Review', null);
        TruIdCalloutMock.attachFile(counting.Id, 'PAN');
        TruIdCalloutMock.attachFile(counting.Id, 'Aadhaar');
        TruIdCalloutMock.attachFile(used.Id, 'PAN');
        insert new List<Integration_Log__c>{
            new Integration_Log__c(Service_Name__c = TruIdKycService.SERVICE_NAME, Application_Form__c = counting.Id, Retry_Count__c = 1),
            new Integration_Log__c(Service_Name__c = TruIdKycService.SERVICE_NAME, Application_Form__c = used.Id, Retry_Count__c = 3)
        };
        TruIdCalloutMock mock = new TruIdCalloutMock()
            .addPan(200, TruIdCalloutMock.okBody('Priya Sharma', 'ABCPT1234A', 'MATCH'))
            .addAadhaar(200, TruIdCalloutMock.okBody('Priya Sharma', '1234 5678 9012', 'MATCH'));
        useMock(mock);

        Test.startTest();
        List<TruIdKycService.Result> results = TruIdKycService.runCheck(new List<TruIdKycService.Request>{
            request(counting.Id, false), request(used.Id, null), request(null, true)
        });

        Assert.areEqual(3, results.size(), 'one result per request');
        Assert.areEqual(2, results[0].retryCount, 'last retry was 1, so this is retry 2');
        Assert.areEqual(2, [SELECT COUNT() FROM Integration_Log__c WHERE Application_Form__c = :counting.Id AND Retry_Count__c = 2]);
        Assert.areEqual(3, results[1].retryCount);
        Assert.isTrue(results[1].errorMessage.contains('Retry limit reached'));
        Assert.areEqual(1, [SELECT COUNT() FROM Integration_Log__c WHERE Application_Form__c = :used.Id], 'no new call after the limit');
        Assert.areEqual(1, mock.panCalls, 'only the first application was called');
    }

    @isTest
    static void validationRuleBlocksRetryCountAboveThree() {
        Integration_Log__c log = new Integration_Log__c(Service_Name__c = TruIdKycService.SERVICE_NAME, Retry_Count__c = 4);
        try {
            insert log;
            Assert.fail('Retry_Count__c = 4 must be refused');
        } catch (DmlException error) {
            Assert.isTrue(error.getMessage().contains('cannot be greater than 3'), error.getMessage());
        }
        insert new Integration_Log__c(Service_Name__c = TruIdKycService.SERVICE_NAME, Retry_Count__c = 3);
        Assert.areEqual(1, [SELECT COUNT() FROM Integration_Log__c WHERE Retry_Count__c = 3], '3 is allowed');
    }

    @isTest
    static void smallHelpersBehave() {
        Assert.areEqual('PAN', TruIdDocumentFinder.documentTypeOf('priya_pan.jpg'));
        Assert.areEqual('PAN', TruIdDocumentFinder.documentTypeOf('PANCARD'));
        Assert.areEqual('Aadhaar', TruIdDocumentFinder.documentTypeOf('Aadhar back'));
        Assert.isNull(TruIdDocumentFinder.documentTypeOf('Company letter'));
        Assert.isNull(TruIdDocumentFinder.documentTypeOf(null));
        Assert.isTrue(TruIdDocumentFinder.findDocuments(null).isEmpty());

        Assert.isNull(TruIdOcrClient.readText(null, 'data.name'));
        Assert.isNull(TruIdOcrClient.readText(new Map<String, Object>{ 'data' => 'text' }, 'data.name'));
        Assert.isNull(TruIdOcrClient.maskForLog(null));
        Assert.areEqual('<html>error</html>', TruIdOcrClient.maskForLog('<html>error</html>'), 'non-JSON kept as masked text');
        String redacted = TruIdOcrClient.maskForLog('{"data":[{"name":"PRIYA","address":{"pin":"1"},"photo":"x","n":1}]}');
        Assert.isTrue(redacted.contains('"name":"[present]"') && redacted.contains('"address":"[removed]"') && redacted.contains('"n":1'), redacted);
        Assert.areEqual('{"img":"[file data removed]"}', TruIdOcrClient.maskForLog('{"img":"' + 'A'.repeat(400) + '"}'));

        Assert.isTrue(TruIdKycService.describeHttpError(404).contains('404'));
        Assert.isTrue(TruIdKycService.describeHttpError(422).contains('rejected'));
        Assert.areEqual('Manual Review', TruIdKycService.kycResultFor('Verified', 'Unreadable'));
        Assert.isFalse(TruIdKycService.namesMatch(null, new Applicant(LastName = 'Sharma')));
        Assert.isTrue(TruIdKycService.namesMatch('Ms. Priya K. Sharma', new Applicant(FirstName = 'Priya', LastName = 'Sharma')));
        Assert.areEqual('XXXXXX234A', TruIdKycService.maskPan('abcpt 1234a'));
        Assert.isTrue(TruIdKycService.checkApplications(null, null).isEmpty());
        Assert.isNotNull(TruIdKycService.getSetting(), 'Default record (or built-in default) is always available');
    }
}
