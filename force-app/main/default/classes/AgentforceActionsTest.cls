/**
 * Tests for the Agentforce actions (BBB-50, BBB-51, BBB-53) and CaseSummaryService (BBB-52).
 */
@isTest
private class AgentforceActionsTest {

    private static Case newStatementRequest(Account customer) {
        ServiceRequestService.RequestInput input = new ServiceRequestService.RequestInput();
        input.requestType = 'Statement_Request';
        input.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        input.statementFrom = Date.today().addMonths(-1);
        input.statementTo = Date.today();
        input.description = 'Need it for my visa application.';
        return ServiceRequestService.createRequest(input, customer.Id);
    }

    @isTest
    static void statusAnswerListsOnlyThisCustomersRequests() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Account arjun = BD360TestData.createCustomer('Arjun', 'Mehta', 'Premium');
        Case priyasCase = newStatementRequest(priya);
        Case arjunsCase = newStatementRequest(arjun);

        Test.startTest();
        AgentRequestStatusAction.Request request = new AgentRequestStatusAction.Request();
        request.customerId = priya.PersonContactId; // the agent passes the contact in the conversation
        AgentRequestStatusAction.Result result = AgentRequestStatusAction.getStatus(new List<AgentRequestStatusAction.Request>{ request })[0];
        Test.stopTest();

