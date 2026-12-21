/**
 * MockTruIdApiTest
 * Tests for the mock TruID API: MockTruIdSupport, MockTruIdOcrApi, MockTruIdDigiLockerApi,
 * MockTruIdOkycGenerateOtpApi, MockTruIdOkycGetResultApi.
 *
 * Every test builds a RestRequest the way Salesforce would for a real call, runs the endpoint
 * method, and reads the status code and JSON from RestContext.response.
 * The credentials come from the deployed Mock_TruID_Setting__mdt.Default record, so the tests still
 * pass after the admin changes the password in Setup.
 */
@IsTest
private class MockTruIdApiTest {

    // ------------------------------------------------------------------ helpers

    /** "Basic base64(username:password)" for the Default setting record. */
    private static String goodAuth() {
        Mock_TruID_Setting__mdt setting = Mock_TruID_Setting__mdt.getInstance('Default');
        return 'Basic ' + EncodingUtil.base64Encode(Blob.valueOf(setting.Username__c + ':' + setting.Password__c));
    }

    /** Sets up RestContext with a JSON body and one optional header. */
    private static void prepare(Map<String, Object> body, String headerName, String headerValue) {
        RestRequest request = new RestRequest();
        request.httpMethod = 'POST';
        request.requestBody = Blob.valueOf(body == null ? '' : JSON.serialize(body));
        if (headerName != null) {
            request.headers.put(headerName, headerValue);
        }
        RestContext.request = request;
        RestContext.response = new RestResponse();
    }

    /** Same as above with a good Authorization header. */
    private static void prepare(Map<String, Object> body) {
        prepare(body, 'Authorization', goodAuth());
    }

    /** The response JSON as a map. */
    private static Map<String, Object> responseJson() {
        return (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());
    }

    private static Map<String, Object> data() {
        return (Map<String, Object>) responseJson().get('data');
    }

    private static String errorCode() {
        return (String) ((Map<String, Object>) responseJson().get('error')).get('code');
    }

    // ------------------------------------------------------------------ authentication (401)

    @IsTest
    static void noHeaderIsRejected() {
        prepare(new Map<String, Object>{ 'document_image' => 'aGVsbG8=' }, null, null);
        MockTruIdOcrApi.readDocument();
        Assert.areEqual(401, RestContext.response.statusCode);
        Assert.areEqual('failure', responseJson().get('status'));
        Assert.areEqual('unauthorized', errorCode());
    }

    @IsTest
    static void authProblemsAreDescribedWithoutValues() {
        Assert.isTrue(MockTruIdSupport.describeAuthProblem(null).startsWith('Missing credentials'));
        Assert.isTrue(MockTruIdSupport.describeAuthProblem('Basic ' + EncodingUtil.base64Encode(Blob.valueOf(':'))).contains('empty'));
        Assert.isTrue(MockTruIdSupport.describeAuthProblem('Basic ' + EncodingUtil.base64Encode(Blob.valueOf('a:b'))).contains('does not match'));
        Assert.isTrue(MockTruIdSupport.describeAuthProblem('Basic %%%').contains('not "Basic'));
    }

    @IsTest
    static void wrongCredentialsAreRejected() {
        String wrong = 'Basic ' + EncodingUtil.base64Encode(Blob.valueOf('someone:wrong-password'));
        prepare(new Map<String, Object>{ 'digilocker_token' => 'T1' }, 'Authorization', wrong);
        MockTruIdDigiLockerApi.fetchAadhaar();
        Assert.areEqual(401, RestContext.response.statusCode);
    }

    @IsTest
    static void bearerAndBadBase64AreRejected() {
        prepare(new Map<String, Object>(), 'Authorization', 'Bearer abc');
        MockTruIdOkycGenerateOtpApi.generateOtp();
        Assert.areEqual(401, RestContext.response.statusCode);

        prepare(new Map<String, Object>(), 'Authorization', 'Basic %%%not-base64%%%');
        MockTruIdOkycGetResultApi.getResult();
        Assert.areEqual(401, RestContext.response.statusCode);
    }

