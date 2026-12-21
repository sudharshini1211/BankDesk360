/**
 * TruIdOkycServiceTest
 * Tests for TruIdOkycService (Aadhaar OKYC). Callouts are answered by MockTruIdBridge, which runs the real
 * mock TruID OKYC endpoints. Applicant: Priya Sharma, born 1995-06-15, Aadhaar last 4 9012. Synthetic data only.
 *
 * Generate and Verify are tested separately: a test cannot make a callout after saving records, so the
 * Verify tests build the session id the way the mock does (MOCKSESS-<last 4>-<epoch ms>).
 */
@isTest
private class TruIdOkycServiceTest {

    private static ApplicationForm makeApplication(String status) {
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPT1234A', 'Salaried', 20000, status, null);
        application.Aadhaar_Last4__c = '9012';
        update application;
        return application;
    }

    private static MockTruIdBridge useBridge() {
        MockTruIdBridge bridge = new MockTruIdBridge();
        Test.setMock(HttpCalloutMock.class, bridge);
        TruIdKycService.testSetting = MockTruIdBridge.mockProfileSetting();
        return bridge;
    }

    private static String freshSession(String last4) {
        return 'MOCKSESS-' + last4 + '-' + Datetime.now().getTime();
    }

    private static ApplicationForm reload(Id applicationId) {
        return [SELECT KYC_Status__c, KYC_Result__c, KYC_Method__c, Aadhaar_OCR_Status__c, OCR_Name__c, OCR_Aadhaar_Last4__c,
                       OCR_Name_Match__c, OCR_DOB_Match__c, OCR_Error__c
                FROM ApplicationForm WHERE Id = :applicationId];
    }

    private static List<Integration_Log__c> logsFor(Id applicationId) {
        return [SELECT Request_Body__c, Response_Body__c, Status_Code__c, Retry_Count__c, Service_Name__c, Error_Message__c
                FROM Integration_Log__c WHERE Application_Form__c = :applicationId ORDER BY Retry_Count__c];
    }

    // ------------------------------------------------------------------ GenerateOtp

    @isTest
    static void generateOtpReturnsSessionAndNeverLogsTheNumber() {
        ApplicationForm application = makeApplication('Submitted');
        MockTruIdBridge bridge = useBridge();

        Test.startTest();
        TruIdOkycService.Request request = new TruIdOkycService.Request();
        request.step = TruIdOkycService.STEP_GENERATE;
        request.applicationId = application.Id;
        request.consentGiven = true;
        request.aadhaarNumber = '9999 8888 9012';
        TruIdOkycService.Result result = TruIdOkycService.run(new List<TruIdOkycService.Request>{ request })[0];

        Assert.isTrue(result.success, 'message: ' + result.errorMessage);
        Assert.isTrue(result.sessionId.startsWith('MOCKSESS-9012-'));
        Assert.areEqual('XXXX XXXX 9012', result.maskedAadhaar);
        Assert.isTrue(result.message.contains('XXXX XXXX 9012'));
        Assert.areEqual('999988889012', bridge.lastBody().get('aadhaar_number'), 'TruID receives the cleaned number');

        List<Integration_Log__c> logs = logsFor(application.Id);
        Assert.areEqual(1, logs.size());
        Assert.areEqual(TruIdOkycService.SERVICE_NAME, logs[0].Service_Name__c);
        Assert.isFalse(logs[0].Request_Body__c.contains('999988889012'), 'full Aadhaar never logged');
        Assert.isFalse(logs[0].Response_Body__c.contains('MOCKSESS'), 'session id logged only as [present]');
        Assert.isNull(reload(application.Id).KYC_Method__c, 'step 1 does not change the application');
    }

    @isTest
    static void generateOtpRefusesBadInputWithoutACall() {
        ApplicationForm application = makeApplication('Submitted');
        MockTruIdBridge bridge = useBridge();

        Test.startTest();
        Assert.isTrue(TruIdOkycService.generateOtp(application.Id, '9999 8888 9012', false).errorMessage.contains('agree'));
        Assert.isTrue(TruIdOkycService.generateOtp(application.Id, '1234', true).errorMessage.contains('12-digit'));
        Assert.isTrue(TruIdOkycService.generateOtp(application.Id, null, true).errorMessage.contains('12-digit'));
        Assert.areEqual('Application not found.', TruIdOkycService.generateOtp(null, '999988889012', true).errorMessage);

        TruIdKycService.testSetting.Use_OKYC__c = false;
        Assert.isTrue(TruIdOkycService.generateOtp(application.Id, '999988889012', true).errorMessage.contains('switched off'));
        Assert.areEqual(0, bridge.requests.size(), 'no call for any of these');
    }

