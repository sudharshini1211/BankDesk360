/**
 * TruIdKycRetryJobTest
 * Tests for the automatic retries of KYC via TruID OCR (TruIdKycRetryJob + the retry rule in TruIdKycService).
 *
 * Salesforce does not allow a callout after records were saved in the same test, so each retry
 * "round" is its own test: the test first saves the state the previous round left behind
 * (status Retrying, earlier log rows), then runs the next round.
 */
@isTest
private class TruIdKycRetryJobTest {

    /** Submitted application with both documents uploaded. */
    private static ApplicationForm makeApplication(String status) {
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPT1234A', 'Salaried', 20000, status, null);
        application.Aadhaar_Last4__c = '9012';
        update application;
        TruIdCalloutMock.attachFile(application.Id, 'PAN card');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar card');
        return application;
    }

    /** Saves the state after earlier rounds: PAN still retrying, Aadhaar already verified, log rows 0..lastRetry. */
    private static void previousRounds(ApplicationForm application, Integer lastRetry) {
        update new ApplicationForm(Id = application.Id, PAN_OCR_Status__c = 'Retrying', Aadhaar_OCR_Status__c = 'Verified',
            OCR_Name__c = 'Priya Sharma', OCR_Aadhaar_Last4__c = '9012', OCR_Retry_Count__c = lastRetry);
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        for (Integer i = 0; i <= lastRetry; i++) {
            logs.add(new Integration_Log__c(Service_Name__c = TruIdKycService.SERVICE_NAME, Application_Form__c = application.Id,
                Document_Type__c = 'PAN', Status_Code__c = 503, Retry_Count__c = i, Success__c = false));
        }
        insert logs;
    }

    private static TruIdKycRetryJob panRetry(Id applicationId, Integer retryNumber) {
        return new TruIdKycRetryJob(new Map<Id, Integer>{ applicationId => retryNumber },
            new Map<Id, Set<String>>{ applicationId => new Set<String>{ 'PAN' } });
    }

    private static void useMock(TruIdCalloutMock mock) {
        Test.setMock(HttpCalloutMock.class, mock);
        TruIdKycService.testSetting = TruIdCalloutMock.testSetting();
    }

