// Recreate Priya, step 3 of 3: the payments feature (PaymentService) spends from a
// FinancialAccountBalance row (Type = Available Balance). Create it equal to the opening deposit,
// so it matches FinancialAccount.Current_Balance__c (assumption A88). Safe to run twice.
Account priya = [SELECT Id FROM Account WHERE PersonEmail = 'priya.customer@nexorabank.example' AND IsPersonAccount = true
    ORDER BY CreatedDate DESC LIMIT 1];
FinancialAccountParty owner = [SELECT FinancialAccountId, FinancialAccount.Current_Balance__c FROM FinancialAccountParty
    WHERE AccountId = :priya.Id AND Role = 'Owner' LIMIT 1];
Integer existing = [SELECT COUNT() FROM FinancialAccountBalance
    WHERE FinancialAccountId = :owner.FinancialAccountId AND Type = 'Available Balance'];
if (existing == 0) {
    insert new FinancialAccountBalance(FinancialAccountId = owner.FinancialAccountId, Type = 'Available Balance',
        Amount = owner.FinancialAccount.Current_Balance__c, BalanceAsOfDate = System.now());
}
System.debug('BD360 Priya balance rows: ' + [SELECT COUNT() FROM FinancialAccountBalance WHERE FinancialAccountId = :owner.FinancialAccountId]);
