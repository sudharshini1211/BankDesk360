/**
 * ServiceCaseFlowAction
 * The Apex action used by the flow BD360_Create_Service_Case (Nexora design rules: service requests from the portal
 * go through that shared flow, never straight from LWC Apex).
 *
 * It only translates the flow's inputs into ServiceRequestService.RequestInput and calls the existing shared
 * case logic (record type, queue, priority, entitlement, OTP check for card block / address change).
 * Errors are returned as a message (success = false) so the flow never shows a technical fault to a customer.
 */
public with sharing class ServiceCaseFlowAction {

    // Id inputs are Text in the flow: an empty flow text arrives as '' which cannot be cast to Id,
    // so they are Strings here and converted with toId() below.
    public class Request {
        @InvocableVariable(label='Request type' description='Card_Block, Fee_Dispute, Address_Change, Statement_Request or Debit_Card_Request' required=true)
        public String requestType;
        @InvocableVariable(label='Customer account Id (portal users always use their own account)')
        public String accountId;
        @InvocableVariable(label='Card Id')
        public String cardId;
        @InvocableVariable(label='Financial account Id')
        public String financialAccountId;
        @InvocableVariable(label='Fee transaction Id')
        public String transactionId;
        @InvocableVariable(label='Description')
        public String description;
        @InvocableVariable(label='Verified one-time code record Id')
        public String otpId;
        @InvocableVariable(label='Street')
        public String street;
        @InvocableVariable(label='City')
        public String city;
        @InvocableVariable(label='State')
        public String state;
        @InvocableVariable(label='PIN code')
        public String postalCode;
        @InvocableVariable(label='Statement from')
        public Date statementFrom;
        @InvocableVariable(label='Statement to')
        public Date statementTo;
    }

    public class Result {
        @InvocableVariable(label='Success')
        public Boolean success = false;
        @InvocableVariable(label='Case number')
        public String caseNumber;
        @InvocableVariable(label='Message')
        public String message;
    }

    @InvocableMethod(label='BD360: Create Service Case' description='Creates a portal service request through the shared case service (OTP checked for card block and address change).')
    public static List<Result> createCases(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            results.add(createOne(request));
        }
        return results;
    }

    /** One request: copy the inputs, call the shared service, report the case number or the error. */
    private static Result createOne(Request request) {
        Result result = new Result();
        try {
            ServiceRequestService.RequestInput input = new ServiceRequestService.RequestInput();
            input.requestType = request.requestType;
            input.accountId = toId(request.accountId);
            input.cardId = toId(request.cardId);
            input.financialAccountId = toId(request.financialAccountId);
            input.transactionId = toId(request.transactionId);
            input.description = request.description;
            input.otpId = toId(request.otpId);
            input.street = request.street;
            input.city = request.city;
            input.state = request.state;
            input.postalCode = request.postalCode;
            input.statementFrom = request.statementFrom;
            input.statementTo = request.statementTo;
            input.origin = 'Portal';
            Case created = ServiceRequestService.createRequest(input, PortalDataController.getCustomerId(toId(request.accountId)));
            result.success = true;
            result.caseNumber = created.CaseNumber;
            result.message = 'Request ' + created.CaseNumber + ' created.';
        } catch (Exception error) {
            result.message = error.getMessage();
        }
        return result;
    }

    /** Turns a flow text value into an Id; blank text becomes null. */
    @TestVisible
    private static Id toId(String value) {
        return String.isBlank(value) ? null : Id.valueOf(value);
    }
}
