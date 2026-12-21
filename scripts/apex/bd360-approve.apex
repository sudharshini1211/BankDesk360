// BankDesk360 - approve the pending approval request for one application (demo / testing shortcut).
// In the demo you can also approve from Home -> "Items to Approve" or the application's Approval History.
// Change the application number below before running.
String applicationNumber = 'AF-00000012';   // Priya

ApplicationForm application = [SELECT Id FROM ApplicationForm WHERE Name = :applicationNumber LIMIT 1];
List<ProcessInstanceWorkitem> pending = [
    SELECT Id FROM ProcessInstanceWorkitem
    WHERE ProcessInstance.TargetObjectId = :application.Id AND ProcessInstance.Status = 'Pending'
];
if (pending.isEmpty()) {
    System.debug('BD360: no pending approval for ' + applicationNumber);
} else {
    Approval.ProcessWorkitemRequest decision = new Approval.ProcessWorkitemRequest();
    decision.setWorkitemId(pending[0].Id);
    decision.setAction('Approve');
    decision.setComments('Approved in BankDesk360 test run.');
    Approval.ProcessResult result = Approval.process(decision);
    System.debug('BD360: ' + applicationNumber + ' approval result = ' + result.getInstanceStatus());
}
