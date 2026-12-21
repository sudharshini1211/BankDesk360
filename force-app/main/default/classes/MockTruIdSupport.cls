/**
 * MockTruIdSupport
 * Shared helper for the mock TruID KYC API (plan story "KYC via TruID", mock provider).
 *
 * The four mock endpoints (MockTruIdOcrApi, MockTruIdDigiLockerApi, MockTruIdOkycGenerateOtpApi,
 * MockTruIdOkycGetResultApi) pretend to be TruID so BankDesk360 can be tested end to end without
 * calling the real service. This class holds what they all need:
 *   - guard():  checks the HTTP Basic credentials against Mock_TruID_Setting__mdt.Default
 *   - parseBody(), str(): read the JSON request
 *   - success(), failure(), send(): write the JSON response in one envelope format
 *   - sampleAddress(), maskAadhaar(): fixed synthetic data (never a full Aadhaar number)
 *
 * Runs "without sharing" because the endpoints are called by a Site guest user; it never reads or
 * writes any records, only the custom metadata setting.
 * All data is synthetic. The mock OTP is fixed (123456) and is not a secret.
 */
public without sharing class MockTruIdSupport {

    /** The only OTP the mock accepts in /okyc/get-result. */
    public static final String MOCK_OTP = '123456';

    /** Name of the custom metadata record that holds the mock username and password. */
    public static final String SETTING_RECORD = 'Default';

    /** Fallback header, used when a Site removes or rejects the standard Authorization header. */
    public static final String FALLBACK_AUTH_HEADER = 'X-TruID-Auth';

    /**
     * Checks the caller's Basic credentials.
     * Reads "Authorization" (any letter case); if missing, reads "X-TruID-Auth".
     * The value must be "Basic " + base64(username:password) matching the Default setting record.
     * On failure it writes a 401 response and returns false, so the endpoint just stops.
     */
    public static Boolean guard(RestRequest request) {
        String headerValue = header(request, 'Authorization');
        if (String.isBlank(headerValue)) {
            headerValue = header(request, FALLBACK_AUTH_HEADER);
        }
        if (isValidBasic(headerValue)) {
            return true;
        }
        send(401, failure('unauthorized', describeAuthProblem(headerValue)));
        return false;
    }

    /**
     * Says WHICH login problem it is, without revealing any expected value - helps the admin fix the
     * Named Credential: no header at all / an empty username or password / values that do not match.
     */
    @TestVisible
    private static String describeAuthProblem(String headerValue) {
        if (String.isBlank(headerValue)) {
            return 'Missing credentials: send Authorization or X-TruID-Auth with "Basic <base64(username:password)>".';
        }
        String decoded = '';
        try {
            decoded = EncodingUtil.base64Decode(headerValue.trim().substringAfter(' ').trim()).toString();
        } catch (Exception badBase64) {
            return 'Invalid credentials: the header is not "Basic <base64(username:password)>".';
        }
        if (String.isBlank(decoded.substringBefore(':')) || String.isBlank(decoded.substringAfter(':'))) {
            return 'Invalid credentials: the username or password sent is empty.';
        }
        return 'Invalid credentials: the username or password does not match.';
    }

    /** True when the header value is "Basic <base64(username:password)>" for the Default setting. */
    @TestVisible
    private static Boolean isValidBasic(String headerValue) {
        if (String.isBlank(headerValue) || !headerValue.trim().toLowerCase().startsWith('basic ')) {
            return false;
        }
        Mock_TruID_Setting__mdt setting = Mock_TruID_Setting__mdt.getInstance(SETTING_RECORD);
        if (setting == null || String.isBlank(setting.Username__c) || String.isBlank(setting.Password__c)) {
            return false; // no credentials configured: refuse everyone
        }
        try {
            String encoded = headerValue.trim().substring(6).trim();
            String decoded = EncodingUtil.base64Decode(encoded).toString();
            return decoded == setting.Username__c + ':' + setting.Password__c;
        } catch (Exception badBase64) {
            return false;
        }
    }

    /** Header lookup that ignores letter case ("authorization" = "Authorization"). */
    @TestVisible
    private static String header(RestRequest request, String name) {
        if (request == null || request.headers == null) {
            return null;
        }
        for (String key : request.headers.keySet()) {
            if (key != null && key.equalsIgnoreCase(name)) {
                return request.headers.get(key);
            }
        }
        return null;
    }

    /** The JSON request body as a map. An empty body gives an empty map; invalid JSON throws (→ 500). */
    public static Map<String, Object> parseBody(RestRequest request) {
        if (request == null || request.requestBody == null || String.isBlank(request.requestBody.toString())) {
            return new Map<String, Object>();
        }
        return (Map<String, Object>) JSON.deserializeUntyped(request.requestBody.toString());
    }

    /** A trimmed text value from the request, or the fallback when it is missing or blank. */
    public static String str(Map<String, Object> body, String key, String fallback) {
        Object value = body == null ? null : body.get(key);
        if (value == null || String.isBlank(String.valueOf(value))) {
            return fallback;
        }
        return String.valueOf(value).trim();
    }

    /** Success envelope: { status: success, request_id, data }. */
    public static Map<String, Object> success(Map<String, Object> data) {
        return new Map<String, Object>{
            'status' => 'success',
            'request_id' => requestId(),
            'data' => data
        };
    }

    /** Failure envelope: { status: failure, request_id, error: { code, message } }. */
    public static Map<String, Object> failure(String code, String message) {
        return new Map<String, Object>{
            'status' => 'failure',
            'request_id' => requestId(),
            'error' => new Map<String, Object>{ 'code' => code, 'message' => message }
        };
    }

    /** Writes the status code and JSON body to the current REST response. */
    public static void send(Integer statusCode, Map<String, Object> payload) {
        RestResponse response = RestContext.response;
        if (response == null) {
            response = new RestResponse();
            RestContext.response = response;
        }
        response.statusCode = statusCode;
        response.addHeader('Content-Type', 'application/json');
        response.responseBody = Blob.valueOf(JSON.serialize(payload));
    }

    /** Writes the standard 500 response used by every endpoint's catch block. */
    public static void sendInternalError() {
        send(500, failure('internal_error', 'Unexpected error in the mock TruID service.'));
    }

    /** A random request id such as MOCK-3f9a0c12b4e6d871. */
    public static String requestId() {
        return 'MOCK-' + EncodingUtil.convertToHex(Crypto.generateAesKey(128)).substring(0, 16);
    }

    /** Fixed synthetic address returned by the Aadhaar responses. */
    public static Map<String, Object> sampleAddress() {
        return new Map<String, Object>{
            'house' => '12',
            'street' => '4th Cross Road',
            'locality' => 'Jayanagar',
            'district' => 'Bengaluru Urban',
            'state' => 'Karnataka',
            'pincode' => '560011',
            'country' => 'India'
        };
    }

    /**
     * Last 4 characters of the optional "applicant_document_number" (PAN, or Aadhaar last 4), so a correct
     * application gets a matching masked number back; the fixed fallback otherwise. Letters/digits only.
     */
    public static String echoLast4(Map<String, Object> body, String fallback) {
        String value = str(body, 'applicant_document_number', '').replaceAll('[^A-Za-z0-9]', '').toUpperCase();
        return value.length() >= 4 ? value.right(4) : fallback;
    }

    /** "XXXX XXXX 1234": the only Aadhaar format the mock ever returns. */
    public static String maskAadhaar(String last4) {
        return 'XXXX XXXX ' + last4;
    }
}