    @IsTest
    static void lowerCaseHeaderAndFallbackHeaderAreAccepted() {
        prepare(new Map<String, Object>{ 'document_image' => 'aGVsbG8=' }, 'authorization', goodAuth());
        MockTruIdOcrApi.readDocument();
        Assert.areEqual(200, RestContext.response.statusCode, 'header name is case-insensitive');

        prepare(new Map<String, Object>{ 'document_image' => 'aGVsbG8=' }, 'X-TruID-Auth', goodAuth());
        MockTruIdOcrApi.readDocument();
        Assert.areEqual(200, RestContext.response.statusCode, 'X-TruID-Auth fallback works');
    }

    // ------------------------------------------------------------------ document OCR

    @IsTest
    static void ocrAadhaarSuccessEchoesApplicant() {
        prepare(new Map<String, Object>{
            'document_image' => 'aGVsbG8=', 'applicant_name' => 'Priya Sharma', 'applicant_dob' => '1992-05-14'
        });
        MockTruIdOcrApi.readDocument();
        Assert.areEqual(200, RestContext.response.statusCode);
        Map<String, Object> json = responseJson();
        Assert.areEqual('success', json.get('status'));
        Assert.isTrue(((String) json.get('request_id')).startsWith('MOCK-'));
        Map<String, Object> d = data();
        Assert.areEqual('AADHAAR', d.get('document_type'), 'AADHAAR is the default');
        Assert.areEqual(0.97, (Decimal) d.get('confidence'));
        Map<String, Object> fields = (Map<String, Object>) d.get('fields');
        Assert.areEqual('PRIYA SHARMA', fields.get('name'));
        Assert.areEqual('1992-05-14', fields.get('dob'));
        Assert.areEqual('XXXX XXXX 4321', fields.get('document_number'));
        Assert.areEqual('M', fields.get('gender'));
        Map<String, Object> address = (Map<String, Object>) fields.get('address');
        Assert.areEqual('560011', address.get('pincode'));
        Assert.areEqual('application/json', RestContext.response.headers.get('Content-Type'));
    }

    @IsTest
    static void ocrPanSuccessWithUrl() {
        prepare(new Map<String, Object>{ 'document_type' => 'pan', 'document_url' => 'https://example.com/pan.jpg' });
        MockTruIdOcrApi.readDocument();
        Assert.areEqual(200, RestContext.response.statusCode);
        Map<String, Object> fields = (Map<String, Object>) data().get('fields');
        Assert.areEqual('PAN', data().get('document_type'));
        Assert.areEqual('XXXXXX234K', fields.get('document_number'));
        Assert.areEqual('TEST APPLICANT', fields.get('name'), 'default name when none is sent');
        Assert.isNotNull(fields.get('father_name'));
        Assert.isNull(fields.get('address'), 'PAN has no address');
    }

    @IsTest
    static void applicantNumberIsEchoedMasked() {
        prepare(new Map<String, Object>{ 'document_type' => 'PAN', 'document_image' => 'aGVsbG8=', 'applicant_document_number' => 'abcpt1234a' });
        MockTruIdOcrApi.readDocument();
        Assert.areEqual('XXXXXX234A', ((Map<String, Object>) data().get('fields')).get('document_number'));

        prepare(new Map<String, Object>{ 'document_image' => 'aGVsbG8=', 'applicant_document_number' => '9012' });
        MockTruIdOcrApi.readDocument();
        Assert.areEqual('XXXX XXXX 9012', ((Map<String, Object>) data().get('fields')).get('document_number'));

        prepare(new Map<String, Object>{ 'digilocker_token' => 'T', 'applicant_document_number' => '9012' });
        MockTruIdDigiLockerApi.fetchAadhaar();
        Assert.areEqual('XXXX XXXX 9012', data().get('aadhaar_masked'));
    }

    @IsTest
    static void ocrMismatchReturnsOtherPerson() {
        prepare(new Map<String, Object>{
            'document_image' => 'aGVsbG8=', 'applicant_name' => 'Priya Sharma', 'mock_scenario' => 'mismatch'
        });
        MockTruIdOcrApi.readDocument();
        Assert.areEqual(200, RestContext.response.statusCode);
        Map<String, Object> fields = (Map<String, Object>) data().get('fields');
        Assert.areEqual('RAHUL VERMA', fields.get('name'));
        Assert.areEqual('1988-01-01', fields.get('dob'));
        Assert.areEqual(0.93, (Decimal) data().get('confidence'));
    }

