/**
 * MockTruIdOkycGetResultApi
 * Mock of TruID "Aadhaar OKYC – step 2: get result" (session id + OTP → e-KYC data).
 * URL: POST <site>/services/apexrest/api/v1/okyc/get-result
 *
 * Request (JSON): session_id (from generate-otp), otp, applicant_name, applicant_dob
 *
 * Checks, in this order:
 *   1. session_id format MOCKSESS-<4 digits>-<epoch ms>  → else 400 invalid_session
 *   2. session younger than 10 minutes                   → else 410 session_expired
 *   3. otp = 123456                                      → else 400 invalid_otp
 * Then 200 with the masked Aadhaar (last 4 from the session), name, dob, gender, address.
 * 500 internal_error on anything unexpected, 401 on bad credentials. Synthetic data only.
 */
@RestResource(urlMapping='/api/v1/okyc/get-result')
global without sharing class MockTruIdOkycGetResultApi {

    /** A session is valid for 10 minutes (in milliseconds). */
    @TestVisible
    private static final Long SESSION_LIFETIME_MS = 10 * 60 * 1000;

    /** MOCKSESS-1234-1764720000000 → group 1 = last 4 digits, group 2 = creation time. */
    private static final Pattern SESSION_PATTERN = Pattern.compile('^MOCKSESS-(\\d{4})-(\\d{10,15})$');

    @HttpPost
    global static void getResult() {
        try {
            if (!MockTruIdSupport.guard(RestContext.request)) {
                return; // 401 already sent
            }
            Map<String, Object> body = MockTruIdSupport.parseBody(RestContext.request);

            // 1. session format
            Matcher session = SESSION_PATTERN.matcher(MockTruIdSupport.str(body, 'session_id', ''));
            if (!session.matches()) {
                MockTruIdSupport.send(400, MockTruIdSupport.failure('invalid_session',
                    'session_id is missing or not valid. Generate a new OTP.'));
                return;
            }
            String last4 = session.group(1);
            Long createdAt = Long.valueOf(session.group(2));

            // 2. session age
            if (Datetime.now().getTime() - createdAt > SESSION_LIFETIME_MS) {
                MockTruIdSupport.send(410, MockTruIdSupport.failure('session_expired',
                    'The OTP session has expired (10 minutes). Generate a new OTP.'));
                return;
            }

            // 3. OTP
            if (MockTruIdSupport.str(body, 'otp', '') != MockTruIdSupport.MOCK_OTP) {
                MockTruIdSupport.send(400, MockTruIdSupport.failure('invalid_otp', 'The OTP is not correct.'));
                return;
            }

            MockTruIdSupport.send(200, MockTruIdSupport.success(new Map<String, Object>{
                'aadhaar_masked' => MockTruIdSupport.maskAadhaar(last4),
                'name' => MockTruIdSupport.str(body, 'applicant_name', 'TEST APPLICANT').toUpperCase(),
                'dob' => MockTruIdSupport.str(body, 'applicant_dob', '1990-01-01'),
                'gender' => 'M',
                'address' => MockTruIdSupport.sampleAddress(),
                'signature_valid' => true
            }));
        } catch (Exception unexpected) {
            MockTruIdSupport.sendInternalError();
        }
    }
}
