/**
 * TruIdDigiLockerServiceTest
 * Tests for TruIdDigiLockerService and TruIdDigiLockerClient (KYC via DigiLocker). Synthetic data only;
 * TruID is replaced by TruIdDigiLockerMock. Applicant: Priya Sharma, born 1995-06-15, PAN ABCPT1234A, Aadhaar last 4 9012.
 *
 * Start and Complete are tested separately: a test cannot make a callout after saving records,
 * so "complete" tests first save the session state that "start" would have saved.
 */
@isTest
private class TruIdDigiLockerServiceTest {

    private static final String STATE = 'BD360TESTSTATE';
    private static final String CALLBACK = 'https://nexora.example/callback?code=CODE123secret&codeVerifier=VERIFIERsecret&state=' + STATE;

    /** Priya's application, optionally with a running DigiLocker session. */
    private static ApplicationForm makeApplication(String status, Boolean withSession) {
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPT1234A', 'Salaried', 20000, status, null);
        application.Aadhaar_Last4__c = '9012';
        if (withSession) {
            application.DigiLocker_Session_Id__c = STATE;
        }
        update application;
        return application;
    }

    private static TruIdDigiLockerMock useMock(TruIdDigiLockerMock mock) {
        Test.setMock(HttpCalloutMock.class, mock);
        TruIdKycService.testSetting = TruIdDigiLockerMock.testSetting();
        return mock;
    }

    /** A mock where complete, PAN and Aadhaar all succeed with Priya's synthetic data. */
    private static TruIdDigiLockerMock happyMock() {
        return new TruIdDigiLockerMock()
            .add('complete', 200, TruIdDigiLockerMock.completeOk())
            .add('pan', 200, TruIdDigiLockerMock.panOk('PRIYA SHARMA', 'ABCPT1234A', '1995-06-15'))
            .add('aadhaar', 200, TruIdDigiLockerMock.aadhaarOk('Priya Sharma', 'xxxxxxxx9012', '15-06-1995'));
    }

    private static ApplicationForm reload(Id applicationId) {
        return [SELECT Status__c, KYC_Status__c, KYC_Result__c, KYC_Method__c, DigiLocker_Session_Id__c, PAN_OCR_Status__c,
                       Aadhaar_OCR_Status__c, OCR_Name__c, OCR_PAN_Number__c, OCR_Aadhaar_Last4__c, OCR_Name_Match__c,
                       OCR_DOB_Match__c, OCR_Retry_Count__c, OCR_Error__c, Risk_Rating__c
                FROM ApplicationForm WHERE Id = :applicationId];
    }

    private static List<Integration_Log__c> logs(Id applicationId) {
        return [SELECT Status_Code__c, Retry_Count__c, Success__c, Error_Message__c, Request_Body__c, Response_Body__c,
                       Match_Status__c, Document_Type__c, Endpoint__c
                FROM Integration_Log__c
                WHERE Application_Form__c = :applicationId AND Service_Name__c = :TruIdDigiLockerClient.SERVICE_NAME
                ORDER BY Retry_Count__c, CreatedDate];
    }

    // ---------------- start ----------------

    @isTest
    static void startReturnsLinkAndStoresSession() {
        ApplicationForm application = makeApplication('Submitted', false);
        TruIdDigiLockerMock mock = useMock(new TruIdDigiLockerMock().add('initiate', 200, TruIdDigiLockerMock.initiateOk('truid_state_1')));

        Test.startTest();
        TruIdDigiLockerService.Request request = new TruIdDigiLockerService.Request();
        request.step = TruIdDigiLockerService.STEP_START;
        request.applicationId = application.Id;
        request.consentGiven = true;
        TruIdDigiLockerService.Result result = TruIdDigiLockerService.run(new List<TruIdDigiLockerService.Request>{ request })[0];

        Assert.isTrue(result.success, 'error: ' + result.errorMessage);
        Assert.isTrue(result.digiLockerUrl.startsWith('https://digilocker.example.com/'));
        Assert.areEqual(10, result.linkValidMinutes);
        Assert.areEqual('truid_state_1', reload(application.Id).DigiLocker_Session_Id__c, 'TruID state is kept for the callback check');

        HttpRequest sent = mock.lastRequest.get('initiate');
        Assert.isTrue(sent.getHeader('Authorization').contains('$Credential.BD360_TruID.ApiKey'), 'Basic auth from the External Credential');
        Assert.areEqual(32, sent.getHeader('X-Request-Id').length());
        Assert.isNotNull(sent.getHeader('X-Timestamp'));
        Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(sent.getBody());
        Assert.areEqual(true, body.get('consent'));
        Assert.areEqual('https://nexora.example/callback', body.get('redirect_url'));

        List<Integration_Log__c> rows = logs(application.Id);
        Assert.areEqual(1, rows.size());
        Assert.areEqual(0, rows[0].Retry_Count__c);
        Assert.isTrue(rows[0].Success__c);
        Assert.isFalse(rows[0].Response_Body__c.contains('digilocker.example.com'), 'the link itself is not logged');
    }

