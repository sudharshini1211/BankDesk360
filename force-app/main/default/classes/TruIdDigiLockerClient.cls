/**
 * TruIdDigiLockerClient
 * Story: KYC via DigiLocker (TruID) - plan story, not in Jira
 *
 * What it does:
 *   Makes ONE DigiLocker call to TruID (initiate, complete, pan or aadhaar) and handles:
 *     - the headers TruID needs on every call: Basic auth (built by Salesforce from the External
 *       Credential, never in code), X-Request-Id (32 letters/digits, new for every attempt) and X-Timestamp;
 *     - the retry rule: HTTP 429 / 502 / 503 (TruID_Setting__mdt.DigiLocker_Retryable_Status_Codes__c) and
 *       timeouts are tried again straight away, at most 3 retries (Max_Retries__c);
 *     - one Integration_Log__c row per attempt (Retry_Count__c 0..3), with a REDACTED response.
 *   It does not save anything itself: the caller saves the log rows after all callouts (Salesforce rule).
 *
 * Privacy (DigiLocker live-test privacy rule):
 *   The log keeps only an allow-list of safe values: status, code, message, error reason, link expiry,
 *   masked PAN, Aadhaar last 4, and "[present]" markers. Photo, PDF, address, name, DOB, the full numbers,
 *   the authorization code, code_verifier and reference_key are never written to the log.
 */
