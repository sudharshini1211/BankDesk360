// Recreate Priya, step 2 of 3: approve her pending application through the approval process.
// Approval -> flow "BD360 Application Approved" -> CustomerSetupService (Person Account, financial account,
// Owner party, Rs 10,000 opening deposit) -> PortalUserSetupJob (portal user, first password).
ApplicationForm application = [SELECT Id, Name FROM ApplicationForm
    WHERE Id IN (SELECT ApplicationFormId FROM Applicant WHERE FirstName = 'Priya' AND LastName = 'Sharma')
    ORDER BY CreatedDate DESC LIMIT 1];
List<ProcessInstanceWorkitem> pending = [SELECT Id FROM ProcessInstanceWorkitem
    WHERE ProcessInstance.TargetObjectId = :application.Id AND ProcessInstance.Status = 'Pending'];
if (pending.isEmpty()) {
    System.debug('BD360: no pending approval for ' + application.Name + ' (KYC still running? wait and retry)');
} else {
    Approval.ProcessWorkitemRequest decision = new Approval.ProcessWorkitemRequest();
    decision.setWorkitemId(pending[0].Id);
    decision.setAction('Approve');
    decision.setComments('Recreated Priya after the 10 Dec data wipe (demo data).');
    System.debug('BD360: ' + application.Name + ' approval = ' + Approval.process(decision).getInstanceStatus());
}
