/**
 * TruIdMockContractTest
 * Proves that BankDesk360's TruID OCR and DigiLocker code works with the mock TruID API (TruID_Setting "Mock"
 * profile, A65). Callouts are answered by MockTruIdBridge, which runs the real MockTruId* REST classes.
 * Applicant: Priya Sharma, born 1995-06-15, PAN ABCPT1234A, Aadhaar last 4 9012. Synthetic data only.
 * The last letter of the PAN picks the mock scenario (X = mismatch, M = unreadable / not found, F = error).
 */
@isTest
private class TruIdMockContractTest {

    private static ApplicationForm makeApplication(String pan, String status) {
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', pan, 'Salaried', 20000, status, null);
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

    private static TruIdKycService.Result runOcr(Id applicationId) {
        TruIdKycService.Request request = new TruIdKycService.Request();
        request.applicationId = applicationId;
        request.startNewCheck = true;
        return TruIdKycService.runCheck(new List<TruIdKycService.Request>{ request })[0];
    }

    private static ApplicationForm reload(Id applicationId) {
        return [SELECT KYC_Status__c, KYC_Result__c, KYC_Method__c, PAN_OCR_Status__c, Aadhaar_OCR_Status__c, OCR_Name__c,
                       OCR_PAN_Number__c, OCR_Aadhaar_Last4__c, OCR_Name_Match__c, OCR_DOB_Match__c, OCR_Error__c,
                       DigiLocker_Session_Id__c
                FROM ApplicationForm WHERE Id = :applicationId];
    }

    // ------------------------------------------------------------------ OCR

    @isTest
    static void ocrMockSuccessGivesMatch() {
        ApplicationForm application = makeApplication('ABCPT1234A', 'Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN card');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar front');
        MockTruIdBridge bridge = useBridge();

        Test.startTest();
        TruIdKycService.Result result = runOcr(application.Id);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Verified', saved.PAN_OCR_Status__c, 'message: ' + result.errorMessage);
        Assert.areEqual('Verified', saved.Aadhaar_OCR_Status__c, 'message: ' + result.errorMessage);
        Assert.areEqual('XXXXXX234A', saved.OCR_PAN_Number__c);
        Assert.areEqual('9012', saved.OCR_Aadhaar_Last4__c);
        Assert.areEqual('PRIYA SHARMA', saved.OCR_Name__c);
        Assert.areEqual('Completed', saved.KYC_Status__c);
        Assert.areEqual('Match', saved.KYC_Result__c);

        // The request follows the mock contract and carries no login header of its own
        Assert.areEqual(2, bridge.requests.size());
        HttpRequest panRequest = bridge.requests[0];
        Assert.isTrue(panRequest.getEndpoint().startsWith('callout:TruID_Mock/services/kyc/document-ocr'));
        Assert.isNull(panRequest.getHeader('Authorization'), 'the Named Credential adds the login header');
        Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(panRequest.getBody());
        Assert.areEqual('PAN', body.get('document_type'));
        Assert.isNotNull(body.get('document_image'));
        Assert.areEqual('Priya Sharma', body.get('applicant_name'));
        Assert.areEqual('1995-06-15', body.get('applicant_dob'));
        Assert.areEqual('success', body.get('mock_scenario'));
        Assert.areEqual('9012', bridge.lastBody().get('applicant_document_number'), 'only the Aadhaar last 4 is sent');

        for (Integration_Log__c log : [SELECT Request_Body__c, Response_Body__c, Match_Status__c FROM Integration_Log__c
                                       WHERE Application_Form__c = :application.Id]) {
            Assert.isTrue(log.Request_Body__c.contains('also sent: '));
            Assert.areEqual('SUCCESS', log.Match_Status__c);
            Assert.isFalse(log.Response_Body__c.contains('Jayanagar'), 'address never logged');
            Assert.isFalse(log.Response_Body__c.contains('PRIYA'), 'name never logged');
            Assert.isFalse(log.Response_Body__c.contains('1995-06-15'), 'date of birth never logged');
            Assert.isTrue(log.Response_Body__c.contains('[present]'));
        }
    }

    @isTest
    static void ocrMockMismatchGoesToManualReview() {
        ApplicationForm application = makeApplication('ABCPT1234X', 'Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN card');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar front');
        useBridge();

        Test.startTest();
        runOcr(application.Id);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Mismatch', saved.PAN_OCR_Status__c);
        Assert.areEqual('RAHUL VERMA', saved.OCR_Name__c);
        Assert.isFalse(saved.OCR_Name_Match__c);
        Assert.areEqual('Manual Review', saved.KYC_Result__c);
    }

    @isTest
    static void ocrMockUnreadableAndErrorAreRetried() {
        ApplicationForm unreadable = makeApplication('ABCPT1234M', 'Submitted');
        TruIdCalloutMock.attachFile(unreadable.Id, 'PAN card');
        TruIdCalloutMock.attachFile(unreadable.Id, 'Aadhaar front');
        useBridge();

        Test.startTest();
        TruIdKycService.Result result = runOcr(unreadable.Id);
        Assert.isTrue(result.retryScheduled, '422 document_unreadable is a retryable status');
        Assert.areEqual('Retrying', reload(unreadable.Id).PAN_OCR_Status__c);
        Assert.areEqual('Pending', reload(unreadable.Id).KYC_Status__c);
        Integration_Log__c log = [SELECT Status_Code__c, Match_Status__c FROM Integration_Log__c
                                  WHERE Application_Form__c = :unreadable.Id LIMIT 1];
        Assert.areEqual(422, log.Status_Code__c);
        Assert.areEqual('DOCUMENT_UNREADABLE', log.Match_Status__c, 'error.code is used as the match status');
    }

    @isTest
    static void ocrMockProviderErrorIsRetried() {
        ApplicationForm application = makeApplication('ABCPT1234F', 'Submitted');
        TruIdCalloutMock.attachFile(application.Id, 'PAN card');
        TruIdCalloutMock.attachFile(application.Id, 'Aadhaar front');
        useBridge();

        Test.startTest();
        TruIdKycService.Result result = runOcr(application.Id);
        Assert.isTrue(result.retryScheduled, 'HTTP 500 provider_error is retried');
        Assert.areEqual('Retrying', reload(application.Id).Aadhaar_OCR_Status__c);
    }

    // ------------------------------------------------------------------ DigiLocker (mock mode)

    @isTest
    static void digiLockerMockModeStartThenCompleteGivesMatch() {
        ApplicationForm application = makeApplication('ABCPT1234A', 'Submitted');
        application.PAN_OCR_Status__c = 'Verified'; // PAN already checked by OCR (no Match without it, A66)
        update application;
        MockTruIdBridge bridge = useBridge();

        // Start: no initiate path in the Mock profile -> our own consent link, no callout
        TruIdDigiLockerService.Result started = TruIdDigiLockerService.startSession(application.Id, true);
        Assert.isTrue(started.success, 'message: ' + started.errorMessage);
        Assert.areEqual(0, bridge.requests.size(), 'no initiate call');
        String state = reload(application.Id).DigiLocker_Session_Id__c;
        Assert.isTrue(started.digiLockerUrl.contains('code=MOCKCONSENT') && started.digiLockerUrl.endsWith('state=' + state));

        Test.startTest();
        TruIdDigiLockerService.Result done = TruIdDigiLockerService.completeSession(application.Id, started.digiLockerUrl);
        Assert.isTrue(done.success, 'message: ' + done.errorMessage);
        Assert.areEqual(1, bridge.requests.size(), 'no complete call and no PAN call: only Aadhaar');
        Map<String, Object> body = bridge.lastBody();
        Assert.areEqual(state, body.get('digilocker_token'));
        Assert.areEqual('9012', body.get('applicant_document_number'));
        Assert.isNull(bridge.requests[0].getHeader('Authorization'), 'the Named Credential adds the login header');

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Verified', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Verified', saved.PAN_OCR_Status__c, 'PAN is not fetched by the mock: the earlier OCR result stays');
        Assert.areEqual('9012', saved.OCR_Aadhaar_Last4__c);
        Assert.isTrue(saved.OCR_Name_Match__c);
        Assert.isTrue(saved.OCR_DOB_Match__c);
        Assert.areEqual('DigiLocker', saved.KYC_Method__c);
        Assert.areEqual('Completed', saved.KYC_Status__c);
        Assert.areEqual('Match', saved.KYC_Result__c);
        Assert.isNull(saved.DigiLocker_Session_Id__c, 'session used once');

        Integration_Log__c log = [SELECT Response_Body__c, Service_Name__c FROM Integration_Log__c
                                  WHERE Application_Form__c = :application.Id LIMIT 1];
        Assert.areEqual(TruIdDigiLockerClient.SERVICE_NAME, log.Service_Name__c);
        Assert.isTrue(log.Response_Body__c.contains('XXXX XXXX 9012'));
        Assert.isFalse(log.Response_Body__c.contains('Jayanagar'), 'address never logged');
        Assert.isFalse(log.Response_Body__c.contains('PRIYA'), 'name never logged');
    }