        String priyaNumber = [SELECT CaseNumber FROM Case WHERE Id = :priyasCase.Id].CaseNumber;
        String arjunNumber = [SELECT CaseNumber FROM Case WHERE Id = :arjunsCase.Id].CaseNumber;
        System.assert(result.answer.contains(priyaNumber), result.answer);
        System.assert(!result.answer.contains(arjunNumber), 'Never shows another customer\'s request');
        System.assertEquals(1, result.openCount);
    }

    @isTest
    static void statusAnswerWithNoRequestsOrNoCustomer() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        AgentRequestStatusAction.Request request = new AgentRequestStatusAction.Request();
        request.customerId = priya.Id;
        AgentRequestStatusAction.Request nobody = new AgentRequestStatusAction.Request();
        nobody.customerId = null;

        Test.startTest();
        List<AgentRequestStatusAction.Result> results = AgentRequestStatusAction.getStatus(new List<AgentRequestStatusAction.Request>{ request, nobody });
        Test.stopTest();

        System.assert(results[0].answer.contains('no service requests'));
        System.assert(results[1].answer.contains('could not find'));
    }

    @isTest
    static void agentOpensARequestThroughTheSharedService() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        AgentCreateRequestAction.Request request = new AgentCreateRequestAction.Request();
        request.customerId = priya.PersonContactId;
        request.requestType = 'Debit_Card_Request';
        request.summary = 'Customer wants a debit card for travel.';

        Test.startTest();
        AgentCreateRequestAction.Result result = AgentCreateRequestAction.openRequest(new List<AgentCreateRequestAction.Request>{ request })[0];
        Test.stopTest();

        System.assertEquals(true, result.success, result.message);
        Case created = [SELECT Origin, RecordType.DeveloperName, OwnerId, AI_Case_Summary__c, Financial_Account__c FROM Case WHERE CaseNumber = :result.caseNumber];
        System.assertEquals('Agentforce', created.Origin);
        System.assertEquals('BD360_Debit_Card_Request', created.RecordType.DeveloperName);
        System.assertEquals([SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'BD360_Card_Services'].Id, created.OwnerId, 'Same routing as the portal');
        System.assertEquals(BD360TestData.getFinancialAccountId(priya.Id), created.Financial_Account__c, 'card for the customer\'s account');
        System.assert(created.AI_Case_Summary__c.contains('travel'), 'Summary attached');
    }

    @isTest
    static void agentSendsStatementRequestsToTheInstantDownload() {
        // Statements are an instant PDF download since 10 Dec: the agent opens no case and explains how to download
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        AgentCreateRequestAction.Request request = new AgentCreateRequestAction.Request();
        request.customerId = priya.PersonContactId;
        request.requestType = 'Statement_Request';
        request.summary = 'Customer needs last month\'s statement.';

        AgentCreateRequestAction.Result result = AgentCreateRequestAction.openRequest(new List<AgentCreateRequestAction.Request>{ request })[0];

        System.assertEquals(false, result.success);
        System.assertEquals(AgentCreateRequestAction.STATEMENT_MESSAGE, result.message);
        System.assert(result.message.contains('Download statement'));
        System.assertEquals(0, [SELECT COUNT() FROM Case WHERE AccountId = :priya.Id AND Origin = 'Agentforce'], 'no case opened');
    }

    @isTest
    static void agentOpensFeeDisputeOnTheLatestFee() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        FinancialAccountTransaction fee = BD360TestData.createFee(priya.Id);
        AgentCreateRequestAction.Request request = new AgentCreateRequestAction.Request();
        request.customerId = priya.Id;
        request.requestType = 'Fee_Dispute';
        request.summary = 'Customer disputes the minimum balance charge.';

        Test.startTest();
        AgentCreateRequestAction.Result result = AgentCreateRequestAction.openRequest(new List<AgentCreateRequestAction.Request>{ request })[0];
        Test.stopTest();

        System.assertEquals(true, result.success, result.message);
        System.assertEquals(fee.Id, [SELECT Disputed_Transaction__c FROM Case WHERE CaseNumber = :result.caseNumber].Disputed_Transaction__c);
    }

    @isTest
    static void agentRefusesToBlockACard() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        IssuedCard card = BD360TestData.createCard(priya.Id);
        AgentCreateRequestAction.Request request = new AgentCreateRequestAction.Request();
        request.customerId = priya.Id;
        request.requestType = 'Card_Block';
        request.summary = 'Block my card now.';

        Test.startTest();
        AgentCreateRequestAction.Result result = AgentCreateRequestAction.openRequest(new List<AgentCreateRequestAction.Request>{ request })[0];
        Test.stopTest();

        System.assertEquals(false, result.success);
        System.assert(result.message.contains('one-time code'));
        System.assertEquals('Issued', [SELECT Card_Status__c FROM IssuedCard WHERE Id = :card.Id].Card_Status__c, 'The AI never blocks a card (BBB-53)');
        System.assertEquals(0, [SELECT COUNT() FROM Case WHERE AccountId = :priya.Id]);
    }

    @isTest
    static void agentReportsAProblemPolitely() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        AgentCreateRequestAction.Request request = new AgentCreateRequestAction.Request();
        request.customerId = priya.Id;
        request.requestType = 'Fee_Dispute'; // no fee on the account
        request.summary = 'Customer disputes a fee.';

        Test.startTest();
        AgentCreateRequestAction.Result result = AgentCreateRequestAction.openRequest(new List<AgentCreateRequestAction.Request>{ request })[0];
        Test.stopTest();

        System.assertEquals(false, result.success);
        System.assert(result.message.startsWith('I could not open the request'));
    }

    @isTest
    static void caseSummaryHasFlagAndSlaButNoRiskRating() {
        Account arjun = BD360TestData.createCustomer('Arjun', 'Mehta', 'Premium');
        Case request = newStatementRequest(arjun);

        Test.startTest();
        CaseSummaryService.Request input = new CaseSummaryService.Request();
        input.caseId = request.Id;
        CaseSummaryService.Result result = CaseSummaryService.summarize(new List<CaseSummaryService.Request>{ input })[0];
        Test.stopTest();

        System.assert(result.summary.contains('Service Flag: Enhanced checks'), result.summary);
        System.assert(result.summary.contains('SLA:'), result.summary);
        System.assert(result.summary.contains('High priority'), result.summary);
        System.assert(!result.summary.contains('Private'), 'Risk rating is never shown to agents');
        Integer lineCount = result.summary.split('\n').size();
        System.assert(lineCount >= 3 && lineCount <= 6, 'Short summary: ' + lineCount + ' lines');
        System.assertEquals(result.summary, [SELECT AI_Case_Summary__c FROM Case WHERE Id = :request.Id].AI_Case_Summary__c);
    }

    @isTest
    static void summaryOfMissingCase() {
        CaseSummaryService.Request input = new CaseSummaryService.Request();
        input.caseId = '500000000000001';
        Test.startTest();
        CaseSummaryService.Result result = CaseSummaryService.summarize(new List<CaseSummaryService.Request>{ input })[0];
        Test.stopTest();
        System.assertEquals('Case not found.', result.summary);
    }
}