    @isTest
    static void startRefusedWhenSwitchedOffOrWithoutConsent() {
        ApplicationForm application = makeApplication('Submitted', false);
        TruIdDigiLockerMock mock = useMock(new TruIdDigiLockerMock().add('initiate', 200, TruIdDigiLockerMock.initiateOk('x')));

        Test.startTest();
        TruIdDigiLockerService.Result noConsent = TruIdDigiLockerService.startSession(application.Id, false);
        TruIdKycService.testSetting.Use_DigiLocker__c = false;
        TruIdDigiLockerService.Result switchedOff = TruIdDigiLockerService.startSession(application.Id, true);
        TruIdDigiLockerService.Result notFound = TruIdDigiLockerService.startSession(null, true);

        Assert.isTrue(noConsent.errorMessage.contains('must agree'));
        Assert.isTrue(switchedOff.errorMessage.contains('switched off'));
        Assert.areEqual('Application not found.', notFound.errorMessage);
        Assert.areEqual(0, mock.calls.get('initiate'), 'no call without consent or while switched off');
    }

    @isTest
    static void notSubscribedIsNotRetried() {
        ApplicationForm application = makeApplication('Submitted', false);
        useMock(new TruIdDigiLockerMock().add('initiate', 403,
            TruIdDigiLockerMock.error(403, 'NO_ACTIVE_SUBSCRIPTION', 'No active subscription for DigiLocker in this environment.')));

        Test.startTest();
        TruIdDigiLockerService.Result result = TruIdDigiLockerService.startSession(application.Id, true);

        Assert.isFalse(result.success);
        Assert.isTrue(result.errorMessage.contains('NO_ACTIVE_SUBSCRIPTION'));
        Assert.isTrue(result.errorMessage.contains('Request the DigiLocker API'));
        List<Integration_Log__c> rows = logs(application.Id);
        Assert.areEqual(1, rows.size(), '403 is never retried');
        Assert.areEqual('NO_ACTIVE_SUBSCRIPTION', rows[0].Match_Status__c);
        Assert.isTrue(reload(application.Id).OCR_Error__c.contains('NO_ACTIVE_SUBSCRIPTION'));
    }

    @isTest
    static void serviceUnavailableThenSuccess() {
        ApplicationForm application = makeApplication('Submitted', false);
        useMock(new TruIdDigiLockerMock()
            .add('initiate', 503, TruIdDigiLockerMock.error(503, 'NO_PROVIDERS', 'Service is currently unavailable.'))
            .add('initiate', 200, TruIdDigiLockerMock.initiateOk('truid_state_2')));

        Test.startTest();
        TruIdDigiLockerService.Result result = TruIdDigiLockerService.startSession(application.Id, true);

        Assert.isTrue(result.success);
        Assert.areEqual(1, result.retryCount, '503 then success = retry 1');
        List<Integration_Log__c> rows = logs(application.Id);
        Assert.areEqual(2, rows.size());
        Assert.areEqual(503, rows[0].Status_Code__c);
        Assert.isTrue(rows[0].Error_Message__c.contains('temporary - retried'));
        Assert.areEqual(1, rows[1].Retry_Count__c);
        Assert.isTrue(rows[1].Success__c);
    }

    // ---------------- complete ----------------

