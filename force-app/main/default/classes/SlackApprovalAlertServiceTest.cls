/**
 * Tests for SlackApprovalAlertService: approval requests posted to the Slack approvals channel,
 * switch off, no pending approval, Slack errors, and no customer data in the message.
 */
@IsTest
private class SlackApprovalAlertServiceTest {

    /** Fake Slack: answers with the given body and remembers what was sent. */
    private class SlackMock implements HttpCalloutMock {
        String body;
        List<String> bodies = new List<String>();
        SlackMock(String body) {
            this.body = body;
        }
        public HttpResponse respond(HttpRequest request) {
            bodies.add(request.getBody());
            HttpResponse response = new HttpResponse();
            response.setStatusCode(200);
            response.setBody(body);
            return response;
        }
    }

    /** Turns Slack on (or off) for this test only; custom metadata cannot be inserted in tests. */
    private static void useSetting(Boolean enabled, String approvalChannel) {
        Slack_Setting__mdt setting = new Slack_Setting__mdt();
        setting.Enabled__c = enabled;
        setting.Named_Credential__c = 'BD360_Slack';
        setting.L1_Channel__c = '#test-l1';
        setting.L2_Channel__c = '#test-l2';
        setting.L3_Channel__c = '#test-l3';
        setting.Approval_Channel__c = approvalChannel;
        SlackAlertService.testSetting = setting;
    }

    /** An address change case (Service Flag Standard) that the "Address Change Standard" approval process accepts. */
    private static Case newAddressChange() {
        Account customer = new Account(Name = 'Slack Approval Test');
        insert customer;
        Case request = new Case(
            RecordTypeId = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get('BD360_Address_Change').getRecordTypeId(),
            Subject = 'Secret subject text', Status = 'New', Priority = 'Medium',
            AccountId = customer.Id, Service_Flag__c = 'Standard');
        insert request;
        return request;
    }

    /** Submits the case to its approval process, like ServiceRequestService does. */
    private static void submit(Id recordId) {
        Approval.ProcessSubmitRequest submitRequest = new Approval.ProcessSubmitRequest();
        submitRequest.setObjectId(recordId);
        Approval.ProcessResult result = Approval.process(submitRequest);
        System.assert(result.isSuccess(), 'test case must enter the approval process');
    }

    @IsTest
    static void pendingApprovalIsPostedToTheApprovalsChannel() {
        Case request = newAddressChange();
        submit(request.Id);
        useSetting(true, '#test-approvals');
        SlackMock slack = new SlackMock('{"ok":true}');
        Test.setMock(HttpCalloutMock.class, slack);

        Test.startTest();
        Integer posted = SlackApprovalAlertService.sendNow(new List<Id>{ request.Id });
        Test.stopTest();

        System.assertEquals(1, posted, 'one pending approval -> one post');
        String sent = slack.bodies[0];
        System.assert(sent.contains('#test-approvals'), 'approvals channel: ' + sent);
        System.assert(sent.contains('Approval needed'), sent);
        System.assert(sent.contains('Address Change request'), sent);
        System.assert(!sent.contains('Secret subject text'), 'no case subject (may hold customer data)');
        System.assert(!sent.contains('Slack Approval Test'), 'no customer name');
        Integration_Log__c log = [SELECT Success__c, Case__c, Request_Body__c FROM Integration_Log__c WHERE Service_Name__c = 'Slack'];
        System.assert(log.Success__c);
        System.assertEquals(request.Id, log.Case__c);
        System.assert(log.Request_Body__c.startsWith('Approval'), log.Request_Body__c);
    }

    @IsTest
    static void slackErrorIsLoggedNotThrown() {
        Case request = newAddressChange();
        submit(request.Id);
        useSetting(true, '#test-approvals');
        Test.setMock(HttpCalloutMock.class, new SlackMock('{"ok":false,"error":"not_in_channel"}'));

        Test.startTest();
        Integer posted = SlackApprovalAlertService.sendNow(new List<Id>{ request.Id });
        Test.stopTest();

        System.assertEquals(0, posted);
        Integration_Log__c log = [SELECT Success__c, Match_Status__c FROM Integration_Log__c WHERE Service_Name__c = 'Slack'];
        System.assert(!log.Success__c);
        System.assertEquals('not_in_channel', log.Match_Status__c);
    }

    @IsTest
    static void noPendingApprovalPostsNothing() {
        Case request = newAddressChange(); // never submitted
        useSetting(true, '#test-approvals');
        Test.setMock(HttpCalloutMock.class, new SlackMock('{"ok":true}'));

        Test.startTest();
        Integer posted = SlackApprovalAlertService.sendNow(new List<Id>{ request.Id });
        Test.stopTest();

        System.assertEquals(0, posted);
        System.assertEquals(0, [SELECT COUNT() FROM Integration_Log__c WHERE Service_Name__c = 'Slack']);
    }

    @IsTest
    static void flowEntryQueuesTheJobOnlyWhenOnWithAChannel() {
        Case request = newAddressChange();
        SlackApprovalAlertService.Request input = new SlackApprovalAlertService.Request();
        input.recordId = request.Id;
        List<SlackApprovalAlertService.Request> inputs = new List<SlackApprovalAlertService.Request>{ input };

        Test.startTest();
        useSetting(false, '#test-approvals');
        SlackApprovalAlertService.notify(inputs);
        System.assertEquals(0, Limits.getQueueableJobs(), 'Slack off: no job');

        useSetting(true, null);
        SlackApprovalAlertService.notify(inputs);
        System.assertEquals(0, Limits.getQueueableJobs(), 'no approval channel: no job');

        useSetting(true, '#test-approvals');
        SlackApprovalAlertService.notifyLater(new List<Id>());
        System.assertEquals(0, Limits.getQueueableJobs(), 'nothing submitted: no job');

        Test.setMock(HttpCalloutMock.class, new SlackMock('{"ok":true}'));
        SlackApprovalAlertService.notify(inputs);
        System.assertEquals(1, Limits.getQueueableJobs(), 'on: one background job');
        Test.stopTest();
        // the job ran at stopTest: the case was never submitted, so nothing was posted
        System.assertEquals(0, [SELECT COUNT() FROM Integration_Log__c WHERE Service_Name__c = 'Slack']);
    }

    @IsTest
    static void switchedOffSendNowDoesNothing() {
        useSetting(false, '#test-approvals');
        System.assertEquals(0, SlackApprovalAlertService.sendNow(new List<Id>{ UserInfo.getUserId() }));
    }

    @IsTest
    static void referenceNamesTheRecordWithoutCustomerData() {
        Product2 product = BD360TestData.createProduct('Nexora Savings');
        ApplicationForm application = BD360TestData.createApplication('Asha', 'Rao', 'ABCDE1234F', 'Salaried', 50000, 'Draft', product.Id);
        String applicationName = [SELECT Name FROM ApplicationForm WHERE Id = :application.Id].Name;
        System.assertEquals('Application ' + applicationName, SlackApprovalAlertService.referenceFor(application.Id));
        System.assertEquals(String.valueOf(UserInfo.getUserId()), SlackApprovalAlertService.referenceFor(UserInfo.getUserId()));
    }
}
