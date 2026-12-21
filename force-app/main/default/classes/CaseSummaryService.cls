/**
 * CaseSummaryService
 * Jira: BBB-52 (staff case summary: 3-5 lines incl. Service Flag and SLA status)
 *
 * The plan's fallback for the staff assistant: a rule-based summary that always works, even when
 * Agentforce / Prompt Builder is not available. It is also exposed as an Agentforce action.
 * It reads only what an agent may see: the Service Flag, never the risk rating or ID number.
 * The summary is saved in Case.AI_Case_Summary__c and shown by the "Summarize Case" quick action.
 */
public with sharing class CaseSummaryService {

    public class Request {
        @InvocableVariable(label='Case Id' required=true)
        public Id caseId;
    }

    public class Result {
        @InvocableVariable(label='Summary')
        public String summary;
    }

    @InvocableMethod(label='BD360: Summarize Case' description='Builds a 3-5 line summary of the customer and the case (Service Flag, SLA status). Read-only except saving the summary.')
    public static List<Result> summarize(List<Request> requests) {
        Set<Id> caseIds = new Set<Id>();
        for (Request request : requests) {
            caseIds.add(request.caseId);
        }

        Map<Id, Case> cases = new Map<Id, Case>([
            SELECT Id, CaseNumber, RecordType.Name, Status, Priority, Origin, Escalation_Level__c, Service_Flag__c,
                   Approval_Status__c, Description, CreatedDate, Account.Name, Account.Customer_Since__c,
                   Issued_Card__r.Masked_Card_Number__c, Disputed_Transaction__r.Description, Disputed_Transaction__r.Amount
            FROM Case WHERE Id IN :caseIds
        ]);
        Map<Id, CaseMilestone> milestoneByCase = new Map<Id, CaseMilestone>();
        for (CaseMilestone milestone : [
            SELECT CaseId, TargetDate, IsViolated, IsCompleted FROM CaseMilestone
            WHERE CaseId IN :caseIds ORDER BY TargetDate
        ]) {
            if (!milestoneByCase.containsKey(milestone.CaseId)) {
                milestoneByCase.put(milestone.CaseId, milestone);
            }
        }

        List<Result> results = new List<Result>();
        List<Case> toSave = new List<Case>();
        for (Request request : requests) {
            Case c = cases.get(request.caseId);
            Result result = new Result();
            if (c == null) {
                result.summary = 'Case not found.';
                results.add(result);
                continue;
            }
            List<String> lines = new List<String>();
            lines.add('Customer: ' + c.Account.Name + (c.Account.Customer_Since__c == null ? '' : ' (customer since ' + c.Account.Customer_Since__c.format() + ')')
                + ' - Service Flag: ' + (c.Service_Flag__c == null ? 'not set' : c.Service_Flag__c) + '.');
            lines.add('Request: ' + c.RecordType.Name + ' ' + c.CaseNumber + ' via ' + c.Origin + ', ' + c.Priority + ' priority, status ' + c.Status
                + (c.Approval_Status__c == 'Pending' ? ', waiting for approval' : '') + '.');
            if (c.Issued_Card__r != null) {
                lines.add('Card: ' + c.Issued_Card__r.Masked_Card_Number__c + '.');
            }
            if (c.Disputed_Transaction__r != null) {
                lines.add('Disputed fee: ' + c.Disputed_Transaction__r.Description + ', Rs ' + c.Disputed_Transaction__r.Amount + '.');
            }
            lines.add(slaLine(c, milestoneByCase.get(c.Id)));
            if (String.isNotBlank(c.Description)) {
                lines.add('Customer said: ' + c.Description.abbreviate(150));
            }
            result.summary = String.join(lines, '\n');
            results.add(result);
            toSave.add(new Case(Id = c.Id, AI_Case_Summary__c = result.summary));
        }
        update toSave;
        return results;
    }

    private static String slaLine(Case c, CaseMilestone milestone) {
        String level = c.Escalation_Level__c == null ? 'L1' : c.Escalation_Level__c;
        if (milestone == null) {
            return 'SLA: no timer on this case. Escalation level ' + level + '.';
        }
        if (milestone.IsCompleted) {
            return 'SLA: completed. Escalation level ' + level + '.';
        }
        if (milestone.IsViolated) {
            return 'SLA: BREACHED (was due ' + milestone.TargetDate.format('dd MMM h:mm a') + '). Escalation level ' + level + '.';
        }
        return 'SLA: due by ' + milestone.TargetDate.format('dd MMM h:mm a') + '. Escalation level ' + level + '.';
    }
}
