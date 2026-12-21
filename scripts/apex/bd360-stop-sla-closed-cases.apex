// One-off fix (issue #102): stop the SLA clock on cases that were closed before
// flow "BD360 Case Closed Stop SLA" existed. Safe to run again (only open milestones change).
Set<Id> closedCaseIds = new Set<Id>();
for (CaseMilestone milestone : [SELECT CaseId FROM CaseMilestone WHERE IsCompleted = false AND Case.IsClosed = true]) {
    closedCaseIds.add(milestone.CaseId);
}
CaseMilestoneService.completeOpenMilestones(closedCaseIds);
System.debug('Milestones completed on closed cases: ' + closedCaseIds.size());