    @isTest
    static void digiLockerMockConsentMissingFailsKyc() {
        ApplicationForm application = makeApplication('ABCPT1234X', 'Submitted');
        application.DigiLocker_Session_Id__c = 'BD360TESTSTATE';
        update application;
        useBridge();

        Test.startTest();
        TruIdDigiLockerService.Result done = TruIdDigiLockerService.completeSession(application.Id,
            'https://nexora.example/s/?code=MOCKCONSENT&state=BD360TESTSTATE');
        Assert.isTrue(done.errorMessage.contains('CONSENT_NOT_FOUND'), 'message: ' + done.errorMessage);
        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Error', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Failed', saved.KYC_Status__c);
    }

    @isTest
    static void digiLockerMockUnavailableIsRetriedThenSucceeds() {
        ApplicationForm application = makeApplication('ABCPT1234A', 'Submitted');
        application.PAN_OCR_Status__c = 'Verified';
        application.DigiLocker_Session_Id__c = 'BD360TESTSTATE';
        update application;
        MockTruIdBridge bridge = useBridge().forceStatus(502);

        Test.startTest();
        TruIdDigiLockerService.Result done = TruIdDigiLockerService.completeSession(application.Id,
            'https://nexora.example/s/?code=MOCKCONSENT&state=BD360TESTSTATE');
        Assert.isTrue(done.success, 'message: ' + done.errorMessage);
        Assert.areEqual(2, bridge.requests.size(), '502 then success');
        Assert.areEqual(1, done.retryCount);
        Assert.areEqual('Match', reload(application.Id).KYC_Result__c);
    }

    @isTest
    static void digiLockerAadhaarOnlyWaitsForPan() {
        ApplicationForm application = makeApplication('ABCPT1234A', 'Submitted');
        application.DigiLocker_Session_Id__c = 'BD360TESTSTATE';
        update application;
        useBridge();

        Test.startTest();
        TruIdDigiLockerService.Result done = TruIdDigiLockerService.completeSession(application.Id,
            'https://nexora.example/s/?code=MOCKCONSENT&state=BD360TESTSTATE');
        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Verified', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Pending', saved.KYC_Status__c, 'no Match without a verified PAN');
        Assert.isNull(saved.KYC_Result__c);
        Assert.areEqual(TruIdKycService.PAN_STILL_NEEDED, saved.OCR_Error__c);
        Assert.areEqual(TruIdKycService.PAN_STILL_NEEDED, done.errorMessage);
    }

    @isTest
    static void ocrChecksOnlyThePanAfterAadhaarOtp() {
        ApplicationForm application = makeApplication('ABCPT1234A', 'Submitted');
        application.Aadhaar_OCR_Status__c = 'Verified';
        application.KYC_Method__c = 'OKYC';
        update application;
        TruIdCalloutMock.attachFile(application.Id, 'PAN card'); // no Aadhaar file needed
        MockTruIdBridge bridge = useBridge();

        Test.startTest();
        TruIdKycService.Result result = runOcr(application.Id);
        Assert.areEqual(1, bridge.requests.size(), 'only the PAN is sent to OCR');
        Assert.areEqual('PAN', bridge.lastBody().get('document_type'));
        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Verified', saved.PAN_OCR_Status__c, 'message: ' + result.errorMessage);
        Assert.areEqual('Match', saved.KYC_Result__c);
        Assert.areEqual('OKYC', saved.KYC_Method__c, 'the Aadhaar route stays recorded');
    }

    @isTest
    static void panRuleDecisions() {
        Assert.areEqual('Match', TruIdKycService.decideWithPan('Verified', 'Verified'));
        Assert.areEqual('Manual Review', TruIdKycService.decideWithPan('Mismatch', 'Verified'));
        Assert.areEqual('Manual Review', TruIdKycService.decideWithPan('Unreadable', 'Verified'));
        Assert.areEqual('Manual Review', TruIdKycService.decideWithPan(null, 'Mismatch'));
        Assert.isNull(TruIdKycService.decideWithPan(null, 'Verified'));
        Assert.isNull(TruIdKycService.decideWithPan('Retrying', 'Verified'));
    }

    // ------------------------------------------------------------------ settings and helpers

    @isTest
    static void profileSwitchAndHelpers() {
        // The deployed Mock profile, with the switches taken from Default
        TruID_Setting__mdt chosen = MockTruIdBridge.mockProfileSetting();
        Assert.areEqual('TruID_Mock', chosen.Named_Credential__c);
        Assert.isTrue(chosen.Auth_From_Named_Credential__c);
        Assert.isTrue(chosen.Use_OKYC__c, 'switch comes from Default');
        TruID_Setting__mdt off = TruIdKycService.applyProfile(new TruID_Setting__mdt(Use_TruID__c = false), TruID_Setting__mdt.getInstance('Mock'));
        Assert.isFalse(off.Use_TruID__c);
        // No profile -> Default itself
        TruID_Setting__mdt plain = new TruID_Setting__mdt(Named_Credential__c = 'BD360_TruID');
        Assert.areEqual('BD360_TruID', TruIdKycService.applyProfile(plain, null).Named_Credential__c);
        // getSetting reads the org's Default record (Active Profile blank in source = real TruID)
        Assert.isNotNull(TruIdKycService.getSetting());

        Assert.areEqual('X', TruIdKycService.scenarioLetter('abcpt1234x'));
        Assert.isNull(TruIdKycService.scenarioLetter('ABCPT1234A'));
        Assert.isNull(TruIdKycService.scenarioLetter(null));
        Assert.areEqual('mismatch', TruIdKycService.ocrScenario('X'));
        Assert.areEqual('unreadable', TruIdKycService.ocrScenario('M'));
        Assert.areEqual('error', TruIdKycService.ocrScenario('F'));
        Assert.areEqual('success', TruIdKycService.ocrScenario(null));
        Assert.areEqual('not_found', TruIdDigiLockerService.digiLockerScenario('M'));
        Assert.areEqual('error', TruIdDigiLockerService.digiLockerScenario('F'));
        Assert.areEqual('success', TruIdDigiLockerService.digiLockerScenario(null));
        Assert.isTrue(TruIdKycService.numbersMatch('ABCPT1234A', 'XXXXXX234A'));
        Assert.isFalse(TruIdKycService.numbersMatch('ABCPT1234A', 'XXXXXX234K'));
        Assert.isTrue(TruIdKycService.numbersMatch('abcpt 1234a', 'ABCPT1234A'));

        // No field names in the setting = nothing extra is sent (real TruID)
        Assert.isTrue(TruIdKycService.applicantFields(new TruID_Setting__mdt(), new Applicant(LastName = 'Sharma'), '1234', 'success').isEmpty());
    }
}
