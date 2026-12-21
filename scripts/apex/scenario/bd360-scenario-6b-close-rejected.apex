// Scenario load step 6b: a rejected address change stays open (by design) until the agent tells the customer
// and closes it. This does that agent step for THIRU MURUGAN's rejected request.
List<Case> rejected = [SELECT Id FROM Case WHERE RecordType.DeveloperName = 'BD360_Address_Change' AND Approval_Status__c = 'Rejected'
                       AND IsClosed = false AND Account.Name = 'THIRU MURUGAN' AND CreatedDate = TODAY];
for (Case c : rejected) {
    c.Status = 'Closed';
    c.Resolution_Notes__c = 'Address change rejected: the address proof was not readable. Customer told to raise a new request with a clear document.';
}
update rejected;
System.debug('Closed rejected address changes: ' + rejected.size());
for (ApplicationForm f : [SELECT Name, Identity_Number__c, Status__c, KYC_Result__c, Risk_Rating__c, Review_Level__c, PEP_Flag__c
                          FROM ApplicationForm WHERE Name >= 'AF-00000098' ORDER BY Name]) {
    System.debug('APP ' + f.Name + ' ' + f.Identity_Number__c + ' ' + f.Status__c + ' kyc=' + f.KYC_Result__c + ' risk=' + f.Risk_Rating__c
        + ' review=' + f.Review_Level__c + ' pep=' + f.PEP_Flag__c + ' pendingApproval=' + [SELECT COUNT() FROM ProcessInstanceWorkitem WHERE ProcessInstance.TargetObjectId = :f.Id]);
}