    @isTest
    static void serviceUnavailableSchedulesRetryOne() {
        ApplicationForm application = makeApplication('Submitted');
        useMock(new TruIdCalloutMock()
            .addPan(503, '{"error":"busy"}')
            .addAadhaar(200, TruIdCalloutMock.okBody('Priya Sharma', '1234 5678 9012', 'MATCH')));

        Test.startTest();
        TruIdKycService.Request request = new TruIdKycService.Request();
        request.applicationId = application.Id;
        request.startNewCheck = true;
        TruIdKycService.Result result = TruIdKycService.runCheck(new List<TruIdKycService.Request>{ request })[0];

        ApplicationForm saved = [SELECT PAN_OCR_Status__c, Aadhaar_OCR_Status__c, KYC_Status__c FROM ApplicationForm WHERE Id = :application.Id];
        Assert.areEqual('Retrying', saved.PAN_OCR_Status__c);
        Assert.areEqual('Verified', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Pending', saved.KYC_Status__c);
        Assert.isTrue(result.retryScheduled);
        TruIdKycRetryJob job = TruIdKycRetryJob.lastScheduledJob;
        Assert.isNotNull(job, '503 is retried');
        Assert.areEqual(1, job.retryNumberByApp.get(application.Id));
        Assert.areEqual(new Set<String>{ 'PAN' }, job.typesByApp.get(application.Id));
    }

    @isTest
    static void retryOneSucceedsAfter503() {
        ApplicationForm application = makeApplication('Submitted');
        previousRounds(application, 0);
        TruIdCalloutMock mock = new TruIdCalloutMock().addPan(200, TruIdCalloutMock.okBody('Priya Sharma', 'ABCPT1234A', 'MATCH'));
        useMock(mock);

        Test.startTest();
        panRetry(application.Id, 1).execute(null);

        ApplicationForm saved = [SELECT PAN_OCR_Status__c, KYC_Status__c, KYC_Result__c, OCR_Retry_Count__c, OCR_PAN_Number__c
                                 FROM ApplicationForm WHERE Id = :application.Id];
        Assert.areEqual('Verified', saved.PAN_OCR_Status__c);
        Assert.areEqual('Completed', saved.KYC_Status__c);
        Assert.areEqual('Match', saved.KYC_Result__c);
        Assert.areEqual(1, saved.OCR_Retry_Count__c);
        Assert.areEqual('XXXXXX234A', saved.OCR_PAN_Number__c);
        Integration_Log__c log = [SELECT Retry_Count__c, Success__c, Document_Type__c FROM Integration_Log__c
                                  WHERE Application_Form__c = :application.Id ORDER BY Retry_Count__c DESC, CreatedDate DESC LIMIT 1];
        Assert.areEqual(1, log.Retry_Count__c, 'the successful retry is logged as retry 1');
        Assert.isTrue(log.Success__c);
        Assert.areEqual(0, mock.aadhaarCalls, 'the verified Aadhaar is not sent again');
        Assert.isNull(TruIdKycRetryJob.lastScheduledJob, 'no more retries needed');
    }

    @isTest
    static void secondFailureSchedulesRetryTwo() {
        ApplicationForm application = makeApplication('Submitted');
        previousRounds(application, 0);
        useMock(new TruIdCalloutMock().addPan(500, '{"error":"server"}'));

        Test.startTest();
        panRetry(application.Id, 1).execute(null);

        Assert.areEqual(2, TruIdKycRetryJob.lastScheduledJob.retryNumberByApp.get(application.Id));
        Assert.areEqual('Pending', [SELECT KYC_Status__c FROM ApplicationForm WHERE Id = :application.Id].KYC_Status__c);
    }

    @isTest
    static void threeFailuresReachTheLimitAndGoToManualReview() {
        ApplicationForm application = makeApplication('Submitted');
        previousRounds(application, 2);
        useMock(new TruIdCalloutMock().addPan(503, '{"error":"busy"}'));

        Test.startTest();
        panRetry(application.Id, 3).execute(null);

        ApplicationForm saved = [SELECT PAN_OCR_Status__c, KYC_Status__c, KYC_Result__c, OCR_Error__c, OCR_Retry_Count__c
                                 FROM ApplicationForm WHERE Id = :application.Id];
        Assert.areEqual('Unreadable', saved.PAN_OCR_Status__c);
        Assert.areEqual('Completed', saved.KYC_Status__c);
        Assert.areEqual('Manual Review', saved.KYC_Result__c, 'after 3 retries the application goes to manual review');
        Assert.areEqual(3, saved.OCR_Retry_Count__c);
        Assert.isTrue(saved.OCR_Error__c.contains('Retry limit reached'));
        Integration_Log__c last = [SELECT Retry_Count__c, Error_Message__c FROM Integration_Log__c
                                   WHERE Application_Form__c = :application.Id AND Retry_Count__c = 3 AND Status_Code__c = 503
                                   ORDER BY CreatedDate DESC LIMIT 1];
        Assert.isTrue(last.Error_Message__c.startsWith('Retry limit reached (3 of 3)'));
        Assert.areEqual(4, [SELECT COUNT() FROM Integration_Log__c WHERE Application_Form__c = :application.Id], 'calls 0, 1, 2, 3 - never more');
        Assert.isNull(TruIdKycRetryJob.lastScheduledJob, 'no 4th retry');
    }

    @isTest
    static void stillUnreadableAtTheLimitAsksForReUpload() {
        ApplicationForm application = makeApplication('Submitted');
        previousRounds(application, 2);
        useMock(new TruIdCalloutMock().addPan(422, TruIdCalloutMock.failBody(422, 'UNABLE_TO_READ', 'Image is blurred')));

        Test.startTest();
        panRetry(application.Id, 3).execute(null);

        ApplicationForm saved = [SELECT PAN_OCR_Status__c, KYC_Result__c, OCR_Error__c FROM ApplicationForm WHERE Id = :application.Id];
        Assert.areEqual('Unreadable', saved.PAN_OCR_Status__c);
        Assert.areEqual('Manual Review', saved.KYC_Result__c);
        Assert.isTrue(saved.OCR_Error__c.contains('re-upload'), saved.OCR_Error__c);
        Assert.isNull(TruIdKycRetryJob.lastScheduledJob);
    }

    @isTest
    static void unreadableMatchStatusIsRetried() {
        ApplicationForm application = makeApplication('Submitted');
        useMock(new TruIdCalloutMock()
            .addPan(200, TruIdCalloutMock.okBody(null, null, 'UNABLE_TO_READ'))
            .addAadhaar(200, TruIdCalloutMock.okBody('Priya Sharma', '1234 5678 9012', 'MATCH')));

        Test.startTest();
        TruIdKycService.checkApplications(new Map<Id, Integer>{ application.Id => 0 }, null);

        ApplicationForm saved = [SELECT PAN_OCR_Status__c, OCR_Error__c FROM ApplicationForm WHERE Id = :application.Id];
        Assert.areEqual('Retrying', saved.PAN_OCR_Status__c);
        Assert.isTrue(saved.OCR_Error__c.contains('UNABLE_TO_READ'));
        Assert.areEqual(1, TruIdKycRetryJob.lastScheduledJob.retryNumberByApp.get(application.Id));
    }

    @isTest
    static void scheduleReallyQueuesTheJob() {
        // Not Submitted, so the "Application Submitted" flow does not also run at stopTest
        ApplicationForm application = makeApplication('Under Review');
        useMock(new TruIdCalloutMock().addPan(200, TruIdCalloutMock.okBody('Priya Sharma', 'ABCPT1234A', 'MATCH')));
        TruIdKycRetryJob.enqueueInTests = true;

        Test.startTest();
        TruIdKycRetryJob.schedule(new Map<Id, Integer>{ application.Id => 1 },
            new Map<Id, Set<String>>{ application.Id => new Set<String>{ 'PAN' } });
        Test.stopTest(); // the queued job runs here

        Assert.areEqual('Verified', [SELECT PAN_OCR_Status__c FROM ApplicationForm WHERE Id = :application.Id].PAN_OCR_Status__c);
        Assert.areEqual(1, [SELECT COUNT() FROM AsyncApexJob WHERE ApexClass.Name = 'TruIdKycRetryJob']);
    }
}