    @IsTest
    static void ocrErrorStatuses() {
        prepare(new Map<String, Object>{ 'document_type' => 'AADHAAR' });
        MockTruIdOcrApi.readDocument();
        Assert.areEqual(400, RestContext.response.statusCode);
        Assert.areEqual('missing_document', errorCode());

        prepare(new Map<String, Object>{ 'document_type' => 'PASSPORT', 'document_image' => 'aGVsbG8=' });
        MockTruIdOcrApi.readDocument();
        Assert.areEqual(400, RestContext.response.statusCode);
        Assert.areEqual('unsupported_document_type', errorCode());

        prepare(new Map<String, Object>{ 'document_image' => 'aGVsbG8=', 'mock_scenario' => 'unreadable' });
        MockTruIdOcrApi.readDocument();
        Assert.areEqual(422, RestContext.response.statusCode);
        Assert.areEqual('document_unreadable', errorCode());

        prepare(new Map<String, Object>{ 'document_image' => 'aGVsbG8=', 'mock_scenario' => 'error' });
        MockTruIdOcrApi.readDocument();
        Assert.areEqual(500, RestContext.response.statusCode);
        Assert.areEqual('provider_error', errorCode());
    }

    @IsTest
    static void invalidJsonGivesInternalErrorOnEveryEndpoint() {
        List<String> endpoints = new List<String>{ 'ocr', 'digilocker', 'generate', 'result' };
        for (String endpoint : endpoints) {
            RestRequest request = new RestRequest();
            request.requestBody = Blob.valueOf('{not json');
            request.headers.put('Authorization', goodAuth());
            RestContext.request = request;
            RestContext.response = new RestResponse();
            if (endpoint == 'ocr') { MockTruIdOcrApi.readDocument(); }
            if (endpoint == 'digilocker') { MockTruIdDigiLockerApi.fetchAadhaar(); }
            if (endpoint == 'generate') { MockTruIdOkycGenerateOtpApi.generateOtp(); }
            if (endpoint == 'result') { MockTruIdOkycGetResultApi.getResult(); }
            Assert.areEqual(500, RestContext.response.statusCode, endpoint);
            Assert.areEqual('internal_error', errorCode(), endpoint);
        }
    }

    // ------------------------------------------------------------------ DigiLocker Aadhaar

    @IsTest
    static void digiLockerSuccess() {
        prepare(new Map<String, Object>{
            'digilocker_token' => 'TOKEN-1', 'applicant_name' => 'Priya Sharma', 'applicant_dob' => '1992-05-14'
        });
        MockTruIdDigiLockerApi.fetchAadhaar();
        Assert.areEqual(200, RestContext.response.statusCode);
        Map<String, Object> d = data();
        Assert.areEqual('DigiLocker', d.get('source'));
        Assert.areEqual('XXXX XXXX 4321', d.get('aadhaar_masked'));
        Assert.areEqual('PRIYA SHARMA', d.get('name'));
        Assert.areEqual('1992-05-14', d.get('dob'));
        Assert.isNotNull(d.get('address'));
    }

    @IsTest
    static void digiLockerErrorStatuses() {
        prepare(new Map<String, Object>{ 'applicant_name' => 'Priya Sharma' });
        MockTruIdDigiLockerApi.fetchAadhaar();
        Assert.areEqual(400, RestContext.response.statusCode);
        Assert.areEqual('missing_token', errorCode());

        prepare(new Map<String, Object>{ 'digilocker_token' => 'T', 'mock_scenario' => 'not_authorized' });
        MockTruIdDigiLockerApi.fetchAadhaar();
        Assert.areEqual(403, RestContext.response.statusCode);
        Assert.areEqual('consent_not_found', errorCode());

        prepare(new Map<String, Object>{ 'digilocker_token' => 'T', 'mock_scenario' => 'not_found' });
        MockTruIdDigiLockerApi.fetchAadhaar();
        Assert.areEqual(404, RestContext.response.statusCode);
        Assert.areEqual('aadhaar_not_found', errorCode());

        prepare(new Map<String, Object>{ 'digilocker_token' => 'T', 'mock_scenario' => 'error' });
        MockTruIdDigiLockerApi.fetchAadhaar();
        Assert.areEqual(502, RestContext.response.statusCode);
        Assert.areEqual('digilocker_unavailable', errorCode());
    }

    // ------------------------------------------------------------------ OKYC

