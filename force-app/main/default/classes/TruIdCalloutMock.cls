/**
 * TruIdCalloutMock
 * Fake TruID OCR service for Apex tests (tests are not allowed to make real callouts).
 *
 * How to use:
 *   TruIdCalloutMock mock = new TruIdCalloutMock()
 *       .addPan(200, TruIdCalloutMock.okBody('Priya Sharma', 'ABCPT1234A', 'MATCH'))
 *       .addAadhaar(503, '{"error":"busy"}')
 *       .addAadhaar(200, TruIdCalloutMock.okBody('Priya Sharma', '1234 5678 9012', 'MATCH'));
 *   Test.setMock(HttpCalloutMock.class, mock);
 *
 * Answers are given in the order they were added, per document. The last answer is
 * repeated when there are more calls than answers. statusCode -1 = throw a timeout.
 */
@isTest
public class TruIdCalloutMock implements HttpCalloutMock {

    public static final String PAN_PATH = '/test/pan';
    public static final String AADHAAR_PATH = '/test/aadhaar';

    private List<List<Object>> panAnswers = new List<List<Object>>();
    private List<List<Object>> aadhaarAnswers = new List<List<Object>>();

    public Integer panCalls = 0;
    public Integer aadhaarCalls = 0;
    public HttpRequest lastRequest;

    /** Adds the next answer for a PAN call. */
    public TruIdCalloutMock addPan(Integer statusCode, String body) {
        panAnswers.add(new List<Object>{ statusCode, body });
        return this;
    }

    /** Adds the next answer for an Aadhaar call. */
    public TruIdCalloutMock addAadhaar(Integer statusCode, String body) {
        aadhaarAnswers.add(new List<Object>{ statusCode, body });
        return this;
    }

    /** Called by Salesforce instead of the real HTTP call. */
    public HttpResponse respond(HttpRequest request) {
        lastRequest = request;
        List<Object> answer;
        if (request.getEndpoint().endsWith(PAN_PATH)) {
            answer = panAnswers.size() > 1 ? panAnswers.remove(0) : panAnswers[0];
            panCalls++;
        } else {
            answer = aadhaarAnswers.size() > 1 ? aadhaarAnswers.remove(0) : aadhaarAnswers[0];
            aadhaarCalls++;
        }
        Integer statusCode = (Integer) answer[0];
        if (statusCode == -1) {
            throw new CalloutException('Read timed out');
        }
        if (statusCode == -2) {
            throw new CalloutException('We couldn\'t access the credential(s).');
        }
        HttpResponse response = new HttpResponse();
        response.setStatusCode(statusCode);
        response.setHeader('Content-Type', 'application/json');
        response.setBody((String) answer[1]);
        return response;
    }

    /**
     * An OCR answer in the shape of the placeholder contract (docs/truid-ocr-api.md section 2):
     * top-level matchStatus, details under data (name, documentNumber).
     */
    public static String okBody(String name, String documentNumber, String matchStatus) {
        return JSON.serialize(new Map<String, Object>{
            'status' => 'SUCCESS',
            'statusCode' => 200,
            'matchStatus' => matchStatus,
            'requestId' => 'TI-OCR-TXN-TEST',
            'data' => new Map<String, Object>{ 'name' => name, 'documentNumber' => documentNumber, 'confidence' => 0.97 }
        });
    }

    /** A failure answer in the contract shape, e.g. failBody(422, 'UNABLE_TO_READ', 'Image is blurred'). */
    public static String failBody(Integer statusCode, String matchStatus, String message) {
        return JSON.serialize(new Map<String, Object>{
            'status' => 'FAILED', 'statusCode' => statusCode, 'matchStatus' => matchStatus, 'message' => message
        });
    }

    /** Settings used by all TruID tests, independent of the Default record in the org. */
    public static TruID_Setting__mdt testSetting() {
        return new TruID_Setting__mdt(
            Named_Credential__c = 'BD360_TruID',
            PAN_OCR_Path__c = PAN_PATH,
            Aadhaar_OCR_Path__c = AADHAAR_PATH,
            Api_Key_Header__c = 'x-test-key',
            Password_Header__c = 'x-test-secret',
            HTTP_Method__c = 'POST',
            File_Field_Name__c = 'document',
            File_Name_Field_Name__c = 'fileName',
            Reference_Field_Name__c = 'referenceId',
            Document_Type_Field_Name__c = 'documentType',
            Response_Name_Key__c = 'data.name',
            Response_Number_Key__c = 'data.documentNumber',
            Response_Status_Key__c = 'matchStatus',
            Match_Statuses__c = 'MATCH',
            Mismatch_Statuses__c = 'NO_MATCH,MISMATCH',
            Retryable_Match_Statuses__c = 'PENDING,IN_PROGRESS,UNABLE_TO_READ',
            Retryable_Status_Codes__c = '408,429,500,502,503,504',
            Max_Retries__c = 3
        );
    }

    /** Attaches a fake document file to an application (title decides PAN / Aadhaar). */
    public static void attachFile(Id applicationId, String title) {
        insert new ContentVersion(Title = title, PathOnClient = title + '.jpg',
            VersionData = Blob.valueOf('synthetic test image'), FirstPublishLocationId = applicationId);
    }
}
