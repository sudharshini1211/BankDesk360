/**
 * Tests for CaseResolutionService (10 Dec): the "How to solve this request" guide and the final action per request type.
 */
@isTest
private class CaseResolutionServiceTest {

    private static Case feeDispute(Account customer, Decimal reversal) {
        FinancialAccountTransaction fee = BD360TestData.createFee(customer.Id);
        ServiceRequestService.RequestInput input = new ServiceRequestService.RequestInput();
        input.requestType = 'Fee_Dispute';
        input.transactionId = fee.Id;
        input.description = 'I kept the minimum balance.';
        Case created = ServiceRequestService.createRequest(input, customer.Id);
        if (reversal != null) {
            update new Case(Id = created.Id, Reversal_Amount__c = reversal);
        }
        return created;
    }

    private static String resolveError(Id caseId, String notes) {
        try {
            CaseResolutionService.resolve(caseId, notes);
            return null;
        } catch (AuraHandledException error) {
            return error.getMessage();
        }
    }

    @isTest
    static void feeWithinTheLimitIsCreditedBack() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        Case dispute = feeDispute(customer, 200);

        CaseResolutionService.Guide guide = CaseResolutionService.getGuide(dispute.Id);
        Assert.areEqual('Reverse the fee and close', guide.actionLabel);
        Assert.isTrue(guide.canResolve);
        Assert.isFalse(guide.notesRequired, 'the reversal itself is the explanation');
        Assert.isTrue(guide.steps.size() >= 4, 'steps come from Request_Type_Config__mdt');

        Test.startTest();
        String message = CaseResolutionService.resolve(dispute.Id, null);
        Test.stopTest();

