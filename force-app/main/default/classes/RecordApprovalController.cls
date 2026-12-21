/**
 * RecordApprovalController
 * Backs the LWC "nexoraApprovalPanel" (user request 11 Dec): approve or reject a pending approval request
 * straight from the record page (Case today; works for any object with an approval process).
 *
 * Who may act (the same people Salesforce lets approve):
 *   - the assigned approver (a user), or
 *   - a member of the assigned approver queue (e.g. BD360 Team Leads), or
 *   - a user with "Modify All Data" (administrator).
 * The decision itself goes through the standard Approval.process, so the approval process's own
 * final actions (field updates, emails) run exactly as with the standard Approve / Reject page.
 */
public with sharing class RecordApprovalController {

    /** What the panel shows about the pending approval. */
    public class PendingApproval {
        @AuraEnabled public Id workitemId;
        @AuraEnabled public String processName;
        @AuraEnabled public String approverName;   // user or queue the request is waiting with
        @AuraEnabled public String submittedBy;
        @AuraEnabled public Datetime submittedOn;
        @AuraEnabled public Boolean canAct;        // true = show Approve / Reject
    }

    /**
     * The pending approval request of a record, or null when nothing is waiting.
     * Not cacheable: the panel must always show the current state after a decision.
     */
    @AuraEnabled
    public static PendingApproval getPendingApproval(Id recordId) {
        ProcessInstanceWorkitem item = findWorkitem(recordId);
        if (item == null) {
            return null;
        }
        PendingApproval result = new PendingApproval();
        result.workitemId = item.Id;
        result.processName = item.ProcessInstance.ProcessDefinition.Name;
        result.approverName = nameOf(item.ActorId);
        result.submittedBy = item.ProcessInstance.SubmittedBy.Name;
        result.submittedOn = item.ProcessInstance.CreatedDate;
        result.canAct = canAct(item.ActorId);
        return result;
    }

    /**
     * Approve or reject the pending request of a record.
     * @param action   'Approve' or 'Reject'
     * @param comments the approver's comment (required when rejecting)
     */
    @AuraEnabled
    public static void decide(Id recordId, String action, String comments) {
        if (action != 'Approve' && action != 'Reject') {
            throw problem('Choose Approve or Reject.');
        }
        if (action == 'Reject' && String.isBlank(comments)) {
            throw problem('Please add a comment that explains the rejection.');
        }
        ProcessInstanceWorkitem item = findWorkitem(recordId);
        if (item == null) {
            throw problem('This request is no longer waiting for approval. Refresh the page.');
        }
        if (!canAct(item.ActorId)) {
            throw problem('You are not an approver for this request.');
        }

        Approval.ProcessWorkitemRequest decision = new Approval.ProcessWorkitemRequest();
        decision.setWorkitemId(item.Id);
        decision.setAction(action);
        decision.setComments(String.isBlank(comments) ? null : comments.trim());
        Approval.ProcessResult result = Approval.process(decision, false);
        if (!result.isSuccess()) {
            String message = result.getErrors().isEmpty() ? 'The decision could not be saved.' : result.getErrors()[0].getMessage();
            throw problem(message);
        }
    }

    // ---------------------------------------------------------------- helpers

    /** An error the panel can show (setMessage keeps the text readable in Apex tests too). */
    private static AuraHandledException problem(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }

    /** Name of the approver: a queue (Group) or a user. */
    private static String nameOf(Id actorId) {
        if (actorId == null) {
            return null;
        }
        if (actorId.getSObjectType() == Group.SObjectType) {
            return [SELECT Name FROM Group WHERE Id = :actorId].Name;
        }
        List<User> users = [SELECT Name FROM User WHERE Id = :actorId];
        return users.isEmpty() ? null : users[0].Name;
    }

    /** The open approval work item of the record (one approval step at a time in BankDesk360). */
    private static ProcessInstanceWorkitem findWorkitem(Id recordId) {
        if (recordId == null) {
            return null;
        }
        List<ProcessInstanceWorkitem> items = [
            SELECT Id, ActorId, ProcessInstance.ProcessDefinition.Name,
                   ProcessInstance.SubmittedBy.Name, ProcessInstance.CreatedDate
            FROM ProcessInstanceWorkitem
            WHERE ProcessInstance.TargetObjectId = :recordId AND ProcessInstance.Status = 'Pending'
            ORDER BY CreatedDate DESC
            LIMIT 1
        ];
        return items.isEmpty() ? null : items[0];
    }

    /** True when the running user may approve a work item assigned to this actor (user or queue). */
    @TestVisible
    private static Boolean canAct(Id actorId) {
        Id me = UserInfo.getUserId();
        if (actorId == me) {
            return true;
        }
        if (actorId != null && actorId.getSObjectType() == Group.SObjectType
            && [SELECT COUNT() FROM GroupMember WHERE GroupId = :actorId AND UserOrGroupId = :me] > 0) {
            return true;
        }
        return hasModifyAllData(me);
    }

    /** Administrators can approve any request (the profile counts too: it is a permission set behind the scenes). */
    private static Boolean hasModifyAllData(Id userId) {
        return [SELECT COUNT() FROM PermissionSetAssignment
                WHERE AssigneeId = :userId AND PermissionSet.PermissionsModifyAllData = true] > 0;
    }
}
