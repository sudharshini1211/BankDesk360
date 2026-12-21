/**
 * TruIdDigiLockerMock
 * Fake TruID DigiLocker API for Apex tests (KYC via DigiLocker). Synthetic data only.
 *
 * Answers are queued per endpoint (initiate / complete / pan / aadhaar) and returned in order;
 * the last one repeats. statusCode -1 = throw a timeout.
 */
@isTest
public class TruIdDigiLockerMock implements HttpCalloutMock {

    private Map<String, List<List<Object>>> answers = new Map<String, List<List<Object>>>();
    public Map<String, Integer> calls = new Map<String, Integer>{ 'initiate' => 0, 'complete' => 0, 'pan' => 0, 'aadhaar' => 0 };
    public Map<String, HttpRequest> lastRequest = new Map<String, HttpRequest>();

    /** Adds the next answer for an endpoint: 'initiate', 'complete', 'pan' or 'aadhaar'. */
    public TruIdDigiLockerMock add(String endpoint, Integer statusCode, String body) {
        if (!answers.containsKey(endpoint)) {
            answers.put(endpoint, new List<List<Object>>());
        }
        answers.get(endpoint).add(new List<Object>{ statusCode, body });
        return this;
    }

    /** Called by Salesforce instead of the real HTTP call. */
    public HttpResponse respond(HttpRequest request) {
        String endpoint = request.getEndpoint().substringAfterLast('/');
        calls.put(endpoint, calls.get(endpoint) + 1);
        lastRequest.put(endpoint, request);
        List<List<Object>> queue = answers.get(endpoint);
        List<Object> answer = queue.size() > 1 ? queue.remove(0) : queue[0];
        if ((Integer) answer[0] == -1) {
            throw new CalloutException('Read timed out');
        }
        HttpResponse response = new HttpResponse();
        response.setStatusCode((Integer) answer[0]);
        response.setHeader('Content-Type', 'application/json');
        response.setBody((String) answer[1]);
        return response;
    }

    // ---------- answers in TruID's documented shapes (synthetic values) ----------

    public static String initiateOk(String state) {
        return ok('DigiLocker session initiated successfully.', new Map<String, Object>{
            'url' => 'https://digilocker.example.com/digilocker?client_id=test&state=' + state,
            'state' => state, 'tranx_id' => 'c6a0794e-test', 'expires_in' => 600 });
    }

    public static String completeOk() {
        return ok('DigiLocker authorization completed successfully.',
            new Map<String, Object>{ 'reference_key' => 'ref_test_123', 'expires_in' => 600 });
    }

    public static String panOk(String name, String panNumber, String dob) {
        return ok('PAN fetched from DigiLocker successfully.', new Map<String, Object>{
            'pan_number' => panNumber, 'name' => name, 'dob' => dob, 'father_name' => 'SYNTHETIC FATHER',
            'document_pdf' => 'JVBERi0xLjQKSYNTHETICPDF' });
    }

    public static String aadhaarOk(String name, String maskedNumber, String dob) {
        return ok('Aadhaar fetched from DigiLocker successfully.', new Map<String, Object>{
            'aadhaar_number' => maskedNumber, 'name' => name, 'dob' => dob, 'gender' => 'F',
            'care_of' => 'D/O: SYNTHETIC', 'address' => new Map<String, Object>{ 'house' => '1', 'pincode' => '600001' },
            'photo' => '/9j/SYNTHETICPHOTO', 'verification_flag' => 'Y' });
    }

    /** TruID error shape: {status:false, code, message, errors:{reason}}. */
    public static String error(Integer code, String reason, String message) {
        return JSON.serialize(new Map<String, Object>{ 'status' => false, 'code' => code, 'message' => message,
            'errors' => new Map<String, Object>{ 'reason' => reason } });
    }

    private static String ok(String message, Map<String, Object> data) {
        return JSON.serialize(new Map<String, Object>{ 'status' => true, 'code' => 200, 'message' => message, 'data' => data });
    }

    /** Test settings (DigiLocker switched on), independent of the Default record in the org. */
    public static TruID_Setting__mdt testSetting() {
        TruID_Setting__mdt setting = TruIdCalloutMock.testSetting();
        setting.Use_DigiLocker__c = true;
        setting.DigiLocker_Initiate_Path__c = '/dl/initiate';
        setting.DigiLocker_Complete_Path__c = '/dl/complete';
        setting.DigiLocker_PAN_Path__c = '/dl/pan';
        setting.DigiLocker_Aadhaar_Path__c = '/dl/aadhaar';
        setting.DigiLocker_Redirect_URL__c = 'https://nexora.example/callback';
        setting.DigiLocker_Consent_Purpose__c = 'Test KYC';
        setting.DigiLocker_Retryable_Status_Codes__c = '429,502,503';
        setting.Credential_User_Parameter__c = 'ApiKey';
        setting.Credential_Password_Parameter__c = 'Password';
        return setting;
    }
}
