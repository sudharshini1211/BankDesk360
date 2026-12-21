/**
 * IntegrationLogger
 * Jira: BBB-21 (Integration logging) - "every call logged so that failures can be traced"
 *
 * What it does:
 *   Builds Integration_Log__c rows and saves them.
 *
 * Why it is a separate class:
 *   Every REST call (KYC today, maybe more later) logs the same way, so the logging
 *   code lives in one place.
 *
 * Important rule (explain this in reviews):
 *   Salesforce does not allow a callout AFTER a record has been saved in the same
 *   transaction. So callers do all their callouts first, keep the log rows in a list,
 *   and call saveLogs() at the end.
 */
public with sharing class IntegrationLogger {

    // Long Text Area fields hold up to 32,768 characters; we keep a little margin.
    private static final Integer MAX_TEXT_LENGTH = 32000;

    /**
     * Creates (but does not save) a log row for one call.
     */
    public static Integration_Log__c newLog(String serviceName, String endpoint, String httpMethod, String requestBody) {
        Integration_Log__c log = new Integration_Log__c();
        log.Service_Name__c = serviceName;
        log.Endpoint__c = shorten(endpoint, 255);
        log.HTTP_Method__c = httpMethod;
        log.Request_Body__c = shorten(requestBody, MAX_TEXT_LENGTH);
        log.Called_At__c = System.now();
        log.Success__c = false;
        log.Retry_Count__c = 0;
        return log;
    }

    /**
     * Saves the log rows. allOrNone = false means one bad log row
     * never stops the others (and never breaks the business process).
     */
    public static void saveLogs(List<Integration_Log__c> logs) {
        if (logs == null || logs.isEmpty()) {
            return;
        }
        Database.SaveResult[] results = Database.insert(logs, false);
        for (Database.SaveResult result : results) {
            if (!result.isSuccess()) {
                System.debug(LoggingLevel.ERROR, 'Integration log not saved: ' + result.getErrors());
            }
        }
    }

    /**
     * Logs an error that is not a REST call (for example a rolled-back customer setup).
     */
    public static void logError(String serviceName, Id applicationId, String errorMessage) {
        Integration_Log__c log = newLog(serviceName, 'Internal', 'N/A', null);
        log.Application_Form__c = applicationId;
        log.Error_Message__c = shorten(errorMessage, MAX_TEXT_LENGTH);
        saveLogs(new List<Integration_Log__c>{ log });
    }

    /**
     * Cuts text that is too long for a field.
     */
    public static String shorten(String value, Integer maxLength) {
        if (value == null || value.length() <= maxLength) {
            return value;
        }
        return value.substring(0, maxLength);
    }
}
