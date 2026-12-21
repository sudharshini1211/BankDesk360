/**
 * Tests for WhatsAppService (WhatsApp notifications via the Twilio Sandbox).
 * Twilio is never called: TwilioMock below plays its answer. The setting is put in WhatsAppService.testSetting
 * because custom metadata cannot be inserted in a test. All data is synthetic (@nexorabank.example, 90000 numbers).
 */
@IsTest
private class WhatsAppServiceTest {

    /** Plays one Twilio answer and remembers the request it got. */
    private class TwilioMock implements HttpCalloutMock {
        Integer statusCode;
        String body;
        HttpRequest lastRequest;
        TwilioMock(Integer statusCode, String body) {
            this.statusCode = statusCode;
            this.body = body;
        }
        public HttpResponse respond(HttpRequest request) {
            lastRequest = request;
            HttpResponse response = new HttpResponse();
            response.setStatusCode(statusCode);
            response.setBody(body);
            return response;
        }
    }

    /** Throws like a timeout would. */
    private class TimeoutMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest request) {
            throw new CalloutException('Read timed out');
        }
    }

    private static final String QUEUED = '{"sid":"SM123","status":"queued","to":"whatsapp:+919000000001","body":"x"}';

    // ---------------- helpers

    private static void switchOn() {
        WhatsAppService.testSetting = new WhatsApp_Setting__mdt(Enabled__c = true, Account_Sid__c = 'ACtest000',
            From_Number__c = 'whatsapp:+14155238886', Country_Code__c = '+91', Named_Credential__c = 'BD360_Twilio');
    }

    private static Account optedInCustomer() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        // Update only the two fields (a Person Account's Name cannot be written)
        update new Account(Id = customer.Id, Phone = '90000 00001', WhatsApp_Opt_In__c = true);
        return customer;
    }

    private static Case newCase(Account customer, String recordType, String status) {
        Id typeId = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get(recordType).getRecordTypeId();
        Case request = new Case(RecordTypeId = typeId, AccountId = customer.Id, ContactId = customer.PersonContactId,
            Subject = 'Test request', Status = status, Origin = 'Portal');
        insert request;
        return request;
    }

    private static WhatsAppService.Result sendFor(Id recordId) {
        WhatsAppService.Request request = new WhatsAppService.Request();
        request.recordId = recordId;
        return WhatsAppService.send(new List<WhatsAppService.Request>{ request })[0];
    }

    private static Integration_Log__c lastLog() {
        return [SELECT Request_Body__c, Response_Body__c, Status_Code__c, Success__c, Error_Message__c, Case__c, Application_Form__c
                FROM Integration_Log__c WHERE Service_Name__c = 'WhatsApp' ORDER BY CreatedDate DESC, Id DESC LIMIT 1];
    }

    // ---------------- sending

    @IsTest
    static void requestReceivedIsSentToAnOptedInCustomer() {
        Account customer = optedInCustomer();
        Case request = newCase(customer, 'BD360_Card_Block', 'New');
        switchOn();
        TwilioMock mock = new TwilioMock(201, QUEUED);
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        WhatsAppService.Result result = sendFor(request.Id);
        Test.stopTest();

        Assert.isTrue(result.success, result.message);
        Assert.areEqual('callout:BD360_Twilio/Accounts/ACtest000/Messages.json', mock.lastRequest.getEndpoint(), 'Twilio Messages URL');
        String body = EncodingUtil.urlDecode(mock.lastRequest.getBody(), 'UTF-8');
        Assert.isTrue(body.contains('To=whatsapp:+919000000001'), 'number normalised to +91: ' + body);
        Assert.isTrue(body.contains('From=whatsapp:+14155238886'), 'sandbox sender');
        Assert.isTrue(body.contains('we received your'), 'request received text');
        Integration_Log__c log = lastLog();
        Assert.isTrue(log.Success__c, 'success logged');
        Assert.areEqual(201, log.Status_Code__c, 'status code logged');
        Assert.areEqual(request.Id, log.Case__c, 'log linked to the case');
        Assert.isTrue(log.Request_Body__c.contains('••••0001'), 'number masked in the log');
        Assert.isFalse(log.Request_Body__c.contains('9000000001'), 'full number never logged');
        Assert.isFalse(log.Response_Body__c.contains('+919000000001'), 'Twilio answer redacted');
    }

    @IsTest
    static void closedRequestSaysResolved() {
        Account customer = optedInCustomer();
        Case request = newCase(customer, 'BD360_Fee_Dispute', 'New');
        request.Status = 'Closed';
        update request;
        switchOn();
        TwilioMock mock = new TwilioMock(201, QUEUED);
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        WhatsAppService.Result result = sendFor(request.Id);
        Test.stopTest();

        Assert.isTrue(result.success, result.message);
        Assert.isTrue(EncodingUtil.urlDecode(mock.lastRequest.getBody(), 'UTF-8').contains('is resolved'), 'resolved text');
    }

    @IsTest
    static void approvedApplicationOfAnOptedInCustomerIsSent() {
        Account customer = optedInCustomer();
        ApplicationForm application = [SELECT Id FROM ApplicationForm WHERE AccountId = :customer.Id LIMIT 1];
        switchOn();
        TwilioMock mock = new TwilioMock(201, QUEUED);
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        WhatsAppService.Result result = sendFor(application.Id);
        Test.stopTest();

        Assert.isTrue(result.success, result.message);
        Assert.isTrue(EncodingUtil.urlDecode(mock.lastRequest.getBody(), 'UTF-8').contains('is approved'), 'approved text');
        Assert.areEqual(application.Id, lastLog().Application_Form__c, 'log linked to the application');
    }

    @IsTest
    static void rejectedApplicationWithoutCustomerIsSkipped() {
        ApplicationForm application = BD360TestData.createApplication('Arjun', 'Mehta', 'ABCPM1234A', 'Salaried', 20000, 'Rejected', null);
        switchOn();
        WhatsAppService.Result result = sendFor(application.Id);
        Assert.isFalse(result.success, 'no customer record = no consent');
        Assert.isTrue(result.message.contains('No customer record'), result.message);
        Assert.isTrue(lastLog().Response_Body__c.startsWith('Not sent'), 'the skip is logged');
    }

    // ---------------- the consent rule and other skips

    @IsTest
    static void customerWithoutOptInGetsNothing() {
        Account customer = optedInCustomer();
        update new Account(Id = customer.Id, WhatsApp_Opt_In__c = false);
        Case request = newCase(customer, 'BD360_Card_Block', 'New');
        switchOn();
        TwilioMock mock = new TwilioMock(201, QUEUED);
        Test.setMock(HttpCalloutMock.class, mock);

        WhatsAppService.Result result = sendFor(request.Id);

        Assert.isFalse(result.success, 'no opt-in, no message');
        Assert.isNull(mock.lastRequest, 'Twilio was never called');
        Assert.isTrue(result.message.contains('not opted in'), result.message);
    }

    @IsTest
    static void switchedOffSendsNothing() {
        Account customer = optedInCustomer();
        Case request = newCase(customer, 'BD360_Card_Block', 'New');
        WhatsAppService.testSetting = new WhatsApp_Setting__mdt(Enabled__c = false);
        WhatsAppService.Result result = sendFor(request.Id);
        Assert.isTrue(result.message.contains('switched off'), result.message);
    }

    @IsTest
    static void skipReasonsAreClear() {
        WhatsApp_Setting__mdt noSid = new WhatsApp_Setting__mdt(Enabled__c = true, From_Number__c = 'whatsapp:+14155238886');
        Assert.isTrue(WhatsAppService.whySkip(noSid, new Account(), '+919000000001').contains('Account SID'), 'SID missing');
        switchOn();
        Account optedIn = new Account(WhatsApp_Opt_In__c = true);
        Assert.isTrue(WhatsAppService.whySkip(WhatsAppService.testSetting, optedIn, null).contains('mobile number'), 'no number');
        Assert.isNull(WhatsAppService.whySkip(WhatsAppService.testSetting, optedIn, '+919000000001'), 'all good');
    }

    @IsTest
    static void otherRecordsAndStatusesAreSkipped() {
        Assert.isTrue(sendFor(null).message.contains('only sent for'), 'no record');
        ApplicationForm draft = BD360TestData.createApplication('Arjun', 'Mehta', 'ABCPM1235A', 'Salaried', 20000, 'Draft', null);
        Assert.isTrue(sendFor(draft.Id).message.contains('No WhatsApp message for application status'), 'draft');
        Account customer = optedInCustomer();
        Case handover = newCase(customer, 'BD360_Chat_Handover', 'New');
        Assert.isTrue(sendFor(handover.Id).message.contains('Not a BankDesk360 service request'), 'chat handover');
    }

    // ---------------- Twilio errors

    @IsTest
    static void twilioErrorIsLoggedNotThrown() {
        Account customer = optedInCustomer();
        Case request = newCase(customer, 'BD360_Card_Block', 'New');
        switchOn();
        // 63015: the number has not joined the Sandbox
        Test.setMock(HttpCalloutMock.class, new TwilioMock(400, '{"code":63015,"message":"Recipient has not joined the sandbox","status":400}'));

        Test.startTest();
        WhatsAppService.Result result = sendFor(request.Id);
        Test.stopTest();

        Assert.isFalse(result.success, 'not sent');
        Assert.isTrue(result.message.contains('400'), result.message);
        Integration_Log__c log = lastLog();
        Assert.isFalse(log.Success__c, 'failure logged');
        Assert.isTrue(log.Response_Body__c.contains('63015'), 'Twilio error code kept');
    }

    @IsTest
    static void timeoutIsLoggedNotThrown() {
        Account customer = optedInCustomer();
        Case request = newCase(customer, 'BD360_Card_Block', 'New');
        switchOn();
        Test.setMock(HttpCalloutMock.class, new TimeoutMock());

        Test.startTest();
        WhatsAppService.Result result = sendFor(request.Id);
        Test.stopTest();

        Assert.isFalse(result.success, 'not sent');
        Assert.isTrue(lastLog().Error_Message__c.contains('timed out'), 'timeout logged');
    }

    @IsTest
    static void templateModeSendsTheTextAsVariableOne() {
        Account customer = optedInCustomer();
        Case request = newCase(customer, 'BD360_Card_Block', 'New');
        switchOn();
        WhatsAppService.testSetting.Content_Sid__c = 'HXtest000';
        TwilioMock mock = new TwilioMock(201, QUEUED);
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        WhatsAppService.Result result = sendFor(request.Id);
        Test.stopTest();

        Assert.isTrue(result.success, result.message);
        String body = EncodingUtil.urlDecode(mock.lastRequest.getBody(), 'UTF-8');
        Assert.isTrue(body.contains('ContentSid=HXtest000'), 'template used: ' + body);
        Assert.isTrue(body.contains('ContentVariables={"1":"Nexora Bank: we received your'), 'text is variable 1: ' + body);
        Assert.isFalse(body.contains('&Body='), 'no plain Body in template mode');
    }

    // ---------------- small helpers

    @IsTest
    static void phoneNumbersAreNormalised() {
        Assert.areEqual('+919876543210', WhatsAppService.normalisePhone('98765 43210', '+91'), 'spaces');
        Assert.areEqual('+919876543210', WhatsAppService.normalisePhone('+91-98765-43210', '+91'), 'plus and dashes');
        Assert.areEqual('+919876543210', WhatsAppService.normalisePhone('919876543210', null), '12 digits with 91');
        Assert.isNull(WhatsAppService.normalisePhone('12345', '+91'), 'too short');
        Assert.isNull(WhatsAppService.normalisePhone(null, '+91'), 'empty');
        Assert.areEqual('(none)', WhatsAppService.maskNumber(null), 'nothing to mask');
        Assert.isTrue(WhatsAppService.readAnswer('not json').message.contains('not JSON'), 'bad answer handled');
    }

    // ---------------- portal opt-in

    @IsTest
    static void portalCustomerChangesOnlyTheirOwnOptIn() {
        UserRole role = new UserRole(Name = 'BD360 WhatsApp Test Role');
        insert role;
        User admin = makeUser([SELECT Id FROM Profile WHERE Name = 'System Administrator'].Id, 'waadmin', null);
        admin.UserRoleId = role.Id;
        insert admin;
        User portalUser;
        Account customer;
        System.runAs(admin) {
            Id personType = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName().get('PersonAccount').getRecordTypeId();
            customer = new Account(RecordTypeId = personType, FirstName = 'Priya', LastName = 'WaTest',
                PersonEmail = 'priya.watest@nexorabank.example');
            insert customer;
            Id contactId = [SELECT PersonContactId FROM Account WHERE Id = :customer.Id].PersonContactId;
            portalUser = makeUser([SELECT Id FROM Profile WHERE Name = 'BD360 Customer Portal User'].Id, 'wapriya', contactId);
            insert portalUser;
        }

        Test.startTest();
        System.runAs(portalUser) {
            Assert.isTrue(WhatsAppService.setMyOptIn(true), 'switched on');
        }
        Test.stopTest();

        Account saved = [SELECT WhatsApp_Opt_In__c, WhatsApp_Opt_In_Date__c FROM Account WHERE Id = :customer.Id];
        Assert.isTrue(saved.WhatsApp_Opt_In__c, 'opt-in saved');
        Assert.isNotNull(saved.WhatsApp_Opt_In_Date__c, 'consent date saved');
    }

    @IsTest
    static void staffCannotUseThePortalOptIn() {
        try {
            WhatsAppService.setMyOptIn(true);
            Assert.fail('a staff user has no own customer account');
        } catch (AuraHandledException expected) {
            Assert.isNotNull(expected, 'refused');
        }
    }

    private static User makeUser(Id profileId, String alias, Id contactId) {
        String unique = alias + DateTime.now().getTime() + Crypto.getRandomInteger();
        return new User(ProfileId = profileId, ContactId = contactId, LastName = alias, Alias = alias.left(8),
            Email = alias + '@nexorabank.example', Username = unique.replace('-', '') + '@nexorabank.bd360.test',
            TimeZoneSidKey = 'Asia/Kolkata', LocaleSidKey = 'en_IN', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
    }
}
