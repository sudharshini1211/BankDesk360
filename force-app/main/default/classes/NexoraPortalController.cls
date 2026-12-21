/**
 * NexoraPortalController
 * Apex for the new Net Banking components (Nexora design rules): nexoraAccountDashboard, nexoraVirtualCard,
 * nexoraTransactionFeed. Plan story PORTAL-UX.
 *
 * Reuse, not duplication: the customer lookup and the queries live in PortalDataController (shared with the
 * service request and OTP services). This class shapes that data for the new screens (masked numbers,
 * totals, categories) and starts service requests through the flow BD360_Create_Service_Case.
 *
 * Security
 *   - The customer always comes from the logged-in user (PortalDataController.getCustomerId), never from the page.
 *   - Only masked numbers leave Apex: cards and accounts as "•••• •••• •••• 1234". No CVV exists anywhere.
 *   - Read methods are cacheable (no DML). Only raiseServiceRequest changes data, through the shared flow.
 */
public with sharing class NexoraPortalController {

    public static final String MASK = '•••• •••• •••• ';
    public static final String SERVICE_CASE_FLOW = 'BD360_Create_Service_Case';

    /** Tests run as an internal user; they set this to act as a customer. Never used outside tests. */
    @TestVisible private static Id testCustomerId;

    // ------------------------------------------------------------------ wrappers (customer-safe fields only)

    public class AccountCard {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String accountType;
        @AuraEnabled public String maskedNumber;
        @AuraEnabled public Decimal balance;
    }

    public class VirtualCard {
        @AuraEnabled public Id id;
        @AuraEnabled public String maskedNumber;   // •••• •••• •••• 1234
        @AuraEnabled public String last4;
        @AuraEnabled public String status;         // Issued, Blocked, ...
        @AuraEnabled public Boolean isBlocked;
        @AuraEnabled public String expiryLabel;    // MM/YY
        @AuraEnabled public String holderName;
    }

    public class Dashboard {
        @AuraEnabled public String firstName;
        @AuraEnabled public String customerName;
        @AuraEnabled public Decimal totalBalance = 0;
        @AuraEnabled public List<AccountCard> accounts = new List<AccountCard>();
        @AuraEnabled public List<VirtualCard> cards = new List<VirtualCard>();
    }

    public class FeedRow {
        @AuraEnabled public Id id;
        @AuraEnabled public Datetime transactionDate;
        @AuraEnabled public String description;
        @AuraEnabled public Decimal amount;
        @AuraEnabled public Boolean isCredit;
        @AuraEnabled public String category;       // Credits, Debits, Fees, Cards
        @AuraEnabled public String accountName;
        @AuraEnabled public String reference;      // short receipt reference
    }

    /** What the card manager (or another portal screen) sends to open a service request. */
    public class ServiceRequest {
        @AuraEnabled public String requestType;
        @AuraEnabled public Id previewAccountId;  // staff preview on an internal Account page only (ignored for portal users)
        @AuraEnabled public Id cardId;
        @AuraEnabled public Id financialAccountId;
        @AuraEnabled public Id transactionId;
        @AuraEnabled public String description;
        @AuraEnabled public Id otpId;
        @AuraEnabled public String street;
        @AuraEnabled public String city;
        @AuraEnabled public String state;
        @AuraEnabled public String postalCode;
        @AuraEnabled public Date statementFrom;
        @AuraEnabled public Date statementTo;
    }

    // ------------------------------------------------------------------ read methods (cacheable)

    /** Account overview: greeting, balance cards (masked numbers), total balance and cards. */
    @AuraEnabled(cacheable=true)
    public static Dashboard getDashboard() {
        Dashboard result = new Dashboard();
        Id customerId = customerId();
        if (customerId == null) {
            return result;
        }
        PortalDataController.Summary summary = PortalDataController.getMySummary(customerId);
        PortalDataController.Profile profile = PortalDataController.getMyProfile(customerId);
        result.firstName = profile.firstName;
        result.customerName = summary.customerName;
        for (PortalDataController.AccountRow row : summary.accounts) {
            AccountCard card = new AccountCard();
            card.id = row.id;
            card.name = row.name;
            card.accountType = row.accountType;
            card.maskedNumber = maskNumber(row.accountNumber);
            card.balance = row.balance == null ? 0 : row.balance;
            result.totalBalance += card.balance;
            result.accounts.add(card);
        }
        result.cards = toVirtualCards(summary.cards, summary.customerName);
        return result;
    }

    /** The customer's cards for the virtual card manager. */
    @AuraEnabled(cacheable=true)
    public static List<VirtualCard> getVirtualCards() {
        Id customerId = customerId();
        if (customerId == null) {
            return new List<VirtualCard>();
        }
        PortalDataController.Summary summary = PortalDataController.getMySummary(customerId);
        return toVirtualCards(summary.cards, summary.customerName);
    }

    /** Transactions for the feed, newest first, each with a category for the filter pills. */
    @AuraEnabled(cacheable=true)
    public static List<FeedRow> getTransactionFeed(Date fromDate, Date toDate, Integer maxRows) {
        List<FeedRow> rows = new List<FeedRow>();
        Id customerId = customerId();
        if (customerId == null) {
            return rows;
        }
        for (PortalDataController.TransactionRow source : PortalDataController.getMyTransactions(customerId, fromDate, toDate, maxRows)) {
            FeedRow row = new FeedRow();
            row.id = source.id;
            row.transactionDate = source.transactionDate;
            row.description = source.description;
            row.amount = source.amount;
            row.isCredit = source.isCredit;
            row.accountName = source.accountName;
            row.category = categoryFor(source.description, source.isCredit, source.isFee);
            row.reference = 'NXB-' + String.valueOf(source.id).right(8).toUpperCase();
            rows.add(row);
        }
        return rows;
    }

    // ------------------------------------------------------------------ service requests (through the flow)

    /**
     * Opens a service request through the shared flow BD360_Create_Service_Case and returns the case number.
     * Card block and address change need a verified one-time code (otpId) - the shared service checks it.
     */
    @AuraEnabled
    public static String raiseServiceRequest(ServiceRequest request) {
        if (request == null || String.isBlank(request.requestType)) {
            throw auraError('Choose what you need help with.');
        }
        Map<String, Object> inputs = new Map<String, Object>{
            'requestType' => request.requestType,
            'accountId' => customerId(request.previewAccountId),
            'cardId' => request.cardId,
            'financialAccountId' => request.financialAccountId,
            'transactionId' => request.transactionId,
            'description' => request.description,
            'otpId' => request.otpId,
            'street' => request.street,
            'city' => request.city,
            'state' => request.state,
            'postalCode' => request.postalCode,
            'statementFrom' => request.statementFrom,
            'statementTo' => request.statementTo
        };
        Flow.Interview serviceCase = Flow.Interview.createInterview(SERVICE_CASE_FLOW, inputs);
        serviceCase.start();
        Boolean success = (Boolean) serviceCase.getVariableValue('success');
        if (success != true) {
            throw auraError((String) serviceCase.getVariableValue('message'));
        }
        return (String) serviceCase.getVariableValue('caseNumber');
    }

    /**
     * Same as raiseServiceRequest, but the request arrives as JSON text (issue #77).
     * Used by the portal form on the LWR site: we read the JSON ourselves with JSON.deserialize,
     * so the request never depends on how the site converts an object parameter (on the LWR site the
     * request object arrived empty and the customer saw "Choose what you need help with.").
     */
    @AuraEnabled
    public static String raiseServiceRequestJson(String requestJson) {
        ServiceRequest request;
        try {
            request = String.isBlank(requestJson) ? null : (ServiceRequest) JSON.deserialize(requestJson, ServiceRequest.class);
        } catch (JSONException error) {
            throw auraError('Sorry, we could not read your request. Please try again.');
        }
        return raiseServiceRequest(request);
    }

    // ------------------------------------------------------------------ helpers

    /** Mask any number to "•••• •••• •••• 1234" (last 4 characters only). */
    public static String maskNumber(String value) {
        if (String.isBlank(value)) {
            return '';
        }
        String plain = value.replaceAll('[^0-9A-Za-z]', '');
        return MASK + plain.right(4);
    }

    /** Category for the feed's filter pills: Fees, Credits, Cards (card / ATM / POS words) or Debits. */
    public static String categoryFor(String description, Boolean isCredit, Boolean isFee) {
        if (isFee == true) {
            return 'Fees';
        }
        if (isCredit == true) {
            return 'Credits';
        }
        String text = description == null ? '' : description.toLowerCase();
        if (text.contains('card') || text.contains('atm') || text.contains('pos')) {
            return 'Cards';
        }
        return 'Debits';
    }

    private static List<VirtualCard> toVirtualCards(List<PortalDataController.CardRow> rows, String holderName) {
        List<VirtualCard> cards = new List<VirtualCard>();
        for (PortalDataController.CardRow row : rows) {
            VirtualCard card = new VirtualCard();
            card.id = row.id;
            card.maskedNumber = maskNumber(row.maskedNumber);
            card.last4 = card.maskedNumber.right(4);
            card.status = row.status;
            card.isBlocked = row.status == 'Blocked';
            card.expiryLabel = row.expiryDate == null ? '' : String.valueOf(row.expiryDate.month()).leftPad(2, '0') + '/' + String.valueOf(row.expiryDate.year()).right(2);
            card.holderName = holderName == null ? '' : holderName.toUpperCase();
            cards.add(card);
        }
        return cards;
    }

    /** The logged-in customer's account (tests may set testCustomerId). */
    private static Id customerId() {
        return customerId(null);
    }

    /**
     * The customer to act for. A portal user always gets their own account (PortalDataController ignores the
     * preview Id for them); an internal user previewing an Account page gets that account.
     */
    private static Id customerId(Id previewAccountId) {
        if (Test.isRunningTest() && testCustomerId != null) {
            return testCustomerId;
        }
        return PortalDataController.getCustomerId(previewAccountId);
    }

    private static AuraHandledException auraError(String message) {
        String text = String.isBlank(message) ? 'Your request could not be created. Please try again.' : message;
        AuraHandledException error = new AuraHandledException(text);
        error.setMessage(text);
        return error;
    }
}
