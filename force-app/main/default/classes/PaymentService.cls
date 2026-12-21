/**
 * PaymentService
 * --------------------------------------------------------------
 * Shared payment logic for Nexora Bank customers. Used by:
 *   - PaymentController  -> Experience site (bd360MakePayment LWC)
 *   - PaymentRestService -> Mobile / React app (REST API)
 *
 * One payment =
 *   1. Check the input and that the customer owns the account
 *   2. Check the Available balance is enough
 *   3. Create one Debit FinancialAccountTransaction
 *   4. Reduce the FinancialAccountBalance
 *
 * The class runs "without sharing" so portal users do not need
 * Create access on FinancialAccountTransaction. Because of that,
 * we ALWAYS check ownership ourselves before any DML.
 */
public without sharing class PaymentService {

    public class PaymentException extends Exception {}

    // ---- Values: checked against the bd360 org (sf sobject describe, 10 Dec) ----
    public static final String TXN_TYPE_DEBIT    = 'Debit';             // FinancialAccountTransaction.DebitCreditIndicator
    public static final String TXN_STATUS_BOOKED = 'Booked';            // FinancialAccountTransaction.Status (Pending / Booked)
    public static final String BALANCE_TYPE      = 'Available Balance'; // FinancialAccountBalance.Type
    public static final String OWNER_ROLE        = 'Owner';             // FinancialAccountParty.Role
    public static final Decimal MAX_AMOUNT       = 100000;   // per-payment demo limit (INR)

    // Tests only: set to true to make makePayment fail AFTER the transaction is inserted,
    // so the tests can prove that an unexpected error charges nothing (rollback).
    @TestVisible private static Boolean simulateUnexpectedError = false;

    public static final String CHANNEL_PORTAL = 'Portal';
    public static final String CHANNEL_MOBILE = 'Mobile App';

    // ---- What we send back to the LWC / mobile app ----
    public class PaymentResult {
        @AuraEnabled public Id transactionId;
        @AuraEnabled public Decimal amount;
        @AuraEnabled public Decimal newBalance;
        @AuraEnabled public String message;
    }

    public class AccountOption {
        @AuraEnabled public Id financialAccountId;
        @AuraEnabled public String name;
        @AuraEnabled public Decimal balance;
    }

    // ------------------------------------------------------------
    // Accounts the logged-in customer owns (used for the dropdown)
    // ------------------------------------------------------------
    public static List<AccountOption> getMyAccounts() {
        Id customerId = getCurrentCustomerId();

        Set<Id> accountIds = new Set<Id>();
        for (FinancialAccountParty party : [
                SELECT FinancialAccountId
                FROM FinancialAccountParty
                WHERE AccountId = :customerId
                AND Role = :OWNER_ROLE]) {
            accountIds.add(party.FinancialAccountId);
        }

        Map<Id, Decimal> balanceByAccount = new Map<Id, Decimal>();
        for (FinancialAccountBalance bal : [
                SELECT FinancialAccountId, Amount
                FROM FinancialAccountBalance
                WHERE FinancialAccountId IN :accountIds
                AND Type = :BALANCE_TYPE]) {
            balanceByAccount.put(bal.FinancialAccountId, bal.Amount);
        }

        List<AccountOption> options = new List<AccountOption>();
        for (FinancialAccount fa : [
                SELECT Id, Name FROM FinancialAccount
                WHERE Id IN :accountIds ORDER BY Name]) {
            AccountOption opt = new AccountOption();
            opt.financialAccountId = fa.Id;
            opt.name = fa.Name;
            opt.balance = balanceByAccount.containsKey(fa.Id) ? balanceByAccount.get(fa.Id) : 0;
            options.add(opt);
        }
        return options;
    }

    // ------------------------------------------------------------
    // Make a payment. Throws PaymentException with a friendly
    // message if anything is wrong.
    // ------------------------------------------------------------
    public static PaymentResult makePayment(Id financialAccountId, Decimal amount,
                                            String payee, String note, String channel) {
        // 1. Basic input checks
        if (financialAccountId == null) {
            throw new PaymentException('Please choose an account to pay from.');
        }
        if (amount == null || amount <= 0) {
            throw new PaymentException('Amount must be more than zero.');
        }
        if (amount > MAX_AMOUNT) {
            throw new PaymentException('A single payment cannot be more than INR ' + MAX_AMOUNT.format() + '.');
        }
        if (String.isBlank(payee)) {
            throw new PaymentException('Please enter who you are paying.');
        }
        amount = amount.setScale(2);

        // 2. The customer must own this account
        Id customerId = getCurrentCustomerId();
        Integer ownsAccount = [
            SELECT COUNT() FROM FinancialAccountParty
            WHERE FinancialAccountId = :financialAccountId
            AND AccountId = :customerId
            AND Role = :OWNER_ROLE
        ];
        if (ownsAccount == 0) {
            throw new PaymentException('You can only pay from your own account.');
        }

        // 3. Lock the balance row so two payments at once cannot both pass
        //    (SOQL with FOR UPDATE cannot use ORDER BY)
        List<FinancialAccountBalance> balances = [
            SELECT Id, Amount FROM FinancialAccountBalance
            WHERE FinancialAccountId = :financialAccountId
            AND Type = :BALANCE_TYPE
            LIMIT 1
            FOR UPDATE
        ];
        if (balances.isEmpty()) {
            throw new PaymentException('No balance found for this account. Please contact the bank.');
        }
        FinancialAccountBalance balance = balances[0];
        Decimal currentBalance = (balance.Amount == null) ? 0 : balance.Amount;
        if (currentBalance < amount) {
            throw new PaymentException('Insufficient balance. Available: INR ' + currentBalance.format());
        }

        // 4. Create the transaction (the balance follows automatically)
        FinancialAccountTransaction txn = new FinancialAccountTransaction(
            FinancialAccountId = financialAccountId,
            Amount             = amount,
            TransactionDate    = System.now(),
            DebitCreditIndicator = TXN_TYPE_DEBIT,
            Status             = TXN_STATUS_BOOKED,
            Description        = buildDescription(payee, note, channel),
            Is_Fee__c          = false
        );
        insert txn;

        if (simulateUnexpectedError) {
            throw new DmlException('Simulated unexpected error (test only)');
        }

        // The transaction insert runs flow BD360_Transaction_Balance, which recalculates the
        // "Available Balance" row from all transactions (CustomerLevelService, issue #98).
        // So we do not subtract here ourselves; we read the new value back.
        Decimal newBalance = [SELECT Amount FROM FinancialAccountBalance WHERE Id = :balance.Id].Amount;

        PaymentResult result = new PaymentResult();
        result.transactionId = txn.Id;
        result.amount = amount;
        result.newBalance = newBalance;
        result.message = 'Payment of INR ' + amount.format() + ' to ' + payee + ' was successful.';
        return result;
    }

    // ------------------------------------------------------------
    // One Integration Log row per REST call (mobile app).
    // Uses the shared IntegrationLogger so payment logs look like KYC logs.
    // ------------------------------------------------------------
    public static void writeLog(String endpoint, String requestBody, String responseBody,
                                Integer statusCode, Boolean success) {
        Integration_Log__c log = IntegrationLogger.newLog('Payments', endpoint, 'POST', requestBody);
        log.Response_Body__c = IntegrationLogger.shorten(responseBody, 32000);
        log.Status_Code__c   = statusCode;
        log.Success__c       = success;
        insert log;
    }

    // ---------------------- helpers ----------------------
    public static Id getCurrentCustomerId() {
        User currentUser = [SELECT AccountId FROM User WHERE Id = :UserInfo.getUserId()];
        if (currentUser.AccountId == null) {
            throw new PaymentException('Only Nexora Bank customers can make payments.');
        }
        return currentUser.AccountId;
    }

    private static String buildDescription(String payee, String note, String channel) {
        String text = 'Payment to ' + payee.trim();
        if (String.isNotBlank(note)) {
            text += ' - ' + note.trim();
        }
        text += ' (' + (String.isBlank(channel) ? CHANNEL_PORTAL : channel) + ')';
        return cut(text, 255);
    }

    private static String cut(String value, Integer maxLength) {
        if (value == null) return null;
        return value.length() > maxLength ? value.left(maxLength) : value;
    }
}