        Assert.isTrue(message.contains('credited back'), message);
        FinancialAccountTransaction reversal = [SELECT Amount, DebitCreditIndicator, Description FROM FinancialAccountTransaction
                                                WHERE Description LIKE 'Fee reversal%'];
        Assert.areEqual(200, reversal.Amount);
        Assert.areEqual('Credit', reversal.DebitCreditIndicator);
        Case closed = [SELECT Status, Resolution_Notes__c FROM Case WHERE Id = :dispute.Id];
        Assert.areEqual('Closed', closed.Status);
        Assert.isTrue(closed.Resolution_Notes__c.contains('reversed'), closed.Resolution_Notes__c);
    }

    @isTest
    static void feeAboveTheLimitWaitsForTheManager() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        Case dispute = feeDispute(customer, 5000);

        CaseResolutionService.Guide guide = CaseResolutionService.getGuide(dispute.Id);
        Assert.isFalse(guide.canResolve);
        Assert.isTrue(guide.waitingFor.contains('Service Manager'), guide.waitingFor);
        Assert.isTrue(resolveError(dispute.Id, 'trying anyway').contains('Service Manager'));
        Assert.areEqual(0, [SELECT COUNT() FROM FinancialAccountTransaction WHERE Description LIKE 'Fee reversal%'], 'nothing credited');
    }

    @isTest
    static void correctFeeNeedsAnExplanation() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        Case dispute = feeDispute(customer, null);

        Assert.areEqual('Close - the fee was correct', CaseResolutionService.getGuide(dispute.Id).actionLabel);
        Assert.isTrue(resolveError(dispute.Id, '  ').contains('notes'), 'notes are required');

        Test.startTest();
        CaseResolutionService.resolve(dispute.Id, 'Balance was below Rs 1,000 for 10 days; fee is correct.');
        Test.stopTest();
        Assert.areEqual('Closed', [SELECT Status FROM Case WHERE Id = :dispute.Id].Status);
    }

    /** Disputed Amount is a formula on the disputed transaction, so change the fee transaction itself. */
    private static void setDisputedAmount(Id caseId, Decimal amount) {
        Case dispute = [SELECT Disputed_Transaction__c FROM Case WHERE Id = :caseId];
        update new FinancialAccountTransaction(Id = dispute.Disputed_Transaction__c, Amount = amount);
    }

    private static String reversalError(Id caseId, Decimal amount) {
        try {
            CaseResolutionService.requestReversal(caseId, amount, null);
            return null;
        } catch (AuraHandledException error) {
            return error.getMessage();
        }
    }

    @isTest
    static void undecidedDisputeOffersTheReversalToo() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        Case dispute = feeDispute(customer, null);
        setDisputedAmount(dispute.Id, 500);

        CaseResolutionService.Guide guide = CaseResolutionService.getGuide(dispute.Id);
        Assert.isTrue(guide.canReverse, 'reverse offered next to "the fee was correct"');
        Assert.areEqual(500, guide.suggestedAmount);
        Assert.isNotNull(guide.agentLimit);

        Test.startTest();
        String message = CaseResolutionService.requestReversal(dispute.Id, 200, null);
        Test.stopTest();

        Assert.isTrue(message.contains('credited back'), message);
        Assert.areEqual(200, [SELECT Amount FROM FinancialAccountTransaction WHERE Description LIKE 'Fee reversal%'].Amount);
        Case closed = [SELECT Status, Reversal_Amount__c FROM Case WHERE Id = :dispute.Id];
        Assert.areEqual('Closed', closed.Status);
        Assert.areEqual(200, closed.Reversal_Amount__c);
        Assert.isFalse(CaseResolutionService.getGuide(dispute.Id).canReverse, 'closed: no more choices');
    }

    @isTest
    static void reversalAboveTheLimitGoesForApproval() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        Case dispute = feeDispute(customer, null);
        setDisputedAmount(dispute.Id, 3500);

        Test.startTest();
        String message = CaseResolutionService.requestReversal(dispute.Id, 3500, null);
        Test.stopTest();

        Assert.isTrue(message.contains('approval'), message);
        Case waiting = [SELECT Status, Reversal_Amount__c, Above_Agent_Limit__c FROM Case WHERE Id = :dispute.Id];
        Assert.areEqual(3500, waiting.Reversal_Amount__c);
        Assert.isTrue(waiting.Above_Agent_Limit__c);
        Assert.areNotEqual('Closed', waiting.Status);
        Assert.areEqual(0, [SELECT COUNT() FROM FinancialAccountTransaction WHERE Description LIKE 'Fee reversal%'], 'nothing credited yet');
        CaseResolutionService.Guide guide = CaseResolutionService.getGuide(dispute.Id);
        Assert.isFalse(guide.canReverse);
        Assert.isTrue(guide.waitingFor.contains('Service Manager'), guide.waitingFor);
    }

    @isTest
    static void reversalInputIsChecked() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        Case dispute = feeDispute(customer, null);
        setDisputedAmount(dispute.Id, 500);

        Assert.isTrue(reversalError(dispute.Id, 0).contains('amount'));
        Assert.isTrue(reversalError(dispute.Id, null).contains('amount'));
        Assert.isTrue(reversalError(dispute.Id, 600).contains('disputed amount'));

        update new Case(Id = dispute.Id, Reversal_Amount__c = 100);
        Assert.isTrue(reversalError(dispute.Id, 100).contains('already'));

        Case handover = new Case(Subject = 'Chat hand-over', Status = 'New',
            RecordTypeId = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get('BD360_Chat_Handover').getRecordTypeId());
        insert handover;
        Assert.isTrue(reversalError(handover.Id, 100).contains('Only a fee dispute'));
        Assert.isTrue(reversalError(UserInfo.getUserId(), 100).contains('not found'));
        Assert.areEqual(0, [SELECT COUNT() FROM FinancialAccountTransaction WHERE Description LIKE 'Fee reversal%']);
    }

    @isTest
    static void reversalNeedsAnOpenCaseWithAnAccount() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        Case dispute = feeDispute(customer, null);
        update new Case(Id = dispute.Id, Financial_Account__c = null);
        Assert.isTrue(reversalError(dispute.Id, 100).contains('no account'));

        update new Case(Id = dispute.Id, Status = 'Closed');
        Assert.isTrue(reversalError(dispute.Id, 100).contains('closed'));
    }

    @isTest
    static void debitCardIsApprovedFromTheGuide() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        BD360TestData.createCard(customer.Id); // active card -> not automatic
        ServiceRequestService.RequestInput input = new ServiceRequestService.RequestInput();
        input.requestType = 'Debit_Card_Request';
        input.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        Case cardCase = ServiceRequestService.createRequest(input, customer.Id);
        Assert.isTrue(CaseResolutionService.getGuide(cardCase.Id).canResolve);

        Test.startTest();
        String message = CaseResolutionService.resolve(cardCase.Id, null);
        Test.stopTest();

        Assert.isTrue(message.contains('Approved'), message);
        Assert.areEqual('Approved', [SELECT Approval_Status__c FROM Case WHERE Id = :cardCase.Id].Approval_Status__c);
    }

    @isTest
    static void addressChangeOnlyThroughItsApproval() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        Case request = new Case(AccountId = customer.Id, Subject = 'Address Change', Status = 'New',
            RecordTypeId = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get('BD360_Address_Change').getRecordTypeId());
        insert request;

        CaseResolutionService.Guide guide = CaseResolutionService.getGuide(request.Id);
        Assert.isFalse(guide.canResolve);
        Assert.isTrue(guide.waitingFor.contains('approval'), guide.waitingFor);
        Assert.isNotNull(resolveError(request.Id, 'notes'));
    }

    @isTest
    static void chatHandoverUsesTheDefaultStepsAndCloses() {
        Case handover = new Case(Subject = 'Chat hand-over', Status = 'New',
            RecordTypeId = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get('BD360_Chat_Handover').getRecordTypeId());
        insert handover;

        CaseResolutionService.Guide guide = CaseResolutionService.getGuide(handover.Id);
        Assert.areEqual(5, guide.steps.size(), 'default steps');
        Assert.areEqual('Close the case', guide.actionLabel);

        Test.startTest();
        CaseResolutionService.resolve(handover.Id, 'Customer helped by phone.');
        Test.stopTest();

        Assert.isTrue(CaseResolutionService.getGuide(handover.Id).isClosed);
        Assert.isTrue(resolveError(handover.Id, 'again').contains('closed'), 'a closed case cannot be resolved twice');
        Assert.isTrue(resolveError(UserInfo.getUserId(), 'x').contains('not found'));
    }
}
