/**
 * Tests for IntegrationLogger (BBB-21).
 */
@isTest
private class IntegrationLoggerTest {

    @isTest
    static void newLogFillsTheBasicFields() {
        Integration_Log__c log = IntegrationLogger.newLog('KYC Check', 'callout:BD360_KYC/verify', 'POST', '{"a":1}');

        System.assertEquals('KYC Check', log.Service_Name__c);
        System.assertEquals('POST', log.HTTP_Method__c);
        System.assertEquals(false, log.Success__c, 'A new log starts as not successful');
        System.assertNotEquals(null, log.Called_At__c);
    }

    @isTest
    static void saveLogsInsertsRows() {
        List<Integration_Log__c> logs = new List<Integration_Log__c>{
            IntegrationLogger.newLog('KYC Check', 'x', 'POST', 'one'),
            IntegrationLogger.newLog('KYC Check', 'x', 'POST', 'two')
        };

        Test.startTest();
        IntegrationLogger.saveLogs(logs);
        IntegrationLogger.saveLogs(new List<Integration_Log__c>()); // empty list must not fail
        Test.stopTest();

        System.assertEquals(2, [SELECT COUNT() FROM Integration_Log__c]);
    }

    @isTest
    static void logErrorSavesTheMessage() {
        Test.startTest();
        IntegrationLogger.logError('Customer Setup', null, 'Something failed');
        Test.stopTest();

        Integration_Log__c saved = [SELECT Service_Name__c, Success__c, Error_Message__c FROM Integration_Log__c];
        System.assertEquals('Customer Setup', saved.Service_Name__c);
        System.assertEquals(false, saved.Success__c);
        System.assertEquals('Something failed', saved.Error_Message__c);
    }

    @isTest
    static void shortenCutsLongText() {
        System.assertEquals('abc', IntegrationLogger.shorten('abcdef', 3));
        System.assertEquals('ab', IntegrationLogger.shorten('ab', 3));
        System.assertEquals(null, IntegrationLogger.shorten(null, 3));
    }
}
