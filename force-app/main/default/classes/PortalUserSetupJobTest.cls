/**
 * Tests for PortalUserSetupJob (BBB-37).
 * A real portal user needs Digital Experiences and a portal profile, which cannot be switched on
 * inside a test, so the actual login is checked manually (see PROJECT_DOCUMENTATION.md, test T-4.4).
 * These tests cover the job's own logic: error logging and skipping customers without email.
 */
@isTest
private class PortalUserSetupJobTest {

    private static Account createCustomer(String email) {
        Id personType = [SELECT Id FROM RecordType WHERE SobjectType = 'Account' AND IsPersonType = true LIMIT 1].Id;
        Account customer = new Account(RecordTypeId = personType, FirstName = 'Priya', LastName = 'Sharma', PersonEmail = email);
        insert customer;
        return customer;
    }

    @isTest
    static void missingPortalProfileIsLogged() {
        Account customer = createCustomer('priya.sharma@nexorabank.example');
        PortalUserSetupJob.profileNameOverride = 'Profile That Does Not Exist';

        Test.startTest();
        System.enqueueJob(new PortalUserSetupJob(new List<Id>{ customer.Id }));
        Test.stopTest();

        Integration_Log__c log = [SELECT Service_Name__c, Error_Message__c FROM Integration_Log__c];
        System.assertEquals('Portal User Setup', log.Service_Name__c);
        System.assert(log.Error_Message__c.contains('not found'));
        System.assertEquals(0, [SELECT COUNT() FROM User WHERE Email = 'priya.sharma@nexorabank.example']);
    }

    @isTest
    static void customerWithoutEmailIsSkipped() {
        Account customer = createCustomer(null);
        PortalUserSetupJob.profileNameOverride = [SELECT Name FROM Profile WHERE Name = 'Standard User' LIMIT 1].Name;

        Test.startTest();
        PortalUserSetupJob.createPortalUsers(new List<Id>{ customer.Id });
        Test.stopTest();

        Integration_Log__c log = [SELECT Error_Message__c FROM Integration_Log__c];
        System.assert(log.Error_Message__c.contains('no email'));
    }

    @isTest
    static void everyCustomerGetsALoginOrALoggedError() {
        Account customer = createCustomer('priya.sharma@nexorabank.example');
        // "Standard User" is not a portal profile, so Salesforce should refuse the ContactId.
        // This runs all the user-building code and proves a refused user is logged, not lost silently.
        PortalUserSetupJob.profileNameOverride = 'Standard User';

        Test.startTest();
        // runAs gives the User insert its own context (Account + User in one test = mixed DML)
        System.runAs(new User(Id = UserInfo.getUserId())) {
            PortalUserSetupJob.createPortalUsers(new List<Id>{ customer.Id });
        }
        Test.stopTest();

        Integer created = [SELECT COUNT() FROM User WHERE Username = 'priya.sharma@nexorabank.example.bd360'];
        Integer logged = [SELECT COUNT() FROM Integration_Log__c WHERE Service_Name__c = 'Portal User Setup'];
        System.assertEquals(1, created + logged, 'Each customer ends with either a login or a logged error');
    }

    // Issue #113: after the login step the Approved email goes out in its own transaction (@future),
    // so its log is saved. Here the login is refused (not a portal profile), so the email falls back to the address.
    @isTest
    static void approvedEmailIsSentAfterTheLoginStep() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPU1234A', 'Salaried', 20000, 'Approved', savings.Id);
        Account customer = createCustomer('priya.sharma@nexorabank.example');
        update new Account(Id = customer.Id, Source_Application__c = application.Id);
        PortalUserSetupJob.profileNameOverride = 'Standard User';

        Test.startTest();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            PortalUserSetupJob.createPortalUsers(new List<Id>{ customer.Id });
        }
        Test.stopTest();   // runs EmailService.sendApprovedEmailsLater

        Integer approvedLogs = [SELECT COUNT() FROM Integration_Log__c
                                WHERE Application_Form__c = :application.Id AND Endpoint__c = 'BD360_Application_Approved'];
        System.assertEquals(1, approvedLogs, 'the Approved email was handled and logged after the login step');
    }
}
