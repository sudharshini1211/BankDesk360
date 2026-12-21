// Nexora Pay (plan story PAY-QR, 11 Dec): give every active financial account a Pay ID for its QR code.
// Safe to run again: accounts that already have a Pay ID keep it.
// (New accounts also get one automatically the first time the customer opens "My Nexora Pay QR".)
List<FinancialAccount> withoutPayId = [
    SELECT Id, Name FROM FinancialAccount
    WHERE Nexora_Pay_Id__c = null AND Status = 'Active'
];
NexoraPayService.assignPayIds(withoutPayId);
System.debug('Nexora Pay IDs given to ' + withoutPayId.size() + ' account(s)');
