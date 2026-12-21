// Tara approval test, step 2 of 3: approve Kavya Menon's application (creates the Premium customer,
// financial account, Rs 1.5 crore opening deposit and Available Balance). Then run bd360-tara-3-address-case.apex.
ApplicationForm application = [SELECT Id, Name, Status__c, Risk_Rating__c, Review_Level__c, KYC_Result__c FROM ApplicationForm
    WHERE Id IN (SELECT ApplicationFormId FROM Applicant WHERE FirstName = 'Kavya' AND LastName = 'Menon')
    ORDER BY CreatedDate DESC LIMIT 1];
System.debug('BD360: ' + application.Name + ' status=' + application.Status__c + ' level=' + application.Risk_Rating__c
    + ' review=' + application.Review_Level__c + ' kyc=' + application.KYC_Result__c);
List<ProcessInstanceWorkitem> pending = [SELECT Id FROM ProcessInstanceWorkitem
    WHERE ProcessInstance.TargetObjectId = :application.Id AND ProcessInstance.Status = 'Pending'];
if (pending.isEmpty()) {
    System.debug('BD360: no pending approval for ' + application.Name + ' (KYC still running? wait and retry)');
} else {
    Approval.ProcessWorkitemRequest decision = new Approval.ProcessWorkitemRequest();
    decision.setWorkitemId(pending[0].Id);
    decision.setAction('Approve');
    decision.setComments('Test customer for the Team Lead approval test (demo data).');
    System.debug('BD360: ' + application.Name + ' approval = ' + Approval.process(decision).getInstanceStatus());
}
