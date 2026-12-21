// Scenario load step 3 (user request, 14 Dec): debit cards.
//  - Every customer with a bank account and no active card gets one (masked number only, issued Dec 2024).
//  - Keerthana keeps NO card on purpose: her "Debit Card Request" in step 5 is approved automatically.
//  - Rachel Adams' card expires within 30 days (card-expiry reminder scenario, E16).
// Safe to run twice: customers who already have an Issued card are skipped.
Set<String> noCard = new Set<String>{ 'Keerthana Ananthanarayanan' };
String expiringSoon = 'Rachel Adams';

Set<Id> hasCard = new Set<Id>();
for (IssuedCard card : [SELECT AccountId FROM IssuedCard WHERE Card_Status__c = 'Issued']) {
    hasCard.add(card.AccountId);
}
List<IssuedCard> cards = new List<IssuedCard>();
Integer n = 0;
for (FinancialAccountParty owner : [SELECT AccountId, Account.Name, FinancialAccountId FROM FinancialAccountParty
                                    WHERE Account.IsPersonAccount = true AND Role = 'Owner' ORDER BY Account.Name]) {
    if (hasCard.contains(owner.AccountId) || noCard.contains(owner.Account.Name)) {
        continue;
    }
    n++;
    Boolean soon = owner.Account.Name == expiringSoon;
    cards.add(new IssuedCard(AccountId = owner.AccountId, FinancialAccountId = owner.FinancialAccountId,
        Card_Status__c = 'Issued', NameOnCard = owner.Account.Name.left(80),
        Masked_Card_Number__c = 'XXXX XXXX XXXX ' + String.valueOf(4100 + n * 137).right(4),
        IssueDate = Date.newInstance(2024, 12, 5),
        ExpiryDate = soon ? Date.today().addDays(25) : Date.newInstance(2029, 12, 31)));
    hasCard.add(owner.AccountId);
}
insert cards;
System.debug('Cards issued: ' + cards.size());
