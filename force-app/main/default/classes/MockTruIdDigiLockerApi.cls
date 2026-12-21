/**
 * MockTruIdDigiLockerApi
 * Mock of TruID "DigiLocker Fetch Aadhaar".
 * URL: POST <site>/services/apexrest/api/v1/services/digilocker/aadhaar
 *
 * Request (JSON):
 *   digilocker_token  required (any non-blank value is accepted by the mock)
 *   applicant_name, applicant_dob  echoed back on success
 *   applicant_document_number      optional Aadhaar last 4, echoed in aadhaar_masked
 *   mock_scenario     success (default) | not_authorized | not_found | error
 *
 * Responses: 200 success, 400 missing_token, 403 consent_not_found, 404 aadhaar_not_found,
 *            502 digilocker_unavailable, 500 internal_error, 401 bad credentials.
 * The Aadhaar number is always masked (XXXX XXXX 4321). Synthetic data only.
 */
@RestResource(urlMapping='/api/v1/services/digilocker/aadhaar')
global without sharing class MockTruIdDigiLockerApi {

    @HttpPost
    global static void fetchAadhaar() {
        try {
            if (!MockTruIdSupport.guard(RestContext.request)) {
                return; // 401 already sent
            }
            Map<String, Object> body = MockTruIdSupport.parseBody(RestContext.request);

            if (MockTruIdSupport.str(body, 'digilocker_token', null) == null) {
                MockTruIdSupport.send(400, MockTruIdSupport.failure('missing_token', 'digilocker_token is required.'));
                return;
            }

            String scenario = MockTruIdSupport.str(body, 'mock_scenario', 'success').toLowerCase();
            if (scenario == 'not_authorized') {
                MockTruIdSupport.send(403, MockTruIdSupport.failure('consent_not_found',
                    'The customer has not given DigiLocker consent for this request.'));
                return;
            }
            if (scenario == 'not_found') {
                MockTruIdSupport.send(404, MockTruIdSupport.failure('aadhaar_not_found',
                    'No Aadhaar document in the customer\'s DigiLocker.'));
                return;
            }
            if (scenario == 'error') {
                MockTruIdSupport.send(502, MockTruIdSupport.failure('digilocker_unavailable',
                    'DigiLocker is not responding. Try again later.'));
                return;
            }

            MockTruIdSupport.send(200, MockTruIdSupport.success(new Map<String, Object>{
                'source' => 'DigiLocker',
                'aadhaar_masked' => MockTruIdSupport.maskAadhaar(MockTruIdSupport.echoLast4(body, '4321')),
                'name' => MockTruIdSupport.str(body, 'applicant_name', 'TEST APPLICANT').toUpperCase(),
                'dob' => MockTruIdSupport.str(body, 'applicant_dob', '1990-01-01'),
                'gender' => 'M',
                'address' => MockTruIdSupport.sampleAddress()
            }));
        } catch (Exception unexpected) {
            MockTruIdSupport.sendInternalError();
        }
    }
}
