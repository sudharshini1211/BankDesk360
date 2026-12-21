/**
 * MockTruIdOkycGenerateOtpApi
 * Mock of TruID "Aadhaar OKYC – step 1: generate OTP".
 * URL: POST <site>/services/apexrest/api/v1/okyc/generate-otp
 *
 * Request (JSON): aadhaar_number (spaces/dashes allowed; must be 12 digits after cleaning)
 *
 * Responses: 200 success with session_id, 400 invalid_aadhaar, 422 mobile_not_linked
 *            (numbers ending in 0000), 500 internal_error, 401 bad credentials.
 *
 * Stateless: nothing is saved. The session id carries what step 2 needs:
 *   MOCKSESS-<last 4 digits>-<epoch milliseconds>
 * The full Aadhaar number is never returned or stored. The mock OTP is always 123456.
 */
@RestResource(urlMapping='/api/v1/okyc/generate-otp')
global without sharing class MockTruIdOkycGenerateOtpApi {

    @HttpPost
    global static void generateOtp() {
        try {
            if (!MockTruIdSupport.guard(RestContext.request)) {
                return; // 401 already sent
            }
            Map<String, Object> body = MockTruIdSupport.parseBody(RestContext.request);

            // Postel's law: accept "1234 5678 9012" or "1234-5678-9012", keep digits only
            String digits = MockTruIdSupport.str(body, 'aadhaar_number', '').replaceAll('[^0-9]', '');
            if (digits.length() != 12) {
                MockTruIdSupport.send(400, MockTruIdSupport.failure('invalid_aadhaar',
                    'aadhaar_number must have 12 digits.'));
                return;
            }
            String last4 = digits.right(4);
            if (last4 == '0000') {
                MockTruIdSupport.send(422, MockTruIdSupport.failure('mobile_not_linked',
                    'No mobile number is linked to this Aadhaar, so an OTP cannot be sent.'));
                return;
            }

            String sessionId = 'MOCKSESS-' + last4 + '-' + Datetime.now().getTime();
            MockTruIdSupport.send(200, MockTruIdSupport.success(new Map<String, Object>{
                'session_id' => sessionId,
                'aadhaar_masked' => MockTruIdSupport.maskAadhaar(last4),
                'expires_in_seconds' => 600,
                'message' => 'OTP sent to the linked mobile (mock: the OTP is ' + MockTruIdSupport.MOCK_OTP + ').'
            }));
        } catch (Exception unexpected) {
            MockTruIdSupport.sendInternalError();
        }
    }
}
