/**
 * Tests for SlackAlertService: staff alerts per escalation level, switch off, errors, no customer data.
 */
@IsTest
private class SlackAlertServiceTest {

    /** Fake Slack: answers with the given status and body, and remembers the last request body. */
    private class SlackMock implements HttpCalloutMock {
        Integer status;
        String body;
        String lastRequestBody;
        String lastEndpoint;
        List<String> bodies = new List<String>();
        SlackMock(Integer status, String body) {
            this.status = status;
            this.body = body;
        }
        public HttpResponse respond(HttpRequest request) {
            lastRequestBody = request.getBody();
            bodies.add(lastRequestBody);
            lastEndpoint = request.getEndpoint();
            HttpResponse response = new HttpResponse();
            response.setStatusCode(status);
            response.setBody(body);
            return response;
        }
    }

    /** A callout that fails like a timeout. */
    private class TimeoutMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest request) {
            throw new CalloutException('Read timed out');
        }
    }

    private static void useSetting(Boolean enabled) {
        Slack_Setting__mdt setting = new Slack_Setting__mdt();
        setting.Enabled__c = enabled;
        setting.Named_Credential__c = 'BD360_Slack';
        setting.L1_Channel__c = '#test-l1';
        setting.L2_Channel__c = '#test-l2';
        setting.L3_Channel__c = '#test-l3';
        SlackAlertService.testSetting = setting;
    }

    private static Case newCase(String recordTypeName, String level) {
        Account customer = new Account(Name = 'Slack Test Customer');
        insert customer;
        Case request = new Case(Subject = 'Secret subject text', Status = 'New', Priority = 'High',
            AccountId = customer.Id, Escalation_Level__c = level);
        if (recordTypeName != null) {
            request.RecordTypeId = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get(recordTypeName).getRecordTypeId();
        }
        insert request;
        return request;
    }

    private static List<SlackAlertService.Result> run(Id caseId) {
        return SlackAlertService.sendNow(new List<Id>{ caseId });
    }

    @IsTest
    static void l3AlertGoesToManagersChannelWithoutCustomerData() {
        useSetting(true);
        Case request = newCase('BD360_Card_Block', 'L3');
        SlackMock slack = new SlackMock(200, '{"ok":true,"channel":"C1"}');
        Test.setMock(HttpCalloutMock.class, slack);

        Test.startTest();
        SlackAlertService.Result result = run(request.Id)[0];
        Test.stopTest();

        System.assert(result.success, result.message);
        System.assert(slack.lastEndpoint.endsWith('/chat.postMessage'), slack.lastEndpoint);
        System.assert(slack.lastRequestBody.contains('#test-l3'), 'L3 goes to the managers channel');
        System.assert(slack.lastRequestBody.contains('SLA breached'), slack.lastRequestBody);
        System.assert(!slack.lastRequestBody.contains('Slack Test Customer'), 'No customer name in Slack');
        System.assert(!slack.lastRequestBody.contains('Secret subject'), 'No subject text in Slack');
        // (The case flow's own async alert may add rows too, so read the successful one)
        Integration_Log__c log = [SELECT Service_Name__c, Success__c, Status_Code__c, Case__c FROM Integration_Log__c WHERE Success__c = true LIMIT 1];
        System.assertEquals('Slack', log.Service_Name__c);
        System.assert(log.Success__c);
        System.assertEquals(request.Id, log.Case__c);
    }

    @IsTest
    static void l1AndL2UseTheirOwnChannels() {
        useSetting(true);
        Case newRequest = newCase('BD360_Fee_Dispute', null);
        Case warned = newCase('BD360_Address_Change', 'L2');
        SlackMock slack = new SlackMock(200, '{"ok":true}');
        Test.setMock(HttpCalloutMock.class, slack);
        Test.startTest();
        SlackAlertService.sendNow(new List<Id>{ newRequest.Id, warned.Id });
        Test.stopTest();
        System.assert(slack.bodies[0].contains('#test-l1') && slack.bodies[0].contains('New request'), slack.bodies[0]);
        System.assert(slack.bodies[1].contains('#test-l2') && slack.bodies[1].contains('SLA warning'), slack.bodies[1]);
    }

    @IsTest
    static void flowEntryQueuesTheJobOnlyWhenOn() {
        Case request = newCase('BD360_Card_Block', 'L1');
        SlackMock slack = new SlackMock(200, '{"ok":true}');
        Test.setMock(HttpCalloutMock.class, slack);
        SlackAlertService.Request input = new SlackAlertService.Request();
        input.caseId = request.Id;
        Test.startTest();
        useSetting(false);
        SlackAlertService.send(new List<SlackAlertService.Request>{ input });
        Integer jobsWhenOff = Limits.getQueueableJobs();
        useSetting(true);
        SlackAlertService.send(new List<SlackAlertService.Request>{ input, new SlackAlertService.Request() });
        Integer jobsWhenOn = Limits.getQueueableJobs();
        Test.stopTest();
        System.assertEquals(0, jobsWhenOff, 'Switched off: no job');
        System.assertEquals(1, jobsWhenOn, 'Switched on: one job for the batch');
        System.assert(slack.lastRequestBody != null && slack.lastRequestBody.contains('#test-l1'), 'The job posted the alert');
    }

    @IsTest
    static void slackErrorIsLoggedNotThrown() {
        useSetting(true);
        Case request = newCase('BD360_Card_Block', 'L2');
        Test.setMock(HttpCalloutMock.class, new SlackMock(200, '{"ok":false,"error":"channel_not_found"}'));
        Test.startTest();
        SlackAlertService.Result result = run(request.Id)[0];
        Test.stopTest();
        System.assert(!result.success);
        System.assert(result.message.contains('channel_not_found'), result.message);
        Integration_Log__c log = [SELECT Success__c, Match_Status__c, Error_Message__c FROM Integration_Log__c WHERE Case__c = :request.Id LIMIT 1];
        System.assert(!log.Success__c);
        System.assertEquals('channel_not_found', log.Match_Status__c);
    }

    @IsTest
    static void timeoutAndNonJsonAnswerAreHandled() {
        useSetting(true);
        Case request = newCase('BD360_Card_Block', 'L1');
        Test.setMock(HttpCalloutMock.class, new TimeoutMock());
        Test.startTest();
        SlackAlertService.Result result = run(request.Id)[0];
        Test.stopTest();
        System.assert(!result.success);
        System.assert(result.message.contains('timed out'), result.message);
        System.assertEquals('Answer was not JSON.', SlackAlertService.readAnswer('<html>').error);
    }

    @IsTest
    static void nothingSentWhenOffNotBd360OrMissingChannel() {
        Test.setMock(HttpCalloutMock.class, new SlackMock(200, '{"ok":true}'));
        Case plainCase = newCase(null, 'L1');
        Case bd360Case = newCase('BD360_Card_Block', 'L1');
        Test.startTest();
        useSetting(false);
        System.assert(run(bd360Case.Id)[0].message.contains('switched off'));
        useSetting(true);
        System.assert(run(plainCase.Id)[0].message.contains('Not a BankDesk360'));
        System.assertEquals('Case not found.', run(Id.valueOf('500000000000000AAA'))[0].message);
        SlackAlertService.testSetting.L1_Channel__c = null;
        SlackAlertService.Result noChannel = run(bd360Case.Id)[0];
        Test.stopTest();
        System.assert(noChannel.message.contains('no channel'), noChannel.message);
        System.assertEquals(0, [SELECT COUNT() FROM Integration_Log__c WHERE Case__c = :plainCase.Id], 'Non-BankDesk360 cases are never logged');
    }

    @IsTest
    static void logRowIsKeptWhenTheCaseLinkIsRefused() {
        // A deleted case makes the case link fail, like a case the running user cannot see (issue #115)
        Case request = newCase('BD360_Card_Block', 'L3');
        Id goneCaseId = request.Id;
        delete request;
        Integration_Log__c log = IntegrationLogger.newLog('Slack', 'Slack chat.postMessage', 'POST', 'Case: 00009999');
        log.Case__c = goneCaseId;
        Test.startTest();
        SlackAlertService.saveLogs(new List<Integration_Log__c>{ log });
        Test.stopTest();
        List<Integration_Log__c> saved = [SELECT Case__c, Request_Body__c FROM Integration_Log__c WHERE Service_Name__c = 'Slack'];
        System.assertEquals(1, saved.size(), 'the row is saved again without the case link');
        System.assertEquals(null, saved[0].Case__c);
        System.assert(saved[0].Request_Body__c.contains('00009999'), 'case number still in the log');
    }

    @IsTest
    static void statusChangeAndClosedGoToTheLevelChannel() {
        Case working = newCase('BD360_Statement_Request', null);
        Case closed = newCase('BD360_Card_Block', 'L2');
        update new List<Case>{ new Case(Id = working.Id, Status = 'Working'), new Case(Id = closed.Id, Status = 'Closed') };
        useSetting(true); // after the saves, so the flow queues no extra jobs in this test
        SlackMock slack = new SlackMock(200, '{"ok":true}');
        Test.setMock(HttpCalloutMock.class, slack);

        List<SlackAlertService.Request> alerts = new List<SlackAlertService.Request>();
        for (Case request : new List<Case>{ working, closed }) {
            SlackAlertService.Request alert = new SlackAlertService.Request();
            alert.caseId = request.Id;
            alert.alertType = SlackAlertService.TYPE_STATUS;
            alert.previousStatus = 'New';
            alerts.add(alert);
        }
        Test.startTest();
        List<SlackAlertService.Result> results = SlackAlertService.sendAlerts(alerts);
        Test.stopTest();

        System.assert(results[0].success && results[1].success);
        String workingPost = slack.bodies[0];
        System.assert(workingPost.contains('Status changed') && workingPost.contains('Working (was New)'), workingPost);
        System.assert(workingPost.contains('#test-l1'), 'level L1 channel: ' + workingPost);
        String closedPost = slack.bodies[1];
        System.assert(closedPost.contains('Closed') && closedPost.contains('#test-l2'), 'closed L2 case -> L2 channel: ' + closedPost);
        System.assert(!closedPost.contains('Secret subject text'), 'no case subject');
        Integration_Log__c log = [SELECT Request_Body__c FROM Integration_Log__c WHERE Case__c = :closed.Id LIMIT 1];
        System.assert(log.Request_Body__c.startsWith('Status: New -> Closed'), log.Request_Body__c);
    }
}
