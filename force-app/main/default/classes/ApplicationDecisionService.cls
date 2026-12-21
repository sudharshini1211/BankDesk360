/**
 * ApplicationDecisionService
 * Jira: BBB-31 (approve, reject or request documents - "a reject requires a comment")
 *
 * Standard approvals have Approve and Reject buttons but cannot force a comment and have no
 * "Request Documents" outcome. The approver uses the quick action "Reject / Request Documents"
 * (screen flow BD360_Application_Decision), which requires a comment and calls this class.
 *
 * What it does for each request:
 *   1. Refuses if the comment is empty.
 *   2. Closes the pending approval request with "Reject" and the comment (kept in Approval History).
 *   3. Sets Status = Rejected or Documents Requested and saves the comment on the application.
 * For Documents Requested the officer adds the documents and submits again (KYC and rating run again).
 */
public with sharing class ApplicationDecisionService {

    public static final String REJECT = 'Reject';
    public static final String REQUEST_DOCUMENTS = 'Request Documents';

    public class Request {
        @InvocableVariable(label='Application Form Id' required=true)
        public Id applicationId;
        @InvocableVariable(label='Decision (Reject or Request Documents)' required=true)
        public String decision;
        @InvocableVariable(label='Comment' required=true)
        public String comment;
    }

    public class Result {
        @InvocableVariable(label='Success')
        public Boolean success;
        @InvocableVariable(label='Message')
        public String message;
    }

    @InvocableMethod(label='BD360: Reject or Request Documents' description='Closes the approval with a comment and sets the application status.')
    public static List<Result> decide(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            results.add(decideOne(request));
        }
        return results;
    }

    private static Result decideOne(Request request) {
        Result result = new Result();
        result.success = false;

        if (String.isBlank(request.comment)) {
            result.message = 'A comment is required.';
            return result;
        }
        if (request.decision != REJECT && request.decision != REQUEST_DOCUMENTS) {
            result.message = 'Unknown decision: ' + request.decision;
            return result;
        }

        try {
            // Close the open approval request, if there is one, so it leaves the approver's queue
            List<ProcessInstanceWorkitem> pending = [
                SELECT Id FROM ProcessInstanceWorkitem
                WHERE ProcessInstance.TargetObjectId = :request.applicationId
                AND ProcessInstance.Status = 'Pending'
                LIMIT 1
            ];
            if (!pending.isEmpty()) {
                Approval.ProcessWorkitemRequest closeRequest = new Approval.ProcessWorkitemRequest();
                closeRequest.setWorkitemId(pending[0].Id);
                closeRequest.setAction('Reject');
                closeRequest.setComments(request.decision + ': ' + request.comment);
                Approval.process(closeRequest);
            }

            ApplicationForm application = new ApplicationForm(Id = request.applicationId);
            application.Status__c = request.decision == REJECT ? 'Rejected' : 'Documents Requested';
            application.Decision_Comment__c = request.comment;
            update application;

            result.success = true;
            result.message = 'Application updated: ' + application.Status__c + '.';
        } catch (Exception error) {
            result.message = 'Could not save the decision: ' + error.getMessage();
        }
        return result;
    }
}
