// BankDesk360 - BBB-13 card link check.
// Approves ONE pending Debit Card Request the same way an agent does (Approval Status = Approved).
// The flow "BD360 Case After Approval" then calls CardIssueService, which creates the IssuedCard,
// links it to the case and closes the case. Change caseNumber to use another request.
String caseNumber = '00001010';

Case request = [SELECT Id, Approval_Status__c, IsClosed FROM Case
                WHERE CaseNumber = :caseNumber AND RecordType.DeveloperName = 'BD360_Debit_Card_Request' LIMIT 1];
if (request.IsClosed || request.Approval_Status__c == 'Approved') {
    System.debug('BBB-13: ' + caseNumber + ' is already approved/closed - nothing to do.');
} else {
    request.Approval_Status__c = 'Approved';
    update request;
}

// Print the chain: case -> card -> account (customer) -> financial account -> application
Case result = [SELECT CaseNumber, Status, Approval_Status__c, Issued_Card__c, Issued_Card__r.Card_Status__c,
               Issued_Card__r.Masked_Card_Number__c, Issued_Card__r.AccountId, Issued_Card__r.FinancialAccountId,
               AccountId, Account.Name, Financial_Account__c FROM Case WHERE Id = :request.Id];
System.debug('BBB-13 RESULT ' + JSON.serialize(result));
