/**
 * AgentRequestStatusAction
 * Jira: BBB-50 (request status answers), BBB-53 (guardrails: read-only, own data only)
 *
 * An Agentforce action: "Where is my request?". The agent passes the customer it is talking to
 * (the Contact or Account Id from the conversation context) and gets back a short answer with each
 * open request's number, type, status and due time. It only ever reads that one customer's cases,
 * and it cannot change anything.
 */
public without sharing class AgentRequestStatusAction {

    public class Request {
        @InvocableVariable(label='Customer Id (Contact or Account)' description='The customer in this conversation.' required=true)
        public Id customerId;
    }

    public class Result {
        @InvocableVariable(label='Answer' description='A short, customer-friendly list of the customer\'s requests.')
        public String answer;
        @InvocableVariable(label='Open request count')
        public Integer openCount;
    }

    @InvocableMethod(label='BD360: Get My Request Status' description='Returns the status and due time of the customer\'s own service requests. Read-only.')
    public static List<Result> getStatus(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            results.add(answerFor(toAccountId(request.customerId)));
        }
        return results;
    }

    private static Result answerFor(Id accountId) {
        Result result = new Result();
        result.openCount = 0;
        if (accountId == null) {
            result.answer = 'I could not find your customer record, so I cannot look up your requests.';
            return result;
        }
        List<ServiceRequestService.RequestRow> rows = ServiceRequestService.getMyRequests(accountId);
        if (rows.isEmpty()) {
            result.answer = 'You have no service requests with Nexora Bank.';
            return result;
        }
        List<String> lines = new List<String>();
        for (ServiceRequestService.RequestRow row : rows) {
            if (row.status == 'Closed') {
                lines.add(row.caseNumber + ' (' + row.requestType + '): completed.');
                continue;
            }
            result.openCount++;
            String due = row.dueBy == null ? '' : ' Due by ' + row.dueBy.format('dd MMM, h:mm a') + '.';
            lines.add(row.caseNumber + ' (' + row.requestType + '): ' + row.status + '.' + due + (row.overdue ? ' It is overdue and has been escalated.' : ''));
            if (lines.size() == 5) {
                break;
            }
        }
        result.answer = 'Here are your latest requests:\n' + String.join(lines, '\n');
        return result;
    }

    /** Accepts a Contact Id (person account contact) or an Account Id. */
    public static Id toAccountId(Id customerId) {
        if (customerId == null) {
            return null;
        }
        if (customerId.getSobjectType() == Contact.SObjectType) {
            List<Contact> contacts = [SELECT AccountId FROM Contact WHERE Id = :customerId];
            return contacts.isEmpty() ? null : contacts[0].AccountId;
        }
        return customerId.getSobjectType() == Account.SObjectType ? customerId : null;
    }
}