// BankDesk360 - Batch 4 data (run once after the Batch 4 deploy).
// 1. A "Nexora Bank Service Desk" account that holds the five entitlements (one per request type, BBB-54).
// 2. One entitlement per entitlement process, named exactly as Request_Type_Config__mdt expects.
// 3. A minimum-balance fee on Priya's account so the fee dispute can be demoed (BBB-45).
Account serviceDesk;
List<Account> desks = [SELECT Id FROM Account WHERE Name = 'Nexora Bank Service Desk' LIMIT 1];
if (desks.isEmpty()) {
    serviceDesk = new Account(Name = 'Nexora Bank Service Desk');
    insert serviceDesk;
} else {
    serviceDesk = desks[0];
}

Set<String> existing = new Set<String>();
for (Entitlement e : [SELECT Name FROM Entitlement WHERE AccountId = :serviceDesk.Id]) {
    existing.add(e.Name);
}
List<Entitlement> entitlements = new List<Entitlement>();
for (SlaProcess process : [SELECT Id, Name FROM SlaProcess WHERE Name LIKE 'BD360 %' AND IsActive = true AND IsVersionDefault = true]) {
    if (!existing.contains(process.Name)) {
        entitlements.add(new Entitlement(Name = process.Name, AccountId = serviceDesk.Id, SlaProcessId = process.Id, StartDate = Date.today()));
    }
}
insert entitlements;

List<FinancialAccountParty> priyaAccounts = [SELECT FinancialAccountId FROM FinancialAccountParty WHERE Account.Name = 'Priya Sharma' LIMIT 1];
if (!priyaAccounts.isEmpty() && [SELECT COUNT() FROM FinancialAccountTransaction WHERE FinancialAccountId = :priyaAccounts[0].FinancialAccountId AND Is_Fee__c = true] == 0) {
    insert new FinancialAccountTransaction(FinancialAccountId = priyaAccounts[0].FinancialAccountId, Amount = 200,
        TransactionDate = System.now().addDays(-3), DebitCreditIndicator = 'Debit', Is_Fee__c = true,
        Description = 'Minimum balance charge');
}
System.debug('BD360 batch 4 data: ' + entitlements.size() + ' entitlement(s) created.');