    @isTest
    static void mobileNotLinkedGivesClearMessage() {
        ApplicationForm application = makeApplication('Submitted');
        useBridge();

        Test.startTest();
        TruIdOkycService.Result result = TruIdOkycService.generateOtp(application.Id, '9999-8888-0000', true);
        Assert.isFalse(result.success);
        Assert.isTrue(result.errorMessage.contains('No mobile number is linked'), 'message: ' + result.errorMessage);
        Assert.isTrue(result.errorMessage.contains('XXXX XXXX 0000'));
    }

    @isTest
    static void temporaryFailureIsRetriedThenLimitReached() {
        ApplicationForm application = makeApplication('Submitted');
        MockTruIdBridge bridge = useBridge().forceStatus(502).forceStatus(503).forceStatus(429).forceStatus(502);

        Test.startTest();
        TruIdOkycService.Result result = TruIdOkycService.generateOtp(application.Id, '999988889012', true);
        Assert.isFalse(result.success);
        Assert.areEqual(4, bridge.requests.size(), 'first try + 3 retries');
        Assert.areEqual(3, result.retryCount);
        Assert.isTrue(result.errorMessage.startsWith('Retry limit reached'), 'message: ' + result.errorMessage);
        Assert.areEqual(4, logsFor(application.Id).size(), 'one log row per attempt');
    }

    // ------------------------------------------------------------------ VerifyOtp

