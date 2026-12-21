/**
 * Tests for ServiceCaseFlowAction (the Apex action of the flow BD360_Create_Service_Case). Synthetic data only.
 */
@isTest
private class ServiceCaseFlowActionTest {

    @isTest
    static void createsACaseForTheCustomer() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        ServiceCaseFlowAction.Request request = new ServiceCaseFlowAction.Request();
        request.requestType = 'Debit_Card_Request';
        request.accountId = customer.Id;        // internal user in the test: the account is used as given
        request.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        request.description = 'Card for my savings account';

        Test.startTest();
        List<ServiceCaseFlowAction.Result> results = ServiceCaseFlowAction.createCases(new List<ServiceCaseFlowAction.Request>{ request });
        Test.stopTest();

        Assert.isTrue(results[0].success, results[0].message);
        Assert.areEqual('Portal', [SELECT Origin FROM Case WHERE CaseNumber = :results[0].caseNumber].Origin);
    }

    @isTest
    static void errorsComeBackAsAMessage() {
        ServiceCaseFlowAction.Request request = new ServiceCaseFlowAction.Request();
        request.requestType = 'Not_A_Type';
        List<ServiceCaseFlowAction.Result> results = ServiceCaseFlowAction.createCases(new List<ServiceCaseFlowAction.Request>{ request });
        Assert.isFalse(results[0].success);
        Assert.isTrue(results[0].message.contains('Unknown request type'), results[0].message);
    }

    @isTest
    static void blankFlowTextBecomesNullId() {
        // An empty flow text variable arrives as '' - it must become null, not a conversion error
        Assert.isNull(ServiceCaseFlowAction.toId(''));
        Assert.isNull(ServiceCaseFlowAction.toId(null));
        Assert.areEqual(UserInfo.getUserId(), ServiceCaseFlowAction.toId(UserInfo.getUserId()));
    }
}
