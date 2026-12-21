/**
 * MockTruIdBridge
 * Test-only HttpCalloutMock that answers BankDesk360's TruID callouts with the REAL mock TruID REST classes
 * (MockTruIdOcrApi, MockTruIdDigiLockerApi, MockTruIdOkycGenerateOtpApi, MockTruIdOkycGetResultApi).
 * So the tests prove that our clients and the mock API speak the same contract, end to end.
 *
 * What it does for each callout:
 *   1. remembers the request exactly as our client built it (to check headers / body);
 *   2. adds the Basic login header that the Named Credential TruID_Mock would add in the org;
 *   3. runs the matching mock endpoint and turns its RestResponse into an HttpResponse.
 * forceStatus(503) makes the NEXT call fail with that HTTP code first (to test retries).
 */
@isTest
public class MockTruIdBridge implements HttpCalloutMock {

    public List<HttpRequest> requests = new List<HttpRequest>();
    private List<Integer> forcedStatuses = new List<Integer>();

    /** The next call answers with this HTTP code (temporary failure) before the mock is used again. */
    public MockTruIdBridge forceStatus(Integer statusCode) {
        forcedStatuses.add(statusCode);
        return this;
    }

    /** The body of the last request as a map. */
    public Map<String, Object> lastBody() {
        return (Map<String, Object>) JSON.deserializeUntyped(requests[requests.size() - 1].getBody());
    }

    public HttpResponse respond(HttpRequest request) {
        requests.add(request);
        HttpResponse answer = new HttpResponse();
        answer.setHeader('Content-Type', 'application/json');
        if (!forcedStatuses.isEmpty()) {
            Integer statusCode = forcedStatuses.remove(0);
            answer.setStatusCode(statusCode);
            answer.setBody(JSON.serialize(MockTruIdSupport.failure('temporarily_unavailable', 'Forced by the test.')));
            return answer;
        }

        // What the Named Credential would send: Basic base64(username:password) of the mock setting
        Mock_TruID_Setting__mdt setting = Mock_TruID_Setting__mdt.getInstance('Default');
        RestRequest restRequest = new RestRequest();
        restRequest.httpMethod = 'POST';
        restRequest.requestBody = Blob.valueOf(request.getBody());
        restRequest.headers.put('Authorization',
            'Basic ' + EncodingUtil.base64Encode(Blob.valueOf(setting.Username__c + ':' + setting.Password__c)));
        RestContext.request = restRequest;
        RestContext.response = new RestResponse();

        String endpoint = request.getEndpoint();
        if (endpoint.endsWith('/services/kyc/document-ocr')) {
            MockTruIdOcrApi.readDocument();
        } else if (endpoint.endsWith('/services/digilocker/aadhaar')) {
            MockTruIdDigiLockerApi.fetchAadhaar();
        } else if (endpoint.endsWith('/okyc/generate-otp')) {
            MockTruIdOkycGenerateOtpApi.generateOtp();
        } else if (endpoint.endsWith('/okyc/get-result')) {
            MockTruIdOkycGetResultApi.getResult();
        } else {
            MockTruIdSupport.send(404, MockTruIdSupport.failure('not_found', 'No mock endpoint for ' + endpoint));
        }
        answer.setStatusCode(RestContext.response.statusCode);
        answer.setBody(RestContext.response.responseBody.toString());
        return answer;
    }

    /** Test settings: the deployed Mock profile, with every switch on (as if Default had them on). */
    public static TruID_Setting__mdt mockProfileSetting() {
        TruID_Setting__mdt switches = new TruID_Setting__mdt(Use_TruID__c = true, Use_DigiLocker__c = true, Use_OKYC__c = true);
        return TruIdKycService.applyProfile(switches, TruID_Setting__mdt.getInstance('Mock'));
    }
}