    @isTest
    static void completeWithPanAndAadhaarGivesMatch() {
        ApplicationForm application = makeApplication('Submitted', true);
        TruIdDigiLockerMock mock = useMock(happyMock());

        Test.startTest();
        TruIdDigiLockerService.Request request = new TruIdDigiLockerService.Request();
        request.step = TruIdDigiLockerService.STEP_COMPLETE;
        request.applicationId = application.Id;
        request.callbackUrl = CALLBACK;
        TruIdDigiLockerService.Result result = TruIdDigiLockerService.run(new List<TruIdDigiLockerService.Request>{ request })[0];

        Assert.isTrue(result.success, 'error: ' + result.errorMessage);
        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('DigiLocker', saved.KYC_Method__c);
        Assert.areEqual('Verified', saved.PAN_OCR_Status__c);
        Assert.areEqual('Verified', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Completed', saved.KYC_Status__c);
        Assert.areEqual('Match', saved.KYC_Result__c);
        Assert.areEqual('XXXXXX234A', saved.OCR_PAN_Number__c, 'PAN stored masked');
        Assert.areEqual('9012', saved.OCR_Aadhaar_Last4__c, 'Aadhaar last 4 only');
        Assert.isTrue(saved.OCR_Name_Match__c);
        Assert.isTrue(saved.OCR_DOB_Match__c);
        Assert.isNull(saved.DigiLocker_Session_Id__c, 'a session is used once');
        Assert.isNotNull(saved.Risk_Rating__c, 'risk rating ran');
        Assert.isTrue(result.dobMatch);

        Map<String, Object> completeBody = (Map<String, Object>) JSON.deserializeUntyped(mock.lastRequest.get('complete').getBody());
        Assert.areEqual('CODE123secret', completeBody.get('code'));
        Assert.areEqual('VERIFIERsecret', completeBody.get('code_verifier'));
        Assert.areEqual(STATE, completeBody.get('state'));

        // Privacy: nothing sensitive in the logs
        List<Integration_Log__c> rows = logs(application.Id);
        Assert.areEqual(3, rows.size(), 'complete + PAN + Aadhaar');
        for (Integration_Log__c row : rows) {
            String text = row.Request_Body__c + ' ' + row.Response_Body__c;
            for (String secret : new List<String>{ 'CODE123secret', 'VERIFIERsecret', 'ref_test_123', 'SYNTHETICPHOTO',
                                                   'JVBERi', '600001', 'PRIYA', 'ABCPT1234A', '1995', 'SYNTHETIC FATHER' }) {
                Assert.isFalse(text.containsIgnoreCase(secret), 'log must not contain ' + secret + ': ' + text);
            }
        }
        String allResponses = rows[0].Response_Body__c + rows[1].Response_Body__c + rows[2].Response_Body__c;
        Assert.isTrue(allResponses.contains('XXXXXX234A'), 'masked PAN is logged');
        Assert.isTrue(allResponses.contains('XXXX XXXX 9012'), 'Aadhaar last 4 only');
        Assert.isTrue(allResponses.contains('[removed]'), 'photo / PDF / address removed');
    }

    @isTest
    static void nameMismatchGoesToManualReview() {
        ApplicationForm application = makeApplication('Submitted', true);
        useMock(new TruIdDigiLockerMock()
            .add('complete', 200, TruIdDigiLockerMock.completeOk())
            .add('pan', 200, TruIdDigiLockerMock.panOk('ROHAN GUPTA', 'ABCPT1234A', '1995-06-15'))
            .add('aadhaar', 200, TruIdDigiLockerMock.aadhaarOk('Priya Sharma', 'xxxxxxxx9012', '01-01-1990')));

        Test.startTest();
        TruIdDigiLockerService.completeSession(application.Id, CALLBACK);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Mismatch', saved.PAN_OCR_Status__c);
        Assert.areEqual('Mismatch', saved.Aadhaar_OCR_Status__c, 'date of birth differs');
        Assert.areEqual('Manual Review', saved.KYC_Result__c);
        Assert.isTrue(saved.OCR_Error__c.contains('name'));
        Assert.isTrue(saved.OCR_Error__c.contains('date of birth'));
        Assert.isTrue(saved.OCR_DOB_Match__c, 'PAN date of birth still matches');
    }

    @isTest
    static void panNumberAndAadhaarDigitsAreCompared() {
        ApplicationForm application = makeApplication('Submitted', true);
        useMock(new TruIdDigiLockerMock()
            .add('complete', 200, TruIdDigiLockerMock.completeOk())
            .add('pan', 200, TruIdDigiLockerMock.panOk('Priya Sharma', 'ZZZPZ9999Z', '1995-06-15'))
            .add('aadhaar', 200, TruIdDigiLockerMock.aadhaarOk('Priya Sharma', 'xxxxxxxx1111', '15-06-1995')));

        Test.startTest();
        TruIdDigiLockerService.completeSession(application.Id, CALLBACK);

        ApplicationForm saved = reload(application.Id);
        Assert.isTrue(saved.OCR_Error__c.contains('PAN number'));
        Assert.isTrue(saved.OCR_Error__c.contains('Aadhaar last 4 digits'));
        Assert.areEqual('Manual Review', saved.KYC_Result__c);
    }

    @isTest
    static void consentDeclinedMakesNoCall() {
        ApplicationForm application = makeApplication('Submitted', true);
        TruIdDigiLockerMock mock = useMock(happyMock());

        Test.startTest();
        TruIdDigiLockerService.Result declined = TruIdDigiLockerService.completeSession(application.Id,
            'https://nexora.example/callback?error=access_denied&state=' + STATE);
        TruIdDigiLockerService.Result notUrl = TruIdDigiLockerService.completeSession(application.Id, 'not a url');

        Assert.isTrue(declined.errorMessage.contains('did not give consent'));
        Assert.isTrue(declined.errorMessage.contains('access_denied'));
        Assert.isTrue(notUrl.errorMessage.contains('Paste the full address'));
        Assert.areEqual(0, mock.calls.get('complete'));
        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Submitted', saved.Status__c, 'application stays Submitted so the customer can start again');
        Assert.isTrue(saved.OCR_Error__c.contains('did not give consent'));
    }

    @isTest
    static void callbackFromAnotherSessionIsRefused() {
        ApplicationForm application = makeApplication('Submitted', true);
        TruIdDigiLockerMock mock = useMock(happyMock());

        Test.startTest();
        TruIdDigiLockerService.Result result = TruIdDigiLockerService.completeSession(application.Id,
            'https://nexora.example/callback?code=c&codeVerifier=v&state=SOMEONE_ELSE');

        Assert.isTrue(result.errorMessage.contains('does not belong to the current session'));
        Assert.areEqual(0, mock.calls.get('complete'));
    }

    @isTest
    static void expiredSessionIsNotRetried() {
        ApplicationForm application = makeApplication('Submitted', true);
        useMock(new TruIdDigiLockerMock().add('complete', 404, TruIdDigiLockerMock.error(404, 'NOT_FOUND', 'Record not found.')));

        Test.startTest();
        TruIdDigiLockerService.Result result = TruIdDigiLockerService.completeSession(application.Id, CALLBACK);

        Assert.isFalse(result.success);
        Assert.isTrue(result.errorMessage.contains('expired'));
        Assert.areEqual(1, logs(application.Id).size(), '404 is not retried');
        ApplicationForm saved = reload(application.Id);
        Assert.isNull(saved.DigiLocker_Session_Id__c);
        Assert.areEqual('Submitted', saved.Status__c);
    }

    @isTest
    static void threeFailuresReachTheLimit() {
        ApplicationForm application = makeApplication('Submitted', true);
        useMock(new TruIdDigiLockerMock().add('complete', 502,
            TruIdDigiLockerMock.error(502, 'VERIFICATION_UNAVAILABLE', 'Verification could not be completed.')));

        Test.startTest();
        TruIdDigiLockerService.Result result = TruIdDigiLockerService.completeSession(application.Id, CALLBACK);

        List<Integration_Log__c> rows = logs(application.Id);
        Assert.areEqual(4, rows.size(), 'first call + 3 retries, never more');
        Assert.areEqual(3, rows[3].Retry_Count__c);
        Assert.isTrue(rows[3].Error_Message__c.startsWith('Retry limit reached (3 of 3)'));
        Assert.isTrue(result.errorMessage.startsWith('Retry limit reached'));
        Assert.areEqual(3, result.retryCount);
    }

    @isTest
    static void timeoutIsRetriedAndRateLimitAtTheLimitGivesManualReview() {
        ApplicationForm application = makeApplication('Submitted', true);
        useMock(new TruIdDigiLockerMock()
            .add('complete', 200, TruIdDigiLockerMock.completeOk())
            .add('pan', -1, null)
            .add('pan', 200, TruIdDigiLockerMock.panOk('Priya Sharma', 'ABCPT1234A', '1995-06-15'))
            .add('aadhaar', 429, TruIdDigiLockerMock.error(429, 'RATE_LIMIT_EXCEEDED', 'Too many requests.')));

        Test.startTest();
        TruIdDigiLockerService.completeSession(application.Id, CALLBACK);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Verified', saved.PAN_OCR_Status__c, 'timeout retried, then success');
        Assert.areEqual('Unreadable', saved.Aadhaar_OCR_Status__c, '429 four times = limit reached');
        Assert.areEqual('Manual Review', saved.KYC_Result__c);
        Assert.areEqual(3, saved.OCR_Retry_Count__c);
    }

    @isTest
    static void documentMissingInDigiLockerFailsKyc() {
        ApplicationForm application = makeApplication('Submitted', true);
        useMock(new TruIdDigiLockerMock()
            .add('complete', 200, TruIdDigiLockerMock.completeOk())
            .add('pan', 404, TruIdDigiLockerMock.error(404, 'NOT_FOUND', 'Record not found.'))
            .add('aadhaar', 401, TruIdDigiLockerMock.error(401, null, 'Unauthorized.')));

        Test.startTest();
        TruIdDigiLockerService.completeSession(application.Id, CALLBACK);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Document Missing', saved.PAN_OCR_Status__c);
        Assert.areEqual('Error', saved.Aadhaar_OCR_Status__c);
        Assert.areEqual('Failed', saved.KYC_Status__c);
        Assert.isTrue(saved.OCR_Error__c.contains('not in the customer'));
    }

    @isTest
    static void underReviewApplicationOnlyGetsResultFields() {
        ApplicationForm application = makeApplication('Under Review', true);
        useMock(happyMock());

        Test.startTest();
        TruIdDigiLockerService.completeSession(application.Id, CALLBACK);

        ApplicationForm saved = reload(application.Id);
        Assert.areEqual('Verified', saved.PAN_OCR_Status__c);
        Assert.isNull(saved.KYC_Result__c, 'KYC result only changes while the application is Submitted');
    }

    @isTest
    static void helpersBehave() {
        Assert.isNull(TruIdDigiLockerService.readCallback(null));
        Assert.isNull(TruIdDigiLockerService.readCallback('https://x.example/no-query'));
        Assert.areEqual('a b', TruIdDigiLockerService.readCallback('https://x.example/?code=a%20b#top').get('code'));
        Assert.areEqual(Date.newInstance(1995, 6, 15), TruIdDigiLockerService.parseDate('1995-06-15'));
        Assert.areEqual(Date.newInstance(1995, 6, 15), TruIdDigiLockerService.parseDate('15/06/1995'));
        Assert.isNull(TruIdDigiLockerService.parseDate('not a date'));
        Assert.isNull(TruIdDigiLockerService.parseDate(null));

        TruIdDigiLockerClient.CallResult timeout = new TruIdDigiLockerClient.CallResult();
        timeout.calloutError = 'Read timed out';
        Assert.isTrue(TruIdDigiLockerService.describeFailure('test', timeout).contains('no answer'));
        TruIdDigiLockerClient.CallResult refused = new TruIdDigiLockerClient.CallResult();
        refused.statusCode = 401;
        Assert.isTrue(TruIdDigiLockerService.describeFailure('test', refused).contains('ApiKey'));
        refused.statusCode = 403;
        Assert.isTrue(TruIdDigiLockerService.describeFailure('test', refused).contains('IP allow-list'));

        Assert.areEqual('XXXXXX234A', TruIdDigiLockerClient.maskPan('abcpt1234a'));
        Assert.areEqual('', TruIdDigiLockerClient.lastFourDigits(null));
        TruID_Setting__mdt blank = new TruID_Setting__mdt();
        Assert.isTrue(TruIdDigiLockerClient.basicAuthFormula(blank).contains('$Credential.BD360_TruID.Password'));

        // Only one application per call
        List<TruIdDigiLockerService.Result> results = TruIdDigiLockerService.run(new List<TruIdDigiLockerService.Request>{
            new TruIdDigiLockerService.Request(), new TruIdDigiLockerService.Request() });
        Assert.areEqual(2, results.size());
        Assert.isTrue(results[1].errorMessage.contains('one application'));
    }
}