    @IsTest
    static void okycFullFlowGenerateThenGetResult() {
        // Step 1: spaces in the number are accepted
        prepare(new Map<String, Object>{ 'aadhaar_number' => '9999 8888 1234' });
        MockTruIdOkycGenerateOtpApi.generateOtp();
        Assert.areEqual(200, RestContext.response.statusCode);
        String sessionId = (String) data().get('session_id');
        Assert.isTrue(sessionId.startsWith('MOCKSESS-1234-'), sessionId);
        Assert.areEqual('XXXX XXXX 1234', data().get('aadhaar_masked'));
        Assert.isTrue(((String) data().get('message')).contains('123456'));
        Assert.isFalse(RestContext.response.responseBody.toString().contains('999988881234'), 'full number never returned');

        // Step 2: session + OTP → e-KYC
        prepare(new Map<String, Object>{
            'session_id' => sessionId, 'otp' => '123456', 'applicant_name' => 'Priya Sharma', 'applicant_dob' => '1992-05-14'
        });
        MockTruIdOkycGetResultApi.getResult();
        Assert.areEqual(200, RestContext.response.statusCode);
        Map<String, Object> d = data();
        Assert.areEqual('XXXX XXXX 1234', d.get('aadhaar_masked'));
        Assert.areEqual('PRIYA SHARMA', d.get('name'));
        Assert.areEqual('1992-05-14', d.get('dob'));
        Assert.areEqual(true, d.get('signature_valid'));
        Assert.isNotNull(d.get('address'));
    }

    @IsTest
    static void okycGenerateErrors() {
        prepare(new Map<String, Object>{ 'aadhaar_number' => '1234 5678' });
        MockTruIdOkycGenerateOtpApi.generateOtp();
        Assert.areEqual(400, RestContext.response.statusCode);
        Assert.areEqual('invalid_aadhaar', errorCode());

        prepare(new Map<String, Object>());
        MockTruIdOkycGenerateOtpApi.generateOtp();
        Assert.areEqual(400, RestContext.response.statusCode, 'missing number');

        prepare(new Map<String, Object>{ 'aadhaar_number' => '1234-5678-0000' });
        MockTruIdOkycGenerateOtpApi.generateOtp();
        Assert.areEqual(422, RestContext.response.statusCode);
        Assert.areEqual('mobile_not_linked', errorCode());
    }

    @IsTest
    static void okycGetResultErrors() {
        // bad session format
        prepare(new Map<String, Object>{ 'session_id' => 'SOMETHING-ELSE', 'otp' => '123456' });
        MockTruIdOkycGetResultApi.getResult();
        Assert.areEqual(400, RestContext.response.statusCode);
        Assert.areEqual('invalid_session', errorCode());

        // older than 10 minutes
        Long elevenMinutesAgo = Datetime.now().getTime() - (11 * 60 * 1000);
        prepare(new Map<String, Object>{ 'session_id' => 'MOCKSESS-1234-' + elevenMinutesAgo, 'otp' => '123456' });
        MockTruIdOkycGetResultApi.getResult();
        Assert.areEqual(410, RestContext.response.statusCode);
        Assert.areEqual('session_expired', errorCode());

        // wrong OTP
        prepare(new Map<String, Object>{ 'session_id' => 'MOCKSESS-1234-' + Datetime.now().getTime(), 'otp' => '000000' });
        MockTruIdOkycGetResultApi.getResult();
        Assert.areEqual(400, RestContext.response.statusCode);
        Assert.areEqual('invalid_otp', errorCode());
    }

    // ------------------------------------------------------------------ support helpers

    @IsTest
    static void supportHelpers() {
        Assert.areEqual('fallback', MockTruIdSupport.str(null, 'x', 'fallback'));
        Assert.areEqual('fallback', MockTruIdSupport.str(new Map<String, Object>{ 'x' => '  ' }, 'x', 'fallback'));
        Assert.areEqual('7', MockTruIdSupport.str(new Map<String, Object>{ 'x' => 7 }, 'x', null));
        Assert.isNull(MockTruIdSupport.header(null, 'Authorization'));
        Assert.isTrue(MockTruIdSupport.parseBody(null).isEmpty());
        Assert.isFalse(MockTruIdSupport.isValidBasic(null));

        // send() works even when no response exists yet
        RestContext.response = null;
        MockTruIdSupport.send(200, MockTruIdSupport.success(new Map<String, Object>()));
        Assert.areEqual(200, RestContext.response.statusCode);
    }
}
