/**
 * Tests for CustomerLevelService (10 Dec): level bands, review level, and the balance / level refresh that
 * flow "BD360 Transaction Balance" runs after every transaction.
 */
@isTest
private class CustomerLevelServiceTest {

    @isTest
    static void bandsFollowTheAmount() {
        Assert.areEqual('Personal', CustomerLevelService.levelFor(null), 'no amount counts as 0');
        Assert.areEqual('Personal', CustomerLevelService.levelFor(-500), 'a negative balance counts as 0');
        Assert.areEqual('Personal', CustomerLevelService.levelFor(499999.99));
        Assert.areEqual('Priority', CustomerLevelService.levelFor(500000));
        Assert.areEqual('Priority', CustomerLevelService.levelFor(9999999.99));
        Assert.areEqual('Premium', CustomerLevelService.levelFor(10000000));
        Assert.areEqual('Premium', CustomerLevelService.levelFor(900000000));
    }

    @isTest
    static void onlyPremiumPepOrUnclearKycGoToL2() {
        Assert.areEqual('L1', CustomerLevelService.reviewLevelFor('Personal', false, 'Match'));
        Assert.areEqual('L1', CustomerLevelService.reviewLevelFor('Priority', false, 'Match'));
        Assert.areEqual('L2', CustomerLevelService.reviewLevelFor('Premium', false, 'Match'));
        Assert.areEqual('L2', CustomerLevelService.reviewLevelFor('Personal', true, 'Match'), 'PEP');
        Assert.areEqual('L2', CustomerLevelService.reviewLevelFor('Personal', false, 'No Match'), 'KYC not Match');
        Assert.areEqual('L1', CustomerLevelService.reviewLevelFor('Unknown level', false, null), 'no settings row, not Premium');
        Assert.areEqual('Premium', CustomerLevelService.settingsFor('Premium').Risk_Rating__c);
        Assert.isNull(CustomerLevelService.settingsFor('Unknown level'));
    }

    @isTest
    static void depositRaisesTheLevelAndWithdrawalLowersIt() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        Id accountId = BD360TestData.getFinancialAccountId(customer.Id);
        Assert.areEqual('Personal', [SELECT Risk_Rating__c FROM Account WHERE Id = :customer.Id].Risk_Rating__c);

        Test.startTest();
        // the flow calls the service on insert; call it directly too, so the test does not depend on the flow
        FinancialAccountTransaction deposit = new FinancialAccountTransaction(FinancialAccountId = accountId, Amount = 12000000,
            TransactionDate = System.now(), DebitCreditIndicator = 'Credit', Is_Fee__c = false, Description = 'Salary bonus');
        insert deposit;
        CustomerLevelService.Request request = new CustomerLevelService.Request();
        request.financialAccountId = accountId;
        CustomerLevelService.recalculateFromFlow(new List<CustomerLevelService.Request>{ request });
        Account afterDeposit = [SELECT Risk_Rating__c, Total_Balance__c, Service_Flag__c FROM Account WHERE Id = :customer.Id];

        insert new FinancialAccountTransaction(FinancialAccountId = accountId, Amount = 11500000,
            TransactionDate = System.now(), DebitCreditIndicator = 'Debit', Is_Fee__c = false, Description = 'Transfer out');
        CustomerLevelService.recalculate(new Set<Id>{ accountId });
        Test.stopTest();

        Assert.areEqual(12005000, afterDeposit.Total_Balance__c, '5,000 opening deposit + 1.2 crore');
        Assert.areEqual('Premium', afterDeposit.Risk_Rating__c);
        Assert.areEqual('Enhanced checks', afterDeposit.Service_Flag__c, 'Premium carries Enhanced checks');

        Account afterWithdrawal = [SELECT Risk_Rating__c, Total_Balance__c FROM Account WHERE Id = :customer.Id];
        Assert.areEqual(505000, afterWithdrawal.Total_Balance__c);
        Assert.areEqual('Priority', afterWithdrawal.Risk_Rating__c, 'the level follows the balance down as well');
        Assert.areEqual(505000, [SELECT Current_Balance__c FROM FinancialAccount WHERE Id = :accountId].Current_Balance__c);
        // issue #98: the payments balance row follows every transaction too, and there is only one
        List<FinancialAccountBalance> rows = [SELECT Amount FROM FinancialAccountBalance
                                              WHERE FinancialAccountId = :accountId AND Type = :PaymentService.BALANCE_TYPE];
        Assert.areEqual(1, rows.size(), 'one Available Balance row');
        Assert.areEqual(505000, rows[0].Amount, 'Available Balance = Current Balance');
    }

    @isTest
    static void existingAvailableBalanceIsCorrectedNotDuplicated() {
        Account customer = BD360TestData.createCustomer('Ravi', 'Kumar', 'Personal');
        Id accountId = BD360TestData.getFinancialAccountId(customer.Id);
        // a stale row (e.g. typed in by hand) gets the right value on the next recalculation
        delete [SELECT Id FROM FinancialAccountBalance WHERE FinancialAccountId = :accountId];
        insert new FinancialAccountBalance(FinancialAccountId = accountId, Type = PaymentService.BALANCE_TYPE, Amount = 1);

        Test.startTest();
        CustomerLevelService.recalculate(new Set<Id>{ accountId });
        Test.stopTest();

        List<FinancialAccountBalance> rows = [SELECT Amount FROM FinancialAccountBalance WHERE FinancialAccountId = :accountId];
        Assert.areEqual(1, rows.size());
        Assert.areEqual([SELECT Current_Balance__c FROM FinancialAccount WHERE Id = :accountId].Current_Balance__c, rows[0].Amount);
    }

    @isTest
    static void emptyInputDoesNothing() {
        CustomerLevelService.recalculate(new Set<Id>());
        CustomerLevelService.recalculate(null);
        CustomerLevelService.recalculateFromFlow(new List<CustomerLevelService.Request>{ new CustomerLevelService.Request() });
        Assert.areEqual(0, [SELECT COUNT() FROM Account WHERE Total_Balance__c != null], 'nothing changed');
    }
}
