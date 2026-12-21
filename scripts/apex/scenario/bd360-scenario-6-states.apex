// Scenario load step 6 (user request, 14 Dec): move the step-5 requests to their scenario state, the way staff would.
// Working (agent picked it up), Escalated L2 / L3 (like flow BD360_Case_Escalate on an SLA breach),
// fee reversal (below limit: reversed + closed; above limit: manager approval), statement sent, debit card rejected,
// address change approved / rejected. Notifications are paused (step 0). Run once.
Map<String, String> keyOf = new Map<String, String>{
    'avenger kumar' => 'avenger-statement-3m', 'John Smith' => 'john-address', 'Koti Naga Manohar Ganji' => 'koti-statement-6m',
    'Kumara Swamy' => 'kumara-fee', 'Meiyazhagan B' => 'meiyazhagan-statement-12m', 'Nigel Adams' => 'nigel-fee',
    'Priya Sharma' => 'priya-statement-1m', 'Rachel Adams' => 'rachel-address', 'rukmini vasanth' => 'rukmini-debit-card',
    'Sudharshini M' => 'sudharshini-statement-2m', 'THIRU MURUGAN' => 'thiru-address', 'UMA RANI' => 'uma-fee' };
Map<String, Case> made = new Map<String, Case>();
for (Case c : [SELECT Id, CaseNumber, Account.Name, RecordType.DeveloperName FROM Case
               WHERE CreatedDate = TODAY AND Account.Name IN :keyOf.keySet() AND IsClosed = false
               AND RecordType.DeveloperName IN ('BD360_Statement_Request', 'BD360_Address_Change', 'BD360_Fee_Dispute', 'BD360_Debit_Card_Request')]) {
    made.put(keyOf.get(c.Account.Name), c);
}
List<String> log = new List<String>();

Map<String, Id> queueId = new Map<String, Id>();
for (Group q : [SELECT Id, DeveloperName FROM Group WHERE Type = 'Queue' AND DeveloperName LIKE 'BD360_%']) {
    queueId.put(q.DeveloperName, q.Id);
}
List<User> agents = [SELECT Id FROM User WHERE IsActive = true AND UserRole.DeveloperName LIKE 'BD360%Agent%' LIMIT 1];
Id agentId = agents.isEmpty() ? UserInfo.getUserId() : agents[0].Id;
List<Case> moves = new List<Case>();

// Working: an agent picked it up
for (String key : new List<String>{ 'priya-statement-1m', 'sudharshini-statement-2m', 'uma-fee' }) {
    if (made.containsKey(key)) {
        moves.add(new Case(Id = made.get(key).Id, Status = 'Working', OwnerId = agentId));
    }
}
// Escalated to L2 (Team Leads) and L3 (Service Managers), like flow BD360_Case_Escalate does on an SLA breach
if (made.containsKey('meiyazhagan-statement-12m')) {
    moves.add(new Case(Id = made.get('meiyazhagan-statement-12m').Id, Status = 'Escalated', Escalation_Level__c = 'L2',
        OwnerId = queueId.get('BD360_Team_Leads')));
}
if (made.containsKey('koti-statement-6m')) {
    moves.add(new Case(Id = made.get('koti-statement-6m').Id, Status = 'Escalated', Escalation_Level__c = 'L3',
        OwnerId = queueId.get('BD360_Service_Managers')));
}
update moves;

// Fee dispute above the agent limit (Rs 1,180 > Rs 1,000): flow BD360_Fee_Reversal_Check sends it for manager approval
if (made.containsKey('nigel-fee')) {
    update new Case(Id = made.get('nigel-fee').Id, Reversal_Amount__c = 1180, Status = 'Working', OwnerId = agentId);
}
// Fee dispute below the limit: the agent reverses it and closes the case (same code as the Case page button)
if (made.containsKey('kumara-fee')) {
    update new Case(Id = made.get('kumara-fee').Id, Reversal_Amount__c = 590);
    log.add('kumara-fee: ' + CaseResolutionService.resolve(made.get('kumara-fee').Id,
        'Average balance was above the minimum in that month. Fee of Rs 590 reversed as a goodwill gesture.'));
}
// Short statement sent and closed
if (made.containsKey('avenger-statement-3m')) {
    log.add('avenger-statement: ' + CaseResolutionService.resolve(made.get('avenger-statement-3m').Id,
        'Statement for Sep - Nov 2026 shared through net banking download.'));
}
// Second debit card while one is active: rejected by the agent
if (made.containsKey('rukmini-debit-card')) {
    update new Case(Id = made.get('rukmini-debit-card').Id, Approval_Status__c = 'Rejected', Status = 'Closed',
        Resolution_Notes__c = 'Rejected: one active debit card per account. The customer can use the existing card abroad.');
}
// Address changes: one approved (address updated, case closed by the flow), one rejected, one left pending
approve(made.get('rachel-address'), 'Approve', 'Utility bill checked - new address confirmed.');
approve(made.get('thiru-address'), 'Reject', 'Address proof was not readable. Please raise the request again with a clear document.');

for (Case c : [SELECT CaseNumber, Account.Name, RecordType.DeveloperName, Status, Escalation_Level__c, Approval_Status__c,
               Priority, Owner.Name, Long_Statement__c FROM Case WHERE CreatedDate = TODAY AND AccountId != null ORDER BY CaseNumber]) {
    System.debug('CASE ' + c.CaseNumber + ' | ' + c.Account.Name + ' | ' + c.RecordType.DeveloperName + ' | ' + c.Status + ' | '
        + c.Escalation_Level__c + ' | ' + c.Approval_Status__c + ' | ' + c.Priority + ' | ' + c.Owner.Name + ' | long=' + c.Long_Statement__c);
}
for (String line : log) {
    System.debug('LOG ' + line);
}

/** Approve or reject the pending approval of one case. */
void approve(Case target, String action, String comment) {
    if (target == null) {
        return;
    }
    List<ProcessInstanceWorkitem> pending = [SELECT Id FROM ProcessInstanceWorkitem
        WHERE ProcessInstance.TargetObjectId = :target.Id AND ProcessInstance.Status = 'Pending'];
    if (pending.isEmpty()) {
        System.debug('LOG no pending approval for ' + target.CaseNumber);
        return;
    }
    Approval.ProcessWorkitemRequest decision = new Approval.ProcessWorkitemRequest();
    decision.setWorkitemId(pending[0].Id);
    decision.setAction(action);
    decision.setComments(comment);
    System.debug('LOG ' + target.CaseNumber + ' ' + action + ': ' + Approval.process(decision).getInstanceStatus());
}
