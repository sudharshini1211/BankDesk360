/**
 * ServiceRequestService
 * Jira: BBB-48 (routing and priority), BBB-44 (block card), BBB-45 (fee dispute), BBB-46 (address change),
 *       BBB-47 (statement), BBB-36 (debit card request), BBB-43 (request type catalog), BBB-42 (request status)
 *
 * The ONE shared way to create a service request (the plan's "shared case creation"), used by the
 * portal LWC now and by the Agentforce agent in Batch 5. Every case therefore gets the same:
 *   - record type        (from Request_Type_Config__mdt)
 *   - queue owner         (from Request_Type_Config__mdt)            -> "each type lands in its queue"
 *   - priority            (from the customer's Service Flag)          -> Enhanced checks = High
 *   - entitlement (SLA)   (from Request_Type_Config__mdt, by name)    -> timer starts (BBB-54)
 *   - Service Flag copy, Escalation Level L1, Origin (Portal / Agentforce)
 *
 * Security: "without sharing" because portal users cannot see queues, other cases or entitlements,
 * but the customer is always taken from the logged-in user (PortalDataController.getCustomerId),
 * and every card / transaction / account in the request is checked to belong to that customer.
 */
public without sharing class ServiceRequestService {

    public static final String CARD_BLOCK = 'Card_Block';
    public static final String FEE_DISPUTE = 'Fee_Dispute';
    public static final String ADDRESS_CHANGE = 'Address_Change';
    public static final String STATEMENT_REQUEST = 'Statement_Request';
    public static final String DEBIT_CARD_REQUEST = 'Debit_Card_Request';

    /** What the portal form (or agent) sends. Only the fields for the chosen type are filled. */
    public class RequestInput {
        @AuraEnabled public String requestType;
        @AuraEnabled public Id accountId;
        @AuraEnabled public Id cardId;
        @AuraEnabled public Id transactionId;
        @AuraEnabled public Id financialAccountId;
        @AuraEnabled public String description;
        @AuraEnabled public String street;
        @AuraEnabled public String city;
        @AuraEnabled public String state;
        @AuraEnabled public String postalCode;
        @AuraEnabled public Date statementFrom;
        @AuraEnabled public Date statementTo;
        @AuraEnabled public Id otpId;
        @AuraEnabled public String origin;
    }

    public class RequestType {
        @AuraEnabled public String developerName;
        @AuraEnabled public String label;
        @AuraEnabled public String description;
        @AuraEnabled public Boolean needsOtp;
    }

    public class RequestRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String caseNumber;
        @AuraEnabled public String requestType;
        @AuraEnabled public String status;
        @AuraEnabled public Datetime createdDate;
        @AuraEnabled public Datetime dueBy;
        @AuraEnabled public Boolean overdue;
    }

    public class Choice {
        @AuraEnabled public String label;
        @AuraEnabled public String value;
    }

    // ------------------------------------------------------------------ portal methods (LWC)

    /** BBB-43: the request types shown as tiles, in the order set in custom metadata. */
    @AuraEnabled(cacheable=true)
    public static List<RequestType> getRequestTypes() {
        List<Request_Type_Config__mdt> configs = Request_Type_Config__mdt.getAll().values();
        // simple sort by Sort_Order__c
        List<Request_Type_Config__mdt> sorted = new List<Request_Type_Config__mdt>();
        for (Integer position = 1; position <= 20; position++) {
            for (Request_Type_Config__mdt config : configs) {
                if (config.Sort_Order__c == position) {
                    sorted.add(config);
                }
            }
        }
        List<RequestType> types = new List<RequestType>();
        for (Request_Type_Config__mdt config : sorted) {
            RequestType item = new RequestType();
            item.developerName = config.DeveloperName;
            item.label = config.Portal_Label__c;
            item.description = config.Portal_Description__c;
            item.needsOtp = config.Needs_OTP__c;
            types.add(item);
        }
        return types;
    }

    /** BBB-45: the customer's fee transactions, for the fee dispute picker. */
    @AuraEnabled(cacheable=true)
    public static List<Choice> getMyFeeTransactions(Id previewAccountId) {
        Id customerId = PortalDataController.getCustomerId(previewAccountId);
        List<Choice> choices = new List<Choice>();
        for (FinancialAccountTransaction fee : [
            SELECT Id, Description, Amount, TransactionDate
            FROM FinancialAccountTransaction
            WHERE Is_Fee__c = true AND FinancialAccountId IN :getFinancialAccountIds(customerId)
            ORDER BY TransactionDate DESC LIMIT 50
        ]) {
            Choice item = new Choice();
            item.value = fee.Id;
            item.label = (fee.TransactionDate == null ? '' : fee.TransactionDate.format('dd MMM yyyy') + ' - ')
                + fee.Description + ' - Rs ' + fee.Amount;
            choices.add(item);
        }
        return choices;
    }

    /** BBB-42: the customer's requests with status and due time (from the open case milestone). */
    @AuraEnabled(cacheable=true)
    public static List<RequestRow> getMyRequests(Id previewAccountId) {
        Id customerId = PortalDataController.getCustomerId(previewAccountId);
        List<RequestRow> rows = new List<RequestRow>();
        if (customerId == null) {
            return rows;
        }
        Map<Id, Case> cases = new Map<Id, Case>([
            SELECT Id, CaseNumber, RecordType.Name, Status, CreatedDate
            FROM Case WHERE AccountId = :customerId ORDER BY CreatedDate DESC LIMIT 50
        ]);
        Map<Id, CaseMilestone> openMilestone = new Map<Id, CaseMilestone>();
        for (CaseMilestone milestone : [
            SELECT CaseId, TargetDate, IsViolated FROM CaseMilestone
            WHERE CaseId IN :cases.keySet() AND IsCompleted = false ORDER BY TargetDate
        ]) {
            if (!openMilestone.containsKey(milestone.CaseId)) {
                openMilestone.put(milestone.CaseId, milestone);
            }
        }
        for (Case request : cases.values()) {
            RequestRow row = new RequestRow();
            row.id = request.Id;
            row.caseNumber = request.CaseNumber;
            row.requestType = request.RecordType.Name;
            row.status = request.Status;
            row.createdDate = request.CreatedDate;
            CaseMilestone milestone = openMilestone.get(request.Id);
            row.dueBy = milestone == null ? null : milestone.TargetDate;
            row.overdue = milestone != null && milestone.IsViolated;
            rows.add(row);
        }
        return rows;
    }

    // Portal requests are NOT created here: the portal goes LWC -> NexoraPortalController.raiseServiceRequest
    // -> flow BD360_Create_Service_Case -> ServiceCaseFlowAction -> createRequest below (Nexora design rules rule).
    // The old direct method submitPortalRequest was removed on 8 Dec (nothing called it).

    // ------------------------------------------------------------------ shared logic

    public static Case createRequest(RequestInput input, Id customerId) {
        Request_Type_Config__mdt config = Request_Type_Config__mdt.getInstance(input.requestType);
        if (config == null) {
            throw new RequestException('Unknown request type: ' + input.requestType);
        }
        if (customerId == null) {
            throw new RequestException('No customer found for this request.');
        }
        Account customer = [SELECT Id, PersonContactId, Service_Flag__c, Risk_Rating__c FROM Account WHERE Id = :customerId];
        // 10 Dec: the customer level decides priority and L1 / L2 (only Premium starts at L2, in the L2 queue)
        Service_Flag_Map__mdt level = CustomerLevelService.settingsFor(customer.Risk_Rating__c);
        Boolean startsAtL2 = level != null && level.Review_Level__c == CustomerLevelService.REVIEW_L2;

        checkRequiredDetails(input);
        checkOwnership(input, customerId);
        if (config.Needs_OTP__c && !StepUpVerificationService.isVerified(input.otpId, customerId, otpPurpose(input.requestType))) {
            throw new RequestException('Please verify the one-time code first.');
        }

        Case request = new Case();
        request.RecordTypeId = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get(config.Record_Type__c).getRecordTypeId();
        request.AccountId = customer.Id;
        request.ContactId = customer.PersonContactId;
        request.Origin = String.isBlank(input.origin) ? 'Portal' : input.origin;
        request.Subject = config.MasterLabel;
        request.Description = input.description;
        request.Status = 'New';
        request.Service_Flag__c = customer.Service_Flag__c;
        request.Priority = (level != null && String.isNotBlank(level.Case_Priority__c)) ? level.Case_Priority__c : priorityFor(customer.Service_Flag__c);
        request.Escalation_Level__c = startsAtL2 ? 'L2' : 'L1';
        request.OTP_Verified__c = config.Needs_OTP__c;
        request.Issued_Card__c = input.cardId;
        request.Disputed_Transaction__c = input.transactionId;
        request.Financial_Account__c = input.financialAccountId;
        request.New_Street__c = input.street;
        request.New_City__c = input.city;
        request.New_State__c = input.state;
        request.New_Postal_Code__c = input.postalCode;
        request.Statement_From__c = input.statementFrom;
        request.Statement_To__c = input.statementTo;
        // A107: more than 12 months (up to 5 years) = long statement: Account Services approves, then the PDF is emailed
        Boolean longStatement = isLongStatement(input);
        request.Long_Statement__c = longStatement;
        Boolean needsApproval = input.requestType == ADDRESS_CHANGE || input.requestType == DEBIT_CARD_REQUEST || longStatement;
        request.Approval_Status__c = needsApproval ? 'Pending' : 'Not Required';

        if (input.requestType == FEE_DISPUTE) {
            request.Financial_Account__c = [SELECT FinancialAccountId FROM FinancialAccountTransaction WHERE Id = :input.transactionId].FinancialAccountId;
        }

        // L1: the queue of the request type; L2 (Premium): the level's queue, e.g. BD360_Team_Leads
        String queueName = (startsAtL2 && String.isNotBlank(level.Case_Queue_Name__c)) ? level.Case_Queue_Name__c : config.Queue_Name__c;
        Id queueId = queueIdFor(queueName);
        if (queueId != null) {
            request.OwnerId = queueId;
        }
        Id entitlementId = entitlementIdFor(config.Entitlement_Name__c);
        if (entitlementId != null) {
            request.EntitlementId = entitlementId;
        }
        insert request;

        if (config.Needs_OTP__c) {
            StepUpVerificationService.markUsed(input.otpId, request.Id);
        }
        if (input.requestType == CARD_BLOCK) {
            blockCardAndRequestReplacement(request, input, customerId);
        }
        if (input.requestType == ADDRESS_CHANGE) {
            submitForApproval(request.Id); // approver depends on the Service Flag (BBB-46)
        }
        if (longStatement) {
            submitForApproval(request.Id); // A107: approval process BD360_Long_Statement (Account Services)
        }
        if (input.requestType == DEBIT_CARD_REQUEST && canIssueCardAutomatically(customerId)) {
            // 10 Dec (user decision): approved at once when the customer has an active account and no active card.
            // Flow "BD360 Case After Approval" then issues the card (CardIssueService) and closes the case, and the
            // closed-case email "BD360_Debit_Card_Issued" tells the customer the masked card number.
            update new Case(Id = request.Id, Approval_Status__c = 'Approved',
                Resolution_Notes__c = 'Approved automatically: active account and no active debit card.');
        }
        return [SELECT Id, CaseNumber, OwnerId, Priority FROM Case WHERE Id = :request.Id];
    }

    /** BBB-44: card becomes Blocked at once; a replacement Debit Card Request is created and routed. */
    private static void blockCardAndRequestReplacement(Case blockCase, RequestInput input, Id customerId) {
        IssuedCard card = [SELECT Id, FinancialAccountId, Masked_Card_Number__c FROM IssuedCard WHERE Id = :input.cardId];
        card.Card_Status__c = 'Blocked';
        card.Block_Reason__c = String.isBlank(input.description) ? 'Lost card - blocked by customer' : input.description.left(255);
        update card;

        RequestInput replacement = new RequestInput();
        replacement.requestType = DEBIT_CARD_REQUEST;
        replacement.origin = input.origin;
        replacement.cardId = card.Id; // the blocked card; CardIssueService links the new card to it
        replacement.financialAccountId = card.FinancialAccountId;
        replacement.description = 'Replacement for blocked card ' + card.Masked_Card_Number__c;
        Case replacementCase = createRequest(replacement, customerId);
        update new Case(Id = replacementCase.Id, ParentId = blockCase.Id);
    }

    /** True when the customer has at least one active account and no active (Issued) debit card. */
    @TestVisible
    private static Boolean canIssueCardAutomatically(Id customerId) {
        Boolean hasActiveAccount = false;
        for (FinancialAccount bankAccount : [SELECT Status FROM FinancialAccount WHERE Id IN :getFinancialAccountIds(customerId)]) {
            if (bankAccount.Status == null || bankAccount.Status == 'Active') {
                hasActiveAccount = true;
            }
        }
        Boolean hasActiveCard = [SELECT COUNT() FROM IssuedCard WHERE AccountId = :customerId AND Card_Status__c = 'Issued'] > 0;
        return hasActiveAccount && !hasActiveCard;
    }

    private static void checkRequiredDetails(RequestInput input) {
        if (input.requestType == CARD_BLOCK && input.cardId == null) {
            throw new RequestException('Choose the card to block.');
        }
        if (input.requestType == FEE_DISPUTE && input.transactionId == null) {
            throw new RequestException('Choose the fee you want to dispute.');
        }
        if (input.requestType == ADDRESS_CHANGE
            && (String.isBlank(input.street) || String.isBlank(input.city) || String.isBlank(input.postalCode))) {
            throw new RequestException('Street, city and postal code are required.');
        }
        if (input.requestType == ADDRESS_CHANGE && !IndiaPlaces.isValid(input.state, input.city)) {
            throw new RequestException('Choose your state and then your city from the lists.');
        }
        if (input.requestType == STATEMENT_REQUEST) {
            if (input.financialAccountId == null || input.statementFrom == null || input.statementTo == null) {
                throw new RequestException('Choose the account and the statement dates.');
            }
            if (input.statementFrom > input.statementTo) {
                throw new RequestException('The start date must be before the end date.');
            }
            if (input.statementTo > Date.today()) {
                throw new RequestException('The end date cannot be in the future.');
            }
            if (input.statementFrom.daysBetween(input.statementTo) > StatementService.MAX_LONG_DAYS) {
                throw new RequestException('A statement by email can cover at most 5 years.');
            }
        }
        if (input.requestType == DEBIT_CARD_REQUEST && input.financialAccountId == null) {
            throw new RequestException('Choose the account for the card.');
        }
    }

    /** Every record in the request must belong to the customer (no guessing other customers' Ids). */
    private static void checkOwnership(RequestInput input, Id customerId) {
        Set<Id> myAccounts = getFinancialAccountIds(customerId);
        if (input.cardId != null && [SELECT COUNT() FROM IssuedCard WHERE Id = :input.cardId AND AccountId = :customerId] == 0) {
            throw new RequestException('That card is not yours.');
        }
        if (input.transactionId != null && [SELECT COUNT() FROM FinancialAccountTransaction
                WHERE Id = :input.transactionId AND FinancialAccountId IN :myAccounts AND Is_Fee__c = true] == 0) {
            throw new RequestException('That fee is not on your account.');
        }
        if (input.financialAccountId != null && !myAccounts.contains(input.financialAccountId)) {
            throw new RequestException('That account is not yours.');
        }
    }

    public static Set<Id> getFinancialAccountIds(Id customerId) {
        Set<Id> ids = new Set<Id>();
        for (FinancialAccountParty party : [SELECT FinancialAccountId FROM FinancialAccountParty WHERE AccountId = :customerId]) {
            ids.add(party.FinancialAccountId);
        }
        return ids;
    }

    /** Priority comes only from the Service Flag (agents never see the rating). */
    @TestVisible
    private static String priorityFor(String serviceFlag) {
        for (Service_Flag_Map__mdt row : Service_Flag_Map__mdt.getAll().values()) {
            if (row.Service_Flag__c == serviceFlag) {
                return row.Case_Priority__c;
            }
        }
        return 'Medium';
    }

    @TestVisible
    private static String otpPurpose(String requestType) {
        return requestType == CARD_BLOCK ? 'Card Block' : 'Address Change';
    }

    private static Id queueIdFor(String queueDeveloperName) {
        List<Group> queues = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = :queueDeveloperName LIMIT 1];
        return queues.isEmpty() ? null : queues[0].Id;
    }

    private static Id entitlementIdFor(String entitlementName) {
        List<Entitlement> entitlements = [SELECT Id FROM Entitlement WHERE Name = :entitlementName AND Status = 'Active' LIMIT 1];
        return entitlements.isEmpty() ? null : entitlements[0].Id;
    }

    /** A107: a statement request for more than 12 months (MAX_DAYS) is a long statement. */
    @TestVisible
    private static Boolean isLongStatement(RequestInput input) {
        return input.requestType == STATEMENT_REQUEST && input.statementFrom != null && input.statementTo != null
            && input.statementFrom.daysBetween(input.statementTo) > StatementService.MAX_DAYS;
    }

    private static void submitForApproval(Id caseId) {
        Approval.ProcessSubmitRequest submitRequest = new Approval.ProcessSubmitRequest();
        submitRequest.setObjectId(caseId);
        submitRequest.setComments('Submitted automatically by the service request.');
        Approval.ProcessResult result = Approval.process(new List<Approval.ProcessSubmitRequest>{ submitRequest }, false)[0];
        if (result.isSuccess()) {
            // Also tell the approvers in Slack (#nexora-approvals); does nothing while Slack is off
            SlackApprovalAlertService.notifyLater(new List<Id>{ caseId });
        }
    }

    public class RequestException extends Exception {}
}