public with sharing class TruIdDigiLockerClient {

    public static final String SERVICE_NAME = 'TruID DigiLocker';

    /** The answer of one call (after retries), in a simple shape. */
    public class CallResult {
        public Integer statusCode;               // last HTTP code (null when no answer at all)
        public Map<String, Object> data;         // the "data" object of a successful answer (kept in memory only)
        public String message;                   // TruID "message"
        public String reason;                    // TruID "errors.reason", e.g. NO_ACTIVE_SUBSCRIPTION
        public String calloutError;              // set when the last attempt got no answer
        public Integer retriesUsed = 0;          // 0..3
        public Boolean limitReached = false;     // true when the last attempt was still a temporary problem

        /** True for HTTP 2xx with TruID "status": true. */
        public Boolean isSuccess() {
            return statusCode != null && statusCode >= 200 && statusCode < 300 && data != null;
        }
    }

    /**
     * Sends one DigiLocker request, retrying temporary problems, and adds a log row per attempt to logs.
     * path = e.g. /services/digilocker/pan; body = JSON fields; logSummary = what we sent, WITHOUT secrets.
     */
    public static CallResult send(String path, Map<String, Object> body, String logSummary, Id applicationId,
                                  String documentType, TruID_Setting__mdt setting, List<Integration_Log__c> logs) {
        return send(SERVICE_NAME, path, body, logSummary, applicationId, documentType, setting, logs);
    }

    /**
     * Same, with the service name written on the log rows (also used by TruIdOkycService for Aadhaar OKYC:
     * same headers, same retry rule, same redacted logging).
     */
    public static CallResult send(String serviceName, String path, Map<String, Object> body, String logSummary, Id applicationId,
                                  String documentType, TruID_Setting__mdt setting, List<Integration_Log__c> logs) {
        Integer maxRetries = setting.Max_Retries__c == null ? 3 : setting.Max_Retries__c.intValue();
        Set<String> retryCodes = toSet(setting.DigiLocker_Retryable_Status_Codes__c);
        String endpoint = 'callout:' + (String.isBlank(setting.Named_Credential__c) ? 'BD360_TruID' : setting.Named_Credential__c) + path;

        CallResult result;
        for (Integer attempt = 0; attempt <= maxRetries; attempt++) {
            result = sendOnce(endpoint, body, setting);
            result.retriesUsed = attempt;

            Boolean temporary = (result.calloutError != null && result.calloutError.toLowerCase().contains('timed out'))
                || retryCodes.contains(String.valueOf(result.statusCode));
            result.limitReached = temporary && attempt == maxRetries;

            logs.add(buildLog(serviceName, endpoint, logSummary, applicationId, documentType, attempt, result, temporary));
            if (!temporary) {
                break; // success, or a problem a retry cannot fix
            }
        }
        return result;
    }

    /** One HTTP attempt. Never throws: problems are put in the CallResult. */
    private static CallResult sendOnce(String endpoint, Map<String, Object> body, TruID_Setting__mdt setting) {
        CallResult result = new CallResult();
        HttpRequest request = new HttpRequest();
        request.setEndpoint(endpoint);
        request.setMethod('POST');
        request.setTimeout(15000); // 15 s: start + complete + 2 fetches with retries must fit Salesforce's 120 s total
        request.setHeader('Content-Type', 'application/json');
        if (setting.Auth_From_Named_Credential__c != true) {
            request.setHeader('Authorization', basicAuthFormula(setting)); // otherwise the Named Credential adds it
        }
        request.setHeader('X-Request-Id', EncodingUtil.convertToHex(Crypto.generateAesKey(128))); // 32 hex characters
        request.setHeader('X-Timestamp', String.valueOf(Datetime.now().getTime() / 1000));
        request.setBody(JSON.serialize(body));
        try {
            HttpResponse response = new Http().send(request);
            result.statusCode = response.getStatusCode();
            readBody(result, response.getBody());
        } catch (CalloutException error) {
            result.calloutError = error.getMessage();
        }
        return result;
    }

    /**
     * The Authorization header value as a Salesforce credential formula:
     * 'Basic ' + base64(username:password), where both values come from the External Credential principal.
     * Salesforce replaces the formula just before sending; the real values never reach Apex.
     */
    @TestVisible
    private static String basicAuthFormula(TruID_Setting__mdt setting) {
        String userParam = String.isBlank(setting.Credential_User_Parameter__c) ? 'ApiKey' : setting.Credential_User_Parameter__c;
        String passwordParam = String.isBlank(setting.Credential_Password_Parameter__c) ? 'Password' : setting.Credential_Password_Parameter__c;
        String credential = '$Credential.' + TruIdOcrClient.EXTERNAL_CREDENTIAL + '.';
        return '{!\'Basic \' & BASE64ENCODE(BLOB(' + credential + userParam + ' & \':\' & ' + credential + passwordParam + '))}';
    }

    /** Reads data / message / errors.reason from TruID's JSON. Bad JSON leaves them empty. */
    private static void readBody(CallResult result, String body) {
        if (String.isBlank(body)) {
            return;
        }
        try {
            Map<String, Object> parsed = (Map<String, Object>) JSON.deserializeUntyped(body);
            result.message = (String) parsed.get('message');
            // TruID format: {status: true/false, message, errors: {reason}}
            if (parsed.get('errors') instanceof Map<String, Object>) {
                Object reason = ((Map<String, Object>) parsed.get('errors')).get('reason');
                result.reason = reason == null ? null : String.valueOf(reason);
            }
            // Mock TruID format: {status: "success"/"failure", error: {code, message}}
            if (parsed.get('error') instanceof Map<String, Object>) {
                Map<String, Object> error = (Map<String, Object>) parsed.get('error');
                result.reason = error.get('code') == null ? null : String.valueOf(error.get('code')).toUpperCase();
                result.message = error.get('message') == null ? result.message : String.valueOf(error.get('message'));
            }
            Boolean ok = (parsed.get('status') instanceof Boolean && (Boolean) parsed.get('status'))
                || 'success'.equalsIgnoreCase(String.valueOf(parsed.get('status')));
            if (ok && parsed.get('data') instanceof Map<String, Object>) {
                result.data = (Map<String, Object>) parsed.get('data');
            }
        } catch (Exception error) {
            result.message = 'TruID answer was not valid JSON.';
        }
    }

    /** One log row for one attempt. */
    private static Integration_Log__c buildLog(String serviceName, String endpoint, String logSummary, Id applicationId, String documentType,
                                               Integer attempt, CallResult result, Boolean temporary) {
        Integration_Log__c log = IntegrationLogger.newLog(serviceName, endpoint, 'POST', logSummary);
        log.Application_Form__c = applicationId;
        log.Document_Type__c = documentType;
        log.Status_Code__c = result.statusCode;
        log.Retry_Count__c = attempt;
        log.Success__c = result.isSuccess();
        log.Match_Status__c = IntegrationLogger.shorten(result.reason, 50);
        log.Response_Body__c = redactedSummary(result);
        if (!result.isSuccess()) {
            String problem = result.calloutError != null ? 'No answer: ' + result.calloutError
                : 'HTTP ' + result.statusCode + (result.reason == null ? '' : ' ' + result.reason) + ' - ' + result.message;
            if (result.limitReached) {
                problem = 'Retry limit reached (' + attempt + ' of ' + attempt + '): ' + problem;
            } else if (temporary) {
                problem += ' (temporary - retried)';
            }
            log.Error_Message__c = IntegrationLogger.shorten(problem, 32000);
        }
        return log;
    }

    /**
     * Builds the text kept in the log from an ALLOW-LIST - anything not listed here is never stored.
     * Values that identify the person are reduced to masks or "[present]".
     */
    @TestVisible
    private static String redactedSummary(CallResult result) {
        Map<String, Object> safe = new Map<String, Object>{
            'code' => result.statusCode, 'message' => result.message, 'reason' => result.reason
        };
        if (result.data != null) {
            Map<String, Object> data = new Map<String, Object>();
            for (String key : new List<String>{ 'expires_in', 'expires_in_seconds', 'tranx_id', 'state', 'verification_flag', 'source', 'signature_valid' }) {
                if (result.data.containsKey(key)) {
                    data.put(key, result.data.get(key));
                }
            }
            if (result.data.get('pan_number') != null) {
                data.put('pan_number', maskPan(String.valueOf(result.data.get('pan_number'))));
            }
            if (result.data.get('aadhaar_number') != null) {
                data.put('aadhaar_number', 'XXXX XXXX ' + lastFourDigits(String.valueOf(result.data.get('aadhaar_number'))));
            }
            if (result.data.get('aadhaar_masked') != null) {
                data.put('aadhaar_masked', 'XXXX XXXX ' + lastFourDigits(String.valueOf(result.data.get('aadhaar_masked'))));
            }
            for (String key : new List<String>{ 'url', 'reference_key', 'session_id', 'name', 'dob' }) {
                if (result.data.get(key) != null) {
                    data.put(key, '[present]');
                }
            }
            for (String key : new List<String>{ 'photo', 'document_pdf', 'address', 'address_local', 'care_of', 'father_name', 'gender' }) {
                if (result.data.get(key) != null) {
                    data.put(key, '[removed]');
                }
            }
            safe.put('data', data);
        }
        return JSON.serialize(safe);
    }

    /** XXXXXX + last 4 characters, e.g. XXXXXX234F. */
    public static String maskPan(String pan) {
        String cleaned = pan == null ? '' : pan.replaceAll('[^A-Za-z0-9]', '').toUpperCase();
        return 'XXXXXX' + cleaned.right(4);
    }

    /** Last 4 digits of a number that may already be masked (e.g. xxxxxxxx1234 -> 1234). */
    public static String lastFourDigits(String value) {
        return value == null ? '' : value.replaceAll('[^0-9]', '').right(4);
    }

    /** "429, 502" -> {429, 502}. */
    private static Set<String> toSet(String commaList) {
        Set<String> values = new Set<String>();
        if (String.isNotBlank(commaList)) {
            for (String value : commaList.split(',')) {
                if (String.isNotBlank(value)) {
                    values.add(value.trim());
                }
            }
        }
        return values;
    }
}
