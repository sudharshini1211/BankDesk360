/**
 * TruIdOcrClient
 * Story: KYC via TruID OCR (plan story, not in Jira)
 *
 * What it does:
 *   Sends ONE identity document (PAN or Aadhaar image/PDF) to the TruID KYC OCR API and
 *   reads the answer into a small OcrResponse object. It does not save anything.
 *
 * Where the settings come from:
 *   - URL: Named Credential BD360_TruID (https://service-api.truid.one/api/v1).
 *   - Paths, header names, JSON key names: custom metadata TruID_Setting__mdt (record Default),
 *     so they can be corrected from docs/truid-ocr-api.md without changing code.
 *   - API key and password: NEVER in code. The header values are formulas
 *     {!$Credential.BD360_TruID.ApiKey} / {!$Credential.BD360_TruID.Password}; Salesforce
 *     replaces them with the values typed into the External Credential principal.
 *
 * Privacy rules:
 *   - The request summary for the log never contains the file content.
 *   - The response kept for the log has Aadhaar-style 12-digit numbers masked, long base64 blobs removed,
 *     and personal details removed (address, photo, gender, father's name -> "[removed]";
 *     name and date of birth -> "[present]") - issue #45.
 */
public with sharing class TruIdOcrClient {

    // Name of the External Credential that holds the ApiKey and Password parameters
    public static final String EXTERNAL_CREDENTIAL = 'BD360_TruID';

    // Long Text Area fields hold up to 32,768 characters; keep a margin.
    private static final Integer MAX_LOG_LENGTH = 32000;

    /** The answer for one document, in a simple shape. */
    public class OcrResponse {
        public String endpoint;          // callout:BD360_TruID/...
        public String requestSummary;    // what was sent, WITHOUT the file content
        public Integer statusCode;       // HTTP status code (null when the call never got an answer)
        public String matchStatus;       // TruID matchStatus, upper case (e.g. MATCH)
        public String name;              // name read from the document
        public String documentNumber;    // PAN / Aadhaar number read from the document (never saved in full)
        public String responseForLog;    // masked response body for Integration_Log__c
        public String calloutError;      // set when the call failed before an answer came back
        public Boolean timedOut = false; // true when that failure was a timeout (worth retrying)
        public Long durationMs;
    }

    /**
     * Calls TruID OCR for one file. Never throws: every problem is put in the OcrResponse,
     * so the caller can log it and decide whether to retry.
     * referenceId = our ApplicationForm Id, sent so TruID can echo it back (placeholder contract).
     */
    public static OcrResponse readDocument(String documentType, Id contentVersionId, String referenceId, TruID_Setting__mdt setting) {
        return readDocument(documentType, contentVersionId, referenceId, setting, null);
    }

    /**
     * Same, with extra JSON fields for the request (applicant name / DOB / number / scenario - used by the
     * mock TruID API; see TruIdKycService.applicantFields). They are listed in the log summary by name only.
     */
    public static OcrResponse readDocument(String documentType, Id contentVersionId, String referenceId, TruID_Setting__mdt setting,
                                           Map<String, Object> extraFields) {
        OcrResponse answer = new OcrResponse();
        String path = documentType == TruIdDocumentFinder.PAN ? setting.PAN_OCR_Path__c : setting.Aadhaar_OCR_Path__c;
        String namedCredential = String.isBlank(setting.Named_Credential__c) ? 'BD360_TruID' : setting.Named_Credential__c;
        answer.endpoint = 'callout:' + namedCredential + (path == null ? '' : path);

        // Read the file body only now, one file at a time (keeps heap use low)
        ContentVersion file = [
            SELECT Title, FileExtension, ContentSize, VersionData FROM ContentVersion WHERE Id = :contentVersionId
        ];
        String fileName = file.Title + (String.isBlank(file.FileExtension) ? '' : '.' + file.FileExtension);
        answer.requestSummary = methodOf(setting) + ' ' + path + ' | document=' + documentType + ' | file=' + fileName
            + ' | size=' + file.ContentSize + ' bytes | reference=' + referenceId + ' (file content not logged)'
            + (extraFields == null || extraFields.isEmpty() ? '' : ' | also sent: ' + String.join(new List<String>(extraFields.keySet()), ', '));

        Long startTime = System.currentTimeMillis();
        try {
            HttpRequest request = buildRequest(answer.endpoint, documentType, fileName, file.VersionData, referenceId, setting);
            if (extraFields != null && !extraFields.isEmpty()) {
                Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(request.getBody());
                body.putAll(extraFields);
                request.setBody(JSON.serialize(body));
            }
            HttpResponse response = new Http().send(request);
            answer.statusCode = response.getStatusCode();
            answer.responseForLog = maskForLog(response.getBody());
            // Read the body for EVERY answer: a failure can still say why
            // (e.g. HTTP 422 with matchStatus UNABLE_TO_READ in the placeholder contract).
            readAnswer(answer, response.getBody(), setting);
        } catch (CalloutException error) {
            // No answer at all: timeout, unknown host, missing credential, ...
            answer.calloutError = error.getMessage();
            answer.timedOut = error.getMessage() != null && error.getMessage().toLowerCase().contains('timed out');
        }
        answer.durationMs = System.currentTimeMillis() - startTime;
        return answer;
    }

    /**
     * Builds the HTTP request: JSON body with the file as base64 and the two auth headers as
     * credential formulas. Every JSON field name comes from TruID_Setting__mdt (docs/truid-ocr-api.md
     * section 2); a blank field name means "do not send that value".
     */
    @TestVisible
    private static HttpRequest buildRequest(String endpoint, String documentType, String fileName, Blob fileBody,
                                            String referenceId, TruID_Setting__mdt setting) {
        String fileField = String.isBlank(setting.File_Field_Name__c) ? 'document' : setting.File_Field_Name__c;
        Map<String, Object> body = new Map<String, Object>{ fileField => EncodingUtil.base64Encode(fileBody) };
        if (String.isNotBlank(setting.File_Name_Field_Name__c)) {
            body.put(setting.File_Name_Field_Name__c, fileName);
        }
        if (String.isNotBlank(setting.Reference_Field_Name__c)) {
            body.put(setting.Reference_Field_Name__c, referenceId);
        }
        if (String.isNotBlank(setting.Document_Type_Field_Name__c)) {
            body.put(setting.Document_Type_Field_Name__c, documentType.toUpperCase());
        }

        HttpRequest request = new HttpRequest();
        request.setEndpoint(endpoint);
        request.setMethod(methodOf(setting));
        request.setTimeout(60000); // OCR can be slow: 60 seconds (the most Salesforce allows a single call)
        request.setHeader('Content-Type', 'application/json');
        if (setting.Auth_From_Named_Credential__c == true) {
            // The Named Credential adds the login header itself (e.g. the mock TruID with a Basic External Credential)
            request.setBody(JSON.serialize(body));
            return request;
        }
        if (String.isNotBlank(setting.Api_Key_Header__c)) {
            request.setHeader(setting.Api_Key_Header__c, '{!$Credential.' + EXTERNAL_CREDENTIAL + '.ApiKey}');
        }
        if (String.isNotBlank(setting.Password_Header__c)) {
            request.setHeader(setting.Password_Header__c, '{!$Credential.' + EXTERNAL_CREDENTIAL + '.Password}');
        }
        request.setBody(JSON.serialize(body));
        return request;
    }

    /** HTTP method from the setting (POST when empty). */
    private static String methodOf(TruID_Setting__mdt setting) {
        return String.isBlank(setting.HTTP_Method__c) ? 'POST' : setting.HTTP_Method__c.trim().toUpperCase();
    }

    /** Reads name, number and matchStatus from a JSON answer. Missing fields or bad JSON leave them empty. */
    private static void readAnswer(OcrResponse answer, String body, TruID_Setting__mdt setting) {
        if (String.isBlank(body)) {
            return;
        }
        try {
            Object parsed = JSON.deserializeUntyped(body);
            answer.name = readText(parsed, setting.Response_Name_Key__c);
            answer.documentNumber = readText(parsed, setting.Response_Number_Key__c);
            String status = readText(parsed, setting.Response_Status_Key__c);
            // An error code (e.g. mock "error.code" = document_unreadable) is more specific than "failure"
            String errorCode = readText(parsed, setting.Response_Error_Key__c);
            if (String.isNotBlank(errorCode)) {
                status = errorCode;
            }
            answer.matchStatus = status == null ? null : status.trim().toUpperCase();
        } catch (JSONException error) {
            answer.matchStatus = null; // treated as "unknown result" by TruIdKycService
        }
    }

    /**
     * Follows a dotted key such as "data.name" through the parsed JSON.
     * Returns null when any part of the path is missing.
     */
    @TestVisible
    private static String readText(Object root, String keyPath) {
        if (root == null || String.isBlank(keyPath)) {
            return null;
        }
        Object current = root;
        for (String key : keyPath.split('\\.')) {
            if (!(current instanceof Map<String, Object>)) {
                return null;
            }
            current = ((Map<String, Object>) current).get(key);
        }
        return current == null ? null : String.valueOf(current);
    }

    /**
     * Makes a response safe to store: masks 12-digit (Aadhaar-style) numbers to their last
     * 4 digits and removes long base64 data (e.g. an image echoed back), then shortens it.
     */
    @TestVisible
    private static String maskForLog(String body) {
        if (body == null) {
            return null;
        }
        String safe = body.replaceAll('\\b\\d{4}[ -]?\\d{4}[ -]?(\\d{4})\\b', 'XXXX XXXX $1');
        safe = safe.replaceAll('[A-Za-z0-9+/=]{300,}', '[file data removed]');
        try {
            safe = JSON.serialize(redact(JSON.deserializeUntyped(safe)));
        } catch (JSONException notJson) {
            // not JSON (e.g. an HTML error page): keep the masked text
        }
        return safe.length() > MAX_LOG_LENGTH ? safe.substring(0, MAX_LOG_LENGTH) : safe;
    }

    // Personal details never kept in a log (project privacy rules)
    private static final Set<String> REMOVED_KEYS = new Set<String>{
        'address', 'address_local', 'photo', 'gender', 'care_of', 'father_name', 'document_pdf'
    };
    private static final Set<String> PRESENT_ONLY_KEYS = new Set<String>{ 'name', 'dob' };

    /** Walks the parsed JSON and replaces personal values; numbers stay (they are already masked). */
    @TestVisible
    private static Object redact(Object node) {
        if (node instanceof Map<String, Object>) {
            Map<String, Object> cleaned = new Map<String, Object>();
            Map<String, Object> source = (Map<String, Object>) node;
            for (String key : source.keySet()) {
                String lower = key.toLowerCase();
                if (REMOVED_KEYS.contains(lower)) {
                    cleaned.put(key, '[removed]');
                } else if (PRESENT_ONLY_KEYS.contains(lower) && source.get(key) != null) {
                    cleaned.put(key, '[present]');
                } else {
                    cleaned.put(key, redact(source.get(key)));
                }
            }
            return cleaned;
        }
        if (node instanceof List<Object>) {
            List<Object> cleaned = new List<Object>();
            for (Object item : (List<Object>) node) {
                cleaned.add(redact(item));
            }
            return cleaned;
        }
        return node;
    }
}