    @isTest
    static void verifyOtpSavesMatchAndRatesTheApplication() {
        ApplicationForm application = makeApplication('Submitted');
        application.PAN_OCR_Status__c = 'Verified'; // PAN already checked by OCR (no Match without it, A66)
        update application;
        MockTruIdBridge bridge = useBridge();

        Test.startTest();
        TruIdOkycService.Request request = new TruIdOkycService.Request();
        request.step = TruIdOkycService.STEP_VERIFY;
        request.applicationId = application.Id;
        request.sessionId = freshSession('9012');
        request.otp = '123 456';
        List<TruIdOkycService.Result> results = TruIdOkycService.run(new List<TruIdOkycService.Request>{ request, request });
        TruIdOkycService.Result result = results[0];

        Assert.isTrue(result.success, 'message: ' + result.errorMessage);
        Assert.areEqual('Only one application can be checked at a time.', results[1].errorMessage);
        Assert.areEqual('Verified', result.aadhaarStatus);
        Assert.areEqual('OKYC', result.kycMethod);
        Assert.areEqual('123456', bridge.lastBody().get('otp'), 'spaces removed');
        Assert.areEqual('Priya Sharma', bridge.lastBody().get('applicant_name'));

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('OKYC', saved.KYC_Method__c);
        Assert.areEqual('Verified', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('9012', saved.OCR_Aadhaar_Last4__c);
        Assert.areEqual('PRIYA SHARMA', saved.OCR_Name__c);
        Assert.isTrue(saved.OCR_Name_Match__c);
        Assert.isTrue(saved.OCR_DOB_Match__c);
        Assert.areEqual('Completed', saved.KYC_Status__c);
        Assert.areEqual('Match', saved.KYC_Result__c);

        Integration_Log__c log = logsFor(application.Id)[0];
        Assert.isTrue(log.Request_Body__c.contains('otp=[redacted]'));
        Assert.isFalse(log.Request_Body__c.contains('123456'), 'OTP never logged');
        Assert.isFalse(log.Response_Body__c.contains('Jayanagar'), 'address never logged');
        Assert.isTrue(log.Response_Body__c.contains('XXXX XXXX 9012'));
    }

    @isTest
    static void verifiedAadhaarWithoutPanStaysPending() {
        ApplicationForm application = makeApplication('Submitted');
        useBridge();

        Test.startTest();
        TruIdOkycService.Result result = TruIdOkycService.verifyOtp(application.Id, freshSession('9012'), '123456');
        Assert.isTrue(result.success);
        Assert.areEqual('Verified', result.aadhaarStatus);
        Assert.areEqual('Pending', result.kycStatus);
        Assert.areEqual(TruIdKycService.PAN_STILL_NEEDED, result.errorMessage);
        ApplicationForm saved = reload(application.Id);
        Assert.isNull(saved.KYC_Result__c, 'no Match without a verified PAN');
        Assert.areEqual('OKYC', saved.KYC_Method__c);
    }

    @isTest
    static void differentAadhaarGoesToManualReview() {
        ApplicationForm application = makeApplication('Submitted');
        useBridge();

        Test.startTest();
        TruIdOkycService.Result result = TruIdOkycService.verifyOtp(application.Id, freshSession('1111'), '123456');
        Assert.areEqual('Mismatch', result.aadhaarStatus);
        Assert.isTrue(result.errorMessage.contains('Aadhaar last 4 digits'));
        Assert.areEqual('Manual Review', reload(application.Id).KYC_Result__c);
    }

    @isTest
    static void underReviewApplicationOnlyGetsResultFields() {
        ApplicationForm application = makeApplication('Under Review');
        useBridge();

        Test.startTest();
        TruIdOkycService.Result result = TruIdOkycService.verifyOtp(application.Id, freshSession('9012'), '123456');
        Assert.isTrue(result.success);
        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Verified', saved.Aadhaar_OCR_Status__c);
        Assert.isNull(saved.KYC_Result__c, 'KYC decision only for Submitted applications');
    }

    @isTest
    static void wrongOtpGivesMessageAndLeavesApplicationUnchanged() {
        ApplicationForm application = makeApplication('Submitted');
        useBridge();

        Test.startTest();
        TruIdOkycService.Result wrong = TruIdOkycService.verifyOtp(application.Id, freshSession('9012'), '000000');
        Assert.isTrue(wrong.errorMessage.contains('OTP is not correct'), 'message: ' + wrong.errorMessage);
        Assert.isNull(reload(application.Id).KYC_Method__c, 'application unchanged');
        Assert.areEqual(1, logsFor(application.Id).size(), 'the failed call is still logged');
    }

    @isTest
    static void expiredSessionGivesMessage() {
        ApplicationForm application = makeApplication('Submitted');
        useBridge();

        Test.startTest();
        Long old = Datetime.now().getTime() - (11 * 60 * 1000);
        TruIdOkycService.Result expired = TruIdOkycService.verifyOtp(application.Id, 'MOCKSESS-9012-' + old, '123456');
        Assert.isTrue(expired.errorMessage.contains('expired'), 'message: ' + expired.errorMessage);
    }

    @isTest
    static void unknownSessionGivesMessage() {
        ApplicationForm application = makeApplication('Submitted');
        useBridge();

        Test.startTest();
        TruIdOkycService.Result badSession = TruIdOkycService.verifyOtp(application.Id, 'NOT-A-SESSION', '123456');
        Assert.isTrue(badSession.errorMessage.contains('expired'), 'message: ' + badSession.errorMessage);
    }

    @isTest
    static void verifyRefusesMissingInputWithoutACall() {
        ApplicationForm application = makeApplication('Submitted');
        MockTruIdBridge bridge = useBridge();

        Test.startTest();
        Assert.isTrue(TruIdOkycService.verifyOtp(application.Id, null, '123456').errorMessage.contains('No OTP session'));
        Assert.isTrue(TruIdOkycService.verifyOtp(application.Id, freshSession('9012'), ' ').errorMessage.contains('Enter the OTP'));
        Assert.isTrue(TruIdOkycService.verifyOtp(application.Id, freshSession('9012'), null).errorMessage.contains('Enter the OTP'));
        Assert.areEqual(0, bridge.requests.size());
    }

    @isTest
    static void providerRefusalIsDescribed() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdKycService.testSetting = MockTruIdBridge.mockProfileSetting();
        Test.setMock(HttpCalloutMock.class, new TruIdCalloutMock().addAadhaar(401,
            '{"status":"failure","error":{"code":"unauthorized","message":"Missing or invalid credentials."}}'));

        Test.startTest();
        TruIdOkycService.Result result = TruIdOkycService.verifyOtp(application.Id, freshSession('9012'), '123456');
        Assert.isTrue(result.errorMessage.contains('HTTP 401 UNAUTHORIZED'), 'message: ' + result.errorMessage);
    }

    @isTest
    static void noAnswerIsDescribed() {
        ApplicationForm application = makeApplication('Submitted');
        TruIdKycService.testSetting = MockTruIdBridge.mockProfileSetting();
        Test.setMock(HttpCalloutMock.class, new TruIdCalloutMock().addAadhaar(-2, ''));

        Test.startTest();
        TruIdOkycService.Result result = TruIdOkycService.generateOtp(application.Id, '999988889012', true);
        Assert.isTrue(result.errorMessage.contains('no answer from TruID'), 'message: ' + result.errorMessage);
    }

    @isTest
    static void helpersBehave() {
        Assert.areEqual('XXXX XXXX 9012', TruIdOkycService.maskAadhaar('999988889012'));
        Assert.areEqual(Date.newInstance(1995, 6, 15), TruIdOkycService.parseDate('15-06-1995'));
        Assert.areEqual(Date.newInstance(1995, 6, 15), TruIdOkycService.parseDate('1995-06-15'));
        Assert.isNull(TruIdOkycService.parseDate('not a date'));
        Assert.isNull(TruIdOkycService.parseDate(null));
    }
}
