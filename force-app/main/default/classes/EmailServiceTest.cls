/**
 * Tests for EmailService (email template wiring). The real BD360 templates are used (metadata is visible
 * in tests); the prepared messages are checked through EmailService.preparedMessages. Tests never deliver email.
 */
@isTest
private class EmailServiceTest {

    private static Id caseType(String developerName) {
        return Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get(developerName).getRecordTypeId();
    }

    private static Case newCase(Account customer, String recordType, String status) {
        Case request = new Case(RecordTypeId = caseType(recordType), AccountId = customer.Id, ContactId = customer.PersonContactId,
            Subject = 'Test request', Status = status, Origin = 'Portal');
        insert request;
        return request;
    }

    private static Messaging.SingleEmailMessage lastMessage() {
        return EmailService.preparedMessages[EmailService.preparedMessages.size() - 1];
    }

    // ---------------- applications (T01-T04)

    @isTest
    static void documentsRequestedEmailGoesToTheApplicant() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPE1234A', 'Salaried', 20000, 'Documents Requested', savings.Id);
        EmailService.Request request = new EmailService.Request();
        request.recordId = application.Id;

        EmailService.Result result = EmailService.send(new List<EmailService.Request>{ request })[0];

        Assert.isNotNull(result.message, 'a result message is always returned');
        Messaging.SingleEmailMessage message = lastMessage();
        Assert.areEqual('priya.sharma@nexorabank.example', message.getToAddresses()[0], 'sent to the applicant email');
        Assert.isTrue(message.getSubject().contains('more documents'), 'T02 subject: ' + message.getSubject());
        Assert.isTrue(message.getHtmlBody().contains('Hi Priya, one more step'), 'first name placeholder filled');
        Assert.isFalse(message.getHtmlBody().contains('{APPLICANT_FIRST_NAME}'), 'no placeholder left');
        Integration_Log__c log = [SELECT Service_Name__c, Endpoint__c, Application_Form__c FROM Integration_Log__c WHERE Service_Name__c = 'Email' LIMIT 1];
        Assert.areEqual('BD360_Documents_Required', log.Endpoint__c, 'template logged');
        Assert.areEqual(application.Id, log.Application_Form__c, 'log linked to the application');
    }

    @isTest
    static void approvedEmailShowsTheAccountType() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPE1235A', 'Salaried', 20000, 'Draft', savings.Id);
        EmailService.sendApprovedNow(application.Id);   // no portal user yet: goes to the applicant's address
        Assert.areEqual('priya.sharma@nexorabank.example', lastMessage().getToAddresses()[0], 'fallback to the address');
        String body = lastMessage().getHtmlBody();
        Assert.isTrue(body.contains('Nexora Savings Account'), 'account type filled from the product');
        Assert.isTrue(body.contains('Great news, Priya!'), 'greeting filled');
    }

    @isTest
    static void applicationStatusChoosesTheTemplate() {
        Assert.areEqual('BD360_Application_Received', EmailService.applicationTemplate('Submitted'), 'T01');
        Assert.areEqual('BD360_Documents_Required', EmailService.applicationTemplate('Documents Requested'), 'T02');
        Assert.areEqual('BD360_Application_Approved', EmailService.applicationTemplate('Approved'), 'T03');
        Assert.areEqual('BD360_Application_Rejected', EmailService.applicationTemplate('Rejected'), 'T04');
        Assert.isNull(EmailService.applicationTemplate('Draft'), 'no email for a draft');
    }

    @isTest
    static void draftApplicationAndMissingEmailAreSkipped() {
        ApplicationForm draft = BD360TestData.createApplication('Arjun', 'Mehta', 'ABCPM1234A', 'Salaried', 20000, 'Draft', null);
        EmailService.Result result = EmailService.sendOne(draft.Id, null);
        Assert.isFalse(result.success, 'nothing to send for a draft');
        Assert.isTrue(result.message.contains('No email for application status'), result.message);

        Applicant person = [SELECT Id FROM Applicant WHERE ApplicationFormId = :draft.Id];
        person.Email = null;
        update person;
        result = EmailService.sendOne(draft.Id, 'BD360_Application_Received');
        Assert.isTrue(result.message.contains('no email address'), result.message);
    }

    // ---------------- cases (T08-T13)

    @isTest
    static void newRequestsGetTheirReceivedEmail() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Case dispute = newCase(customer, 'BD360_Fee_Dispute', 'New');
        EmailService.sendOne(dispute.Id, null);
        Messaging.SingleEmailMessage message = lastMessage();
        Assert.areEqual(customer.PersonContactId, message.getToAddresses()[0], 'sent to the customer contact');
        Assert.isTrue(message.getSubject().startsWith('We\'ve received your fee dispute'), 'T09: ' + message.getSubject());
        Assert.isTrue(message.getHtmlBody().contains('Priya'), 'contact first name merged');
    }

    @isTest
    static void caseTypeAndStatusChooseTheTemplate() {
        Assert.areEqual('BD360_Card_Blocked', EmailService.caseTemplate('BD360_Card_Block', 'New', false), 'T08');
        Assert.areEqual('BD360_Fee_Dispute_Received', EmailService.caseTemplate('BD360_Fee_Dispute', 'New', false), 'T09');
        Assert.areEqual('BD360_Address_Change_Received', EmailService.caseTemplate('BD360_Address_Change', 'New', false), 'T10');
        Assert.areEqual('BD360_Statement_Ready', EmailService.caseTemplate('BD360_Statement_Request', 'New', false), 'T11');
        Assert.areEqual('BD360_Debit_Card_Issued', EmailService.caseTemplate('BD360_Debit_Card_Request', 'Closed', true), 'T12');
        Assert.areEqual('BD360_Request_Resolved', EmailService.caseTemplate('BD360_Statement_Request', 'Closed', false), 'T13');
        Assert.areEqual('BD360_Request_Resolved', EmailService.caseTemplate('BD360_Debit_Card_Request', 'Closed', false), 'T13 when no card');
        Assert.isNull(EmailService.caseTemplate('BD360_Debit_Card_Request', 'New', false), 'new debit card request: email comes when issued');
        Assert.isNull(EmailService.caseTemplate(null, 'New', false), 'non-BD360 case: no email');
        Assert.isNull(EmailService.caseTemplate('Other_Type', 'Closed', false), 'non-BD360 case: no email');
    }

    @isTest
    static void closedDebitCardRequestSendsCardIssued() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        IssuedCard card = BD360TestData.createCard(customer.Id);
        Case request = newCase(customer, 'BD360_Debit_Card_Request', 'New');
        update new Case(Id = request.Id, Issued_Card__c = card.Id, Status = 'Closed');
        EmailService.sendOne(request.Id, null);
        String body = lastMessage().getHtmlBody();
        Assert.isTrue(body.contains('XXXX XXXX XXXX 4417'), 'card last 4 from the formula field');
    }

    @isTest
    static void caseWithoutContactIsSkipped() {
        Case request = new Case(RecordTypeId = caseType('BD360_Statement_Request'), Subject = 'No contact', Status = 'New');
        insert request;
        EmailService.Result result = EmailService.sendOne(request.Id, null);
        Assert.isFalse(result.success, 'no customer to email');
        Assert.isTrue(result.message.contains('no email address'), result.message);
    }

    // ---------------- staff (switched off), card (T14), OTP (T07)

    @isTest
    static void staffEmailIsSwitchedOff() {
        // 14 Dec: staff alerts moved to Slack, so the old staff template is refused and nothing is sent
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Case request = newCase(customer, 'BD360_Statement_Request', 'New');
        Integer before = EmailService.preparedMessages.size();
        EmailService.Result result = EmailService.sendOne(request.Id, EmailService.STAFF_TEMPLATE);
        Assert.isFalse(result.success, 'no staff email');
        Assert.isTrue(result.message.contains('Slack'), result.message);
        Assert.areEqual(before, EmailService.preparedMessages.size(), 'no email prepared');
    }

    @isTest
    static void cardExpiryReminderGoesToTheCardHolder() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        IssuedCard card = BD360TestData.createCard(customer.Id);
        EmailService.sendOne(card.Id, null);
        Messaging.SingleEmailMessage message = lastMessage();
        Assert.areEqual(customer.PersonContactId, message.getToAddresses()[0], 'card holder');
        Assert.isTrue(message.getHtmlBody().contains('4417'), 'card last 4 in the body');
    }

    @isTest
    static void otpEmailCarriesTheCodeButNotInTheSubject() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Account loaded = [SELECT Id, FirstName, PersonEmail, PersonContactId FROM Account WHERE Id = :customer.Id];
        EmailService.sendOtp(loaded, '042917', 'Card Block');
        Messaging.SingleEmailMessage message = lastMessage();
        Assert.isTrue(message.getHtmlBody().contains('042917'), 'code in the body');
        Assert.isTrue(message.getHtmlBody().contains('Card Block'), 'request type in the body');
        Assert.isFalse(message.getSubject().contains('042917'), 'never the code in the subject');
    }

    // ---------------- free emails to portal users (issue #111)

    @isTest
    static void approvedEmailWaitsForThePortalLogin() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPE1236A', 'Salaried', 20000, 'Approved', savings.Id);
        EmailService.Result result = EmailService.sendOne(application.Id, null);   // what the outcome flow does
        Assert.isFalse(result.success, 'nothing sent before the portal user exists');
        Assert.isTrue(result.message.contains('waits for the Net Banking login'), result.message);
        Assert.areEqual(0, EmailService.preparedMessages.size(), 'no email prepared');
    }

    @isTest
    static void approvedEmailGoesToThePortalUserWhenItExists() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPE1237A', 'Salaried', 20000, 'Approved', savings.Id);
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        update new ApplicationForm(Id = application.Id, AccountId = customer.Id);
        Id contactId = [SELECT PersonContactId FROM Account WHERE Id = :customer.Id].PersonContactId;
        EmailService.testUserIdByContactId = new Map<Id, Id>{ contactId => UserInfo.getUserId() }; // stands in for the portal user

        EmailService.Result result = EmailService.sendApprovedNow(application.Id);

        Assert.isTrue(result.success, result.message);
        Assert.areEqual(UserInfo.getUserId(), lastMessage().getTargetObjectId(), 'sent to the user record (free)');
        Assert.isNull(lastMessage().getToAddresses(), 'no typed address');
        Assert.isFalse(lastMessage().getSaveAsActivity(), 'user emails must not be saved as activities');
    }

    // Issue #113: the Approved emails after portal user creation go out in their own transaction, with log + copy
    @isTest
    static void approvedEmailsLaterSaveLogAndCopy() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPE1239A', 'Salaried', 20000, 'Approved', savings.Id);
        Test.startTest();
        EmailService.sendApprovedEmailsLater(new List<Id>{ application.Id });
        Test.stopTest();   // runs the @future method
        Assert.areEqual(1, [SELECT COUNT() FROM Integration_Log__c WHERE Application_Form__c = :application.Id AND Endpoint__c = 'BD360_Application_Approved'], 'log saved');
        Assert.areEqual(1, [SELECT COUNT() FROM EmailMessage WHERE RelatedToId = :application.Id], 'copy saved');
    }

    @isTest
    static void customerEmailsGoToThePortalUser() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Account loaded = [SELECT Id, FirstName, PersonEmail, PersonContactId FROM Account WHERE Id = :customer.Id];
        EmailService.testUserIdByContactId = new Map<Id, Id>{ loaded.PersonContactId => UserInfo.getUserId() };

        EmailService.sendOtp(loaded, '042917', 'Card Block');
        Assert.areEqual(UserInfo.getUserId(), lastMessage().getTargetObjectId(), 'OTP to the portal user (free)');

        Case dispute = newCase(customer, 'BD360_Fee_Dispute', 'New');
        EmailService.sendOne(dispute.Id, null);
        Assert.areEqual(UserInfo.getUserId(), lastMessage().getTargetObjectId(), 'request email to the portal user (free)');

        IssuedCard card = BD360TestData.createCard(customer.Id);
        EmailService.sendOne(card.Id, null);
        Assert.areEqual(UserInfo.getUserId(), lastMessage().getTargetObjectId(), 'card reminder to the portal user (free)');
        Assert.isTrue(EmailService.preparedMessages[0].getHtmlBody().contains('042917'), 'merged body kept');
    }

    // ---------------- copy inside Salesforce (issue #111, demo without a mail domain)

    @isTest
    static void applicationEmailIsSavedOnTheApplication() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPE1238A', 'Salaried', 20000, 'Documents Requested', savings.Id);
        EmailService.Result result = EmailService.sendOne(application.Id, null);
        Assert.isTrue(result.message.contains('Copy saved'), result.message);
        EmailMessage copy = [SELECT Subject, ToAddress, Status, Incoming, FromName FROM EmailMessage WHERE RelatedToId = :application.Id];
        Assert.isTrue(copy.Subject.contains('more documents'), 'same subject as the email: ' + copy.Subject);
        Assert.areEqual('priya.sharma@nexorabank.example', copy.ToAddress, 'readable To');
        Assert.areEqual('3', copy.Status, 'Sent');
        Assert.isFalse(copy.Incoming, 'outgoing');
    }

    @isTest
    static void caseEmailIsSavedOnTheCase() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Case dispute = newCase(customer, 'BD360_Fee_Dispute', 'New');
        EmailService.sendOne(dispute.Id, null);
        Assert.areEqual(1, [SELECT COUNT() FROM EmailMessage WHERE ParentId = :dispute.Id], 'copy shown on the case');
    }

    @isTest
    static void otpCopyIsOnTheCustomerAndHidesTheCode() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Account loaded = [SELECT Id, FirstName, PersonEmail, PersonContactId FROM Account WHERE Id = :customer.Id];
        EmailService.demoOtpForTest = false; // demo switch off (normal behaviour)
        EmailService.sendOtp(loaded, '042917', 'Card Block');
        EmailMessage copy = [SELECT HtmlBody FROM EmailMessage WHERE RelatedToId = :customer.Id];
        Assert.isFalse(copy.HtmlBody.contains('042917'), 'the OTP code is never stored');
        Assert.isTrue(copy.HtmlBody.contains('••••••'), 'masked instead');
        Assert.areEqual('abc', EmailService.maskCode('abc', null), 'nothing to mask');
        Assert.isNull(EmailService.maskCode(null, '1'), 'null stays null');
    }

    @isTest
    static void demoSwitchShowsTheOtpInTheCopyButNotInTheLog() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Account loaded = [SELECT Id, FirstName, PersonEmail, PersonContactId FROM Account WHERE Id = :customer.Id];
        EmailService.demoOtpForTest = true; // demo switch on (A113)
        EmailService.sendOtp(loaded, '042917', 'Card Block');
        EmailMessage copy = [SELECT HtmlBody FROM EmailMessage WHERE RelatedToId = :customer.Id];
        Assert.isTrue(copy.HtmlBody.contains('042917'), 'demo: the tester can read the code in Salesforce');
        for (Integration_Log__c log : [SELECT Request_Body__c, Response_Body__c FROM Integration_Log__c]) {
            Assert.isFalse((log.Request_Body__c == null ? '' : log.Request_Body__c).contains('042917'), 'never in the log request');
            Assert.isFalse((log.Response_Body__c == null ? '' : log.Response_Body__c).contains('042917'), 'never in the log response');
        }
    }

    @isTest
    static void demoSwitchFollowsTheOrgSettingByDefault() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Account loaded = [SELECT Id, FirstName, PersonEmail, PersonContactId FROM Account WHERE Id = :customer.Id];
        BD360_Setting__mdt setting = BD360_Setting__mdt.getInstance('Default');
        Boolean switchOn = setting != null && setting.Show_Demo_OTP__c == true;
        EmailService.sendOtp(loaded, '042917', 'Card Block'); // no test override: reads the setting
        EmailMessage copy = [SELECT HtmlBody FROM EmailMessage WHERE RelatedToId = :customer.Id];
        Assert.areEqual(switchOn, copy.HtmlBody.contains('042917'), 'copy follows the Show Demo OTP setting');
    }

    // ---------------- helpers

    @isTest
    static void otherRecordsAndMissingTemplatesAreReported() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Assert.isTrue(EmailService.sendOne(customer.Id, null).message.contains('only sent for'), 'accounts are not emailed directly');
        IssuedCard card = BD360TestData.createCard(customer.Id);
        EmailService.Result result = EmailService.sendOne(card.Id, 'BD360_No_Such_Template');
        Assert.isFalse(result.success, 'missing template is not sent');
        Assert.isTrue(result.message.contains('was not found'), result.message);
    }

    @isTest
    static void placeholdersAreHtmlSafe() {
        String filled = EmailService.fill('Hi {APPLICANT_FIRST_NAME}', new Map<String, String>{ '{APPLICANT_FIRST_NAME}' => 'A & <B>' });
        Assert.areEqual('Hi A &amp; &lt;B&gt;', filled, 'special characters are escaped');
        Assert.isNull(EmailService.fill(null, new Map<String, String>()), 'null stays null');
    }
}
