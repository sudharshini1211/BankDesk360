// Read-only: one line per customer with accounts, cards and case counts (used before/after the scenario load).
for (Account a : [SELECT Id, Name, PersonEmail, PersonBirthdate, Phone, Risk_Rating__c, Service_Flag__c, BillingCity,
                  (SELECT Id FROM Cases) FROM Account WHERE IsPersonAccount = true ORDER BY Name]) {
    String fas = '';
    for (FinancialAccountParty p : [SELECT FinancialAccount.Id, FinancialAccount.Name, FinancialAccount.Current_Balance__c, FinancialAccount.OpeningDate,
                                    FinancialAccount.Type FROM FinancialAccountParty WHERE AccountId = :a.Id]) {
        Integer tx = [SELECT COUNT() FROM FinancialAccountTransaction WHERE FinancialAccountId = :p.FinancialAccount.Id];
        fas += p.FinancialAccount.Id + '/' + p.FinancialAccount.Type + '/' + p.FinancialAccount.Current_Balance__c + '/' + p.FinancialAccount.OpeningDate + '/tx' + tx + ' ';
    }
    String cards = '';
    for (IssuedCard c : [SELECT Id, Card_Status__c, ExpiryDate FROM IssuedCard WHERE AccountId = :a.Id]) {
        cards += c.Id + '/' + c.Card_Status__c + '/' + c.ExpiryDate + ' ';
    }
    System.debug('C|' + a.Id + '|' + a.Name + '|' + a.PersonEmail + '|' + a.PersonBirthdate + '|' + a.Phone + '|' + a.Risk_Rating__c + '|' + a.BillingCity + '|cases ' + a.Cases.size() + '|FA ' + fas + '|CARD ' + cards);
}
for (AggregateResult r : [SELECT RecordType.DeveloperName t, Status s, COUNT(Id) n FROM Case GROUP BY RecordType.DeveloperName, Status]) {
    System.debug('K|' + r.get('t') + '|' + r.get('s') + '|' + r.get('n'));
}
Map<String, Integer> appCount = new Map<String, Integer>(); // ApplicationForm.Status cannot be grouped in SOQL
for (ApplicationForm f : [SELECT Status__c FROM ApplicationForm]) {
    appCount.put(f.Status__c, appCount.containsKey(f.Status__c) ? appCount.get(f.Status__c) + 1 : 1);
}
System.debug('A|' + appCount);
