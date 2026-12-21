/**
 * MockTruIdOcrApi
 * Mock of TruID "KYC Document OCR".
 * URL: POST <site>/services/apexrest/api/v1/services/kyc/document-ocr
 *
 * Request (JSON):
 *   document_type   AADHAAR | PAN (default AADHAAR)
 *   document_image  base64 file   } one of the two is required
 *   document_url    link to file  }
 *   applicant_name, applicant_dob  echoed back in the success scenario
 *   applicant_document_number      optional: its last 4 are echoed in the masked number (success scenario)
 *   mock_scenario   success (default) | mismatch | unreadable | error
 *
 * Responses: 200 success, 400 missing_document / unsupported_document_type,
 *            422 document_unreadable, 500 provider_error / internal_error, 401 bad credentials.
 * Document numbers are always masked: PAN XXXXXX234K, Aadhaar XXXX XXXX 4321. Synthetic data only.
 */
@RestResource(urlMapping='/api/v1/services/kyc/document-ocr')
global without sharing class MockTruIdOcrApi {

    @HttpPost
    global static void readDocument() {
        try {
            if (!MockTruIdSupport.guard(RestContext.request)) {
                return; // 401 already sent
            }
            Map<String, Object> body = MockTruIdSupport.parseBody(RestContext.request);

            String documentType = MockTruIdSupport.str(body, 'document_type', 'AADHAAR').toUpperCase();
            if (documentType != 'AADHAAR' && documentType != 'PAN') {
                MockTruIdSupport.send(400, MockTruIdSupport.failure('unsupported_document_type',
                    'document_type must be AADHAAR or PAN.'));
                return;
            }
            String image = MockTruIdSupport.str(body, 'document_image', null);
            String url = MockTruIdSupport.str(body, 'document_url', null);
            if (image == null && url == null) {
                MockTruIdSupport.send(400, MockTruIdSupport.failure('missing_document',
                    'Send document_image (base64) or document_url.'));
                return;
            }

            String scenario = MockTruIdSupport.str(body, 'mock_scenario', 'success').toLowerCase();
            if (scenario == 'unreadable') {
                MockTruIdSupport.send(422, MockTruIdSupport.failure('document_unreadable',
                    'The document image could not be read. Upload a clearer copy.'));
                return;
            }
            if (scenario == 'error') {
                MockTruIdSupport.send(500, MockTruIdSupport.failure('provider_error',
                    'The OCR provider failed. Try again later.'));
                return;
            }

            // success: echo the applicant; mismatch: a different person
            Boolean mismatch = scenario == 'mismatch';
            String name = mismatch ? 'RAHUL VERMA'
                : MockTruIdSupport.str(body, 'applicant_name', 'TEST APPLICANT').toUpperCase();
            String dob = mismatch ? '1988-01-01' : MockTruIdSupport.str(body, 'applicant_dob', '1990-01-01');

            Map<String, Object> fields = new Map<String, Object>{ 'name' => name, 'dob' => dob };
            if (documentType == 'PAN') {
                fields.put('document_number', 'XXXXXX' + (mismatch ? '234K' : MockTruIdSupport.echoLast4(body, '234K')));
                fields.put('father_name', 'SURESH KUMAR');
            } else {
                fields.put('document_number', MockTruIdSupport.maskAadhaar(mismatch ? '4321' : MockTruIdSupport.echoLast4(body, '4321')));
                fields.put('gender', 'M');
                fields.put('address', MockTruIdSupport.sampleAddress());
            }

            MockTruIdSupport.send(200, MockTruIdSupport.success(new Map<String, Object>{
                'document_type' => documentType,
                'fields' => fields,
                'confidence' => mismatch ? 0.93 : 0.97
            }));
        } catch (Exception unexpected) {
            MockTruIdSupport.sendInternalError();
        }
    }
}
