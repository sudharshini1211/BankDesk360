/**
 * CaseMilestoneService
 * User request (11 Dec): "once a case is solved the SLA time should stop, it should not breach".
 *
 * Flow "BD360 Case Closed Stop SLA" calls this when a case becomes Closed. Every milestone of the case
 * that is still open gets a Completion Date (now), so:
 *   - the SLA clock stops and the Milestone Tracker shows it as completed,
 *   - no warning / breach escalation can fire later (the entitlement process also exits on IsClosed).
 * A milestone that had really breached BEFORE the case was closed stays marked as violated (honest reporting).
 */
public with sharing class CaseMilestoneService {

    public class Request {
        @InvocableVariable(label='Case Id' required=true)
        public Id caseId;
    }

    @InvocableMethod(label='BD360: Complete Open Milestones' description='Stops the SLA clock of closed cases by completing their open milestones.')
    public static void completeFromFlow(List<Request> requests) {
        Set<Id> caseIds = new Set<Id>();
        for (Request request : requests) {
            if (request.caseId != null) {
                caseIds.add(request.caseId);
            }
        }
        completeOpenMilestones(caseIds);
    }

    /** Sets CompletionDate = now on the open milestones of these cases (closed cases only). */
    public static void completeOpenMilestones(Set<Id> caseIds) {
        if (caseIds == null || caseIds.isEmpty()) {
            return;
        }
        List<CaseMilestone> open = [
            SELECT Id FROM CaseMilestone
            WHERE CaseId IN :caseIds AND IsCompleted = false AND Case.IsClosed = true
        ];
        Datetime now = System.now();
        for (CaseMilestone milestone : open) {
            milestone.CompletionDate = now;
        }
        update open;
    }
}
