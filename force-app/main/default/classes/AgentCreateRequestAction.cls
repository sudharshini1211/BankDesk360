/**
 * AgentCreateRequestAction
 * Jira: BBB-51 (agent opens a case when it cannot help), BBB-53 (guardrails)
 *
 * An Agentforce action that opens a request through the SAME ServiceRequestService the portal uses,
 * so the case gets the same record type, queue, priority and SLA (entitlement). Origin = Agentforce.
 * The agent's short summary of the conversation is attached to the case.
 *
 * Guardrails (explain in reviews):
 *   - Card block and address change need the customer's one-time code, so the agent REFUSES them and
 *     sends the customer to the portal form. The AI never blocks a card, approves or reverses anything.
 *   - Only the customer in the conversation can be used; all ownership checks in ServiceRequestService apply.
 */
public without sharing class AgentCreateRequestAction {

    private static final Set<String> AGENT_ALLOWED_TYPES = new Set<String>{ 'Debit_Card_Request', 'Fee_Dispute' };

    // Statements are no longer a case (10 Dec): the customer downloads a password-protected PDF at once in Net Banking.
    @TestVisible static final String STATEMENT_MESSAGE = 'You can download your statement yourself, straight away: in Nexora Net Banking '
        + 'open Service Requests, choose "Download statement", pick the account and the dates (up to 12 months). '
        + 'The PDF opens with your birth year followed by the last 4 digits of your registered mobile number, for example 19960001.';

    public class Request {
        @InvocableVariable(label='Customer Id (Contact or Account)' required=true)
        public Id customerId;
        @InvocableVariable(label='Request type' description='Debit_Card_Request or Fee_Dispute. (Statement_Request only returns how to download the statement.)' required=true)
        public String requestType;
        @InvocableVariable(label='Conversation summary' description='2-3 sentences: what the customer needs.' required=true)
        public String summary;
    }

    public class Result {
        @InvocableVariable(label='Success')
        public Boolean success;
        @InvocableVariable(label='Message for the customer')
        public String message;
        @InvocableVariable(label='Case number')
        public String caseNumber;
    }

    @InvocableMethod(label='BD360: Open a Service Request' description='Opens a debit card or fee dispute request for the customer through the shared case service. Cannot block cards or change addresses.')
    public static List<Result> openRequest(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            results.add(openOne(request));
        }
        return results;
    }

    private static Result openOne(Request request) {
        Result result = new Result();
        result.success = false;

        if (request.requestType == 'Statement_Request') {
            result.message = STATEMENT_MESSAGE; // no case: the statement is an instant download
            return result;
        }
        if (!AGENT_ALLOWED_TYPES.contains(request.requestType)) {
            result.message = 'For your security, blocking a card or changing your address needs a one-time code. '
                + 'Please use "Service requests" in the Nexora Bank portal for this.';
            return result;
        }
        Id accountId = AgentRequestStatusAction.toAccountId(request.customerId);
        try {
            ServiceRequestService.RequestInput input = new ServiceRequestService.RequestInput();
            input.requestType = request.requestType;
            input.origin = 'Agentforce';
            input.description = 'Opened by the Nexora Bank assistant. ' + request.summary;

            List<Id> accounts = new List<Id>(ServiceRequestService.getFinancialAccountIds(accountId));
            if (request.requestType == 'Debit_Card_Request') {
                input.financialAccountId = accounts.isEmpty() ? null : accounts[0];
            }
            if (request.requestType == 'Fee_Dispute') {
                // The most recent fee on the customer's accounts
                List<FinancialAccountTransaction> fees = [
                    SELECT Id FROM FinancialAccountTransaction
                    WHERE Is_Fee__c = true AND FinancialAccountId IN :accounts
                    ORDER BY TransactionDate DESC LIMIT 1
                ];
                input.transactionId = fees.isEmpty() ? null : fees[0].Id;
            }

            Case created = ServiceRequestService.createRequest(input, accountId);
            update new Case(Id = created.Id, AI_Case_Summary__c = request.summary);
            result.success = true;
            result.caseNumber = created.CaseNumber;
            result.message = 'I have opened request ' + created.CaseNumber + ' for you. Our team will pick it up, and you can follow it under "My requests".';
        } catch (Exception error) {
            result.message = 'I could not open the request: ' + error.getMessage();
        }
        return result;
    }
}