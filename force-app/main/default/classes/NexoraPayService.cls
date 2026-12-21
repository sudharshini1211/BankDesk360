/**
 * NexoraPayService
 * --------------------------------------------------------------
 * Nexora Pay: one Nexora Bank customer sends money to another Nexora Bank customer
 * by scanning the other account's QR code (plan story PAY-QR, 11 Dec 2026).
 *
 * Used by:
 *   - NexoraPayController   -> Experience site (LWC nexoraPayQr)
 *   - NexoraPayRestService  -> Nexora Pay mobile app (Apex REST)
 *
 * What a QR code holds: only the account's random Pay ID, e.g. "nexorapay://pay?id=NXPAY-7F3K9Q2M".
 * It never holds the account number or the record Id. Salesforce looks the Pay ID up.
 *
 * One transfer =
 *   1. Check the input, that the sender owns the "from" account, and the transfer limit
 *      (Rs 1,00,000; Rs 10,00,000 for a PEP customer – user decision, A101)
 *   2. Find the receiver's active account by Pay ID (only Nexora Bank accounts in this org)
 *   3. Lock both balance rows and check the sender's balance
 *   4. Insert TWO transactions with the same reference:
 *        Debit  on the sender's account
 *        Credit on the receiver's account
 *      Flow BD360_Transaction_Balance then recalculates both balances (CustomerLevelService).
 *   5. If anything fails, everything is rolled back: no money leaves without arriving.
 *
 * Why "without sharing": a customer cannot see another customer's account, but the Credit row
 * must be written on it. So this class checks ownership itself before any DML, and it only
 * ever returns a masked view of the receiver (first name + last initial, last 4 digits).
 */
public without sharing class NexoraPayService {

    public class NexoraPayException extends Exception {}

    // ---- Settings ----
    public static final Decimal LIMIT_STANDARD = 100000;   // Rs 1,00,000 per transfer
    public static final Decimal LIMIT_PEP      = 1000000;  // Rs 10,00,000 per transfer for a PEP customer (A101)
    public static final String  QR_PREFIX      = 'nexorapay://pay?id=';
    public static final String  PAY_ID_PREFIX  = 'NXPAY-';
    public static final String  ACTIVE_STATUS  = 'Active';  // FinancialAccount.Status
    public static final String  TXN_TYPE_CREDIT = 'Credit'; // FinancialAccountTransaction.DebitCreditIndicator

    // Letters and digits that are easy to read aloud (no 0/O, 1/I/L)
    private static final String PAY_ID_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    private static final Integer PAY_ID_LENGTH = 8;

    // Tests only: fail after both transactions are inserted, to prove the rollback.
    @TestVisible private static Boolean simulateUnexpectedError = false;

    // ---- What we send back to the LWC / mobile app ----

    /** One of the customer's own accounts, with its QR code text. */
    public class MyAccount {
        @AuraEnabled public Id financialAccountId;
        @AuraEnabled public String name;
        @AuraEnabled public String accountType;
        @AuraEnabled public String maskedNumber;   // "•••• 0077"
        @AuraEnabled public String payId;          // "NXPAY-7F3K9Q2M"
        @AuraEnabled public String qrText;         // "nexorapay://pay?id=NXPAY-7F3K9Q2M"
        @AuraEnabled public Decimal balance;
    }

    /** Everything the "My Nexora Pay" screen needs. */
    public class MyPayInfo {
        @AuraEnabled public List<MyAccount> accounts = new List<MyAccount>();
        @AuraEnabled public Decimal transferLimit;
        @AuraEnabled public String transferLimitText; // "₹1,00,000"
    }

    /** The receiver, as the sender may see them (masked). */
    public class Payee {
        @AuraEnabled public String payId;
        @AuraEnabled public String displayName;    // "Kavya M."
        @AuraEnabled public String maskedNumber;   // "•••• 0081"
        @AuraEnabled public String accountType;    // "Savings"
    }

    /** Result of a successful transfer. */
    public class TransferResult {
        @AuraEnabled public String reference;
        @AuraEnabled public Id debitTransactionId;
        @AuraEnabled public Decimal amount;
        @AuraEnabled public Decimal newBalance;
        @AuraEnabled public String payeeName;
        @AuraEnabled public String payeeMaskedNumber;
        @AuraEnabled public String message;
    }

    // ------------------------------------------------------------
    // 1. My accounts + QR codes (gives an account its Pay ID the first time)
    // ------------------------------------------------------------
    public static MyPayInfo getMyPayInfo() {
        Id customerId = PaymentService.getCurrentCustomerId();

        // Accounts this customer owns
        Set<Id> ownedIds = new Set<Id>();
        for (FinancialAccountParty party : [
                SELECT FinancialAccountId FROM FinancialAccountParty
                WHERE AccountId = :customerId AND Role = :PaymentService.OWNER_ROLE]) {
            ownedIds.add(party.FinancialAccountId);
        }
        List<FinancialAccount> accounts = [
            SELECT Id, Name, Type, FinancialAccountNumber, Nexora_Pay_Id__c
            FROM FinancialAccount
            WHERE Id IN :ownedIds AND Status = :ACTIVE_STATUS
            ORDER BY Name
        ];

        // Every account gets a Pay ID the first time its QR code is shown
        List<FinancialAccount> withoutPayId = new List<FinancialAccount>();
        for (FinancialAccount account : accounts) {
            if (String.isBlank(account.Nexora_Pay_Id__c)) {
                withoutPayId.add(account);
            }
        }
        assignPayIds(withoutPayId);

        Map<Id, Decimal> balanceByAccount = availableBalances(ownedIds);

        MyPayInfo info = new MyPayInfo();
        for (FinancialAccount account : accounts) {
            MyAccount row = new MyAccount();
            row.financialAccountId = account.Id;
            row.name = account.Name;
            row.accountType = account.Type;
            row.maskedNumber = maskNumber(account.FinancialAccountNumber);
            row.payId = account.Nexora_Pay_Id__c;
            row.qrText = QR_PREFIX + account.Nexora_Pay_Id__c;
            row.balance = balanceByAccount.containsKey(account.Id) ? balanceByAccount.get(account.Id) : 0;
            info.accounts.add(row);
        }
        info.transferLimit = transferLimitFor(customerId);
        info.transferLimitText = inr(info.transferLimit);
        return info;
    }

    /**
     * Gives each account a new random Pay ID and saves it.
     * Also used by scripts/apex/bd360-nexora-pay-ids.apex to give every existing account one.
     */
    public static void assignPayIds(List<FinancialAccount> accounts) {
        if (accounts == null || accounts.isEmpty()) {
            return;
        }
        // Collect new ids that are not used yet (a clash is very unlikely: 31^8 combinations)
        Set<String> newIds = new Set<String>();
        while (newIds.size() < accounts.size()) {
            String candidate = newPayId();
            if ([SELECT COUNT() FROM FinancialAccount WHERE Nexora_Pay_Id__c = :candidate] == 0) {
                newIds.add(candidate);
            }
        }
        List<String> idList = new List<String>(newIds);
        for (Integer i = 0; i < accounts.size(); i++) {
            accounts[i].Nexora_Pay_Id__c = idList[i];
        }
        update accounts;
    }

    // ------------------------------------------------------------
    // 2. Who am I paying? (after a scan, before the amount is entered)
    // ------------------------------------------------------------
    public static Payee findPayee(String payIdOrQrText) {
        PaymentService.getCurrentCustomerId(); // only customers may look accounts up
        FinancialAccount account = findActiveAccount(normalisePayId(payIdOrQrText));
        return describePayee(account);
    }

    // ------------------------------------------------------------
    // 3. Send money: Debit the sender, Credit the receiver
    // ------------------------------------------------------------
    public static TransferResult transfer(Id fromAccountId, String payIdOrQrText, Decimal amount,
                                          String note, String channel) {
        // Step 1: input checks
        if (fromAccountId == null) {
            throw new NexoraPayException('Please choose the account to send money from.');
        }
        String payId = normalisePayId(payIdOrQrText);
        if (amount == null || amount <= 0) {
            throw new NexoraPayException('Amount must be more than zero.');
        }
        amount = amount.setScale(2, RoundingMode.HALF_UP);

        Id customerId = PaymentService.getCurrentCustomerId();
        Decimal maxAmount = transferLimitFor(customerId);
        if (amount > maxAmount) {
            throw new NexoraPayException('A single Nexora Pay transfer cannot be more than ' + inr(maxAmount) + '.');
        }
        if (!ownsAccount(customerId, fromAccountId)) {
            throw new NexoraPayException('You can only send money from your own account.');
        }

        // Step 2: the receiver
        FinancialAccount payeeAccount = findActiveAccount(payId);
        if (payeeAccount.Id == fromAccountId) {
            throw new NexoraPayException('You cannot send money to the same account.');
        }
        Payee payee = describePayee(payeeAccount);
        FinancialAccount fromAccount = [
            SELECT Id, FinancialAccountNumber FROM FinancialAccount WHERE Id = :fromAccountId];

        Savepoint beforeTransfer = Database.setSavepoint();
        try {
            // Step 3: lock both balance rows so two transfers at once cannot both pass
            Id payeeAccountId = payeeAccount.Id;
            Map<Id, FinancialAccountBalance> balanceByAccount = new Map<Id, FinancialAccountBalance>();
            for (FinancialAccountBalance row : [
                    SELECT Id, FinancialAccountId, Amount FROM FinancialAccountBalance
                    WHERE FinancialAccountId IN (:fromAccountId, :payeeAccountId)
                    AND Type = :PaymentService.BALANCE_TYPE
                    FOR UPDATE]) {
                balanceByAccount.put(row.FinancialAccountId, row);
            }
            FinancialAccountBalance fromBalance = balanceByAccount.get(fromAccountId);
            if (fromBalance == null) {
                throw new NexoraPayException('No balance found for your account. Please contact the bank.');
            }
            Decimal available = fromBalance.Amount == null ? 0 : fromBalance.Amount;
            if (available < amount) {
                throw new NexoraPayException('Insufficient balance. Available: ' + inr(available));
            }

            // Step 4: the two sides of the transfer, with one shared reference
            String reference = newReference();
            String channelText = String.isBlank(channel) ? PaymentService.CHANNEL_PORTAL : channel;
            String noteText = String.isBlank(note) ? '' : ' - ' + note.trim();
            String senderName = currentCustomerShortName(customerId);

            FinancialAccountTransaction debit = newTransaction(fromAccountId, amount, PaymentService.TXN_TYPE_DEBIT,
                'Nexora Pay to ' + payee.displayName + ' (' + payee.maskedNumber + ')' + noteText + ' (' + channelText + ')',
                reference);
            FinancialAccountTransaction credit = newTransaction(payeeAccount.Id, amount, TXN_TYPE_CREDIT,
                'Nexora Pay from ' + senderName + ' (' + maskNumber(fromAccount.FinancialAccountNumber) + ')' + noteText + ' (' + channelText + ')',
                reference);
            insert new List<FinancialAccountTransaction>{ debit, credit };

            if (simulateUnexpectedError) {
                throw new DmlException('Simulated unexpected error (test only)');
            }

            // Flow BD360_Transaction_Balance has recalculated both balances; read the sender's back
            Decimal newBalance = [SELECT Amount FROM FinancialAccountBalance WHERE Id = :fromBalance.Id].Amount;

            TransferResult result = new TransferResult();
            result.reference = reference;
            result.debitTransactionId = debit.Id;
            result.amount = amount;
            result.newBalance = newBalance;
            result.payeeName = payee.displayName;
            result.payeeMaskedNumber = payee.maskedNumber;
            result.message = inr(amount) + ' sent to ' + payee.displayName + ' (' + payee.maskedNumber + ').';
            return result;
        } catch (Exception e) {
            // Nothing is half done: undo both transactions, then report the problem
            Database.rollback(beforeTransfer);
            throw e;
        }
    }

    // ------------------------------------------------------------
    // One Integration Log row per REST call that moves money (mobile app)
    // ------------------------------------------------------------
    public static void writeLog(String endpoint, String requestBody, String responseBody,
                                Integer statusCode, Boolean success) {
        Integration_Log__c log = IntegrationLogger.newLog('Nexora Pay', endpoint, 'POST', requestBody);
        log.Response_Body__c = IntegrationLogger.shorten(responseBody, 32000);
        log.Status_Code__c   = statusCode;
        log.Success__c       = success;
        insert log;
    }

    // ---------------------- helpers ----------------------

    /** Rs 10,00,000 for a PEP customer (from the application they opened the account with), else Rs 1,00,000. */
    public static Decimal transferLimitFor(Id customerId) {
        List<Account> customers = [
            SELECT Source_Application__r.PEP_Flag__c FROM Account WHERE Id = :customerId];
        Boolean isPep = !customers.isEmpty() && customers[0].Source_Application__r != null
            && customers[0].Source_Application__r.PEP_Flag__c == true;
        return isPep ? LIMIT_PEP : LIMIT_STANDARD;
    }

    /**
     * Accepts the QR text or the Pay ID typed by hand, in any case and with spaces
     * ("nexorapay://pay?id=NXPAY-7F3K9Q2M", "nxpay-7f3k 9q2m") and returns "NXPAY-7F3K9Q2M".
     */
    public static String normalisePayId(String payIdOrQrText) {
        String text = payIdOrQrText == null ? '' : payIdOrQrText.trim();
        if (text.toLowerCase().startsWith(QR_PREFIX)) {
            text = text.substring(QR_PREFIX.length());
        }
        text = text.deleteWhitespace().toUpperCase();
        if (!Pattern.matches('NXPAY-[A-Z0-9]{' + PAY_ID_LENGTH + '}', text)) {
            throw new NexoraPayException('This is not a Nexora Pay QR code or Pay ID.');
        }
        return text;
    }

    /** "NXB-AF-00000077" → "•••• 0077" */
    public static String maskNumber(String accountNumber) {
        String digits = accountNumber == null ? '' : accountNumber.replaceAll('[^0-9A-Za-z]', '');
        return '•••• ' + digits.right(4);
    }

    /** 125000.5 → "₹1,25,000.50" (Indian digit grouping, Nexora design rules rule 16) */
    public static String inr(Decimal amount) {
        Decimal value = (amount == null ? 0 : amount).setScale(2, RoundingMode.HALF_UP);
        String text = String.valueOf(value.abs());
        String whole = text.substringBefore('.');
        String paise = text.substringAfter('.');
        String lastThree = whole.right(3);
        String rest = whole.left(Math.max(0, whole.length() - 3));
        String grouped = '';
        while (rest.length() > 2) {
            grouped = ',' + rest.right(2) + grouped;
            rest = rest.left(rest.length() - 2);
        }
        grouped = rest + grouped;
        String result = (grouped == '' ? '' : grouped + ',') + lastThree;
        return (value < 0 ? '-' : '') + '₹' + result + (paise == '00' ? '' : '.' + paise);
    }

    private static Boolean ownsAccount(Id customerId, Id financialAccountId) {
        return [
            SELECT COUNT() FROM FinancialAccountParty
            WHERE FinancialAccountId = :financialAccountId AND AccountId = :customerId
            AND Role = :PaymentService.OWNER_ROLE
        ] > 0;
    }

    private static FinancialAccount findActiveAccount(String payId) {
        List<FinancialAccount> accounts = [
            SELECT Id, Type, FinancialAccountNumber, Nexora_Pay_Id__c
            FROM FinancialAccount
            WHERE Nexora_Pay_Id__c = :payId AND Status = :ACTIVE_STATUS
            LIMIT 1
        ];
        if (accounts.isEmpty()) {
            throw new NexoraPayException('No active Nexora Bank account was found for this QR code.');
        }
        return accounts[0];
    }

    /** The receiver as the sender may see them: "Kavya M.", "•••• 0081", "Savings". */
    private static Payee describePayee(FinancialAccount account) {
        List<FinancialAccountParty> owners = [
            SELECT Account.FirstName, Account.LastName, Account.Name FROM FinancialAccountParty
            WHERE FinancialAccountId = :account.Id AND Role = :PaymentService.OWNER_ROLE
            LIMIT 1
        ];
        Payee payee = new Payee();
        payee.payId = account.Nexora_Pay_Id__c;
        payee.maskedNumber = maskNumber(account.FinancialAccountNumber);
        payee.accountType = account.Type;
        payee.displayName = owners.isEmpty() ? 'Nexora Bank customer' : shortName(owners[0].Account);
        return payee;
    }

    private static String currentCustomerShortName(Id customerId) {
        return shortName([SELECT FirstName, LastName, Name FROM Account WHERE Id = :customerId]);
    }

    /** "Kavya Menon" → "Kavya M." (a person account); a business account keeps its name. */
    private static String shortName(Account customer) {
        if (String.isNotBlank(customer.FirstName) && String.isNotBlank(customer.LastName)) {
            return customer.FirstName.trim() + ' ' + customer.LastName.trim().left(1).toUpperCase() + '.';
        }
        return String.isNotBlank(customer.LastName) ? customer.LastName : customer.Name;
    }

    private static Map<Id, Decimal> availableBalances(Set<Id> financialAccountIds) {
        Map<Id, Decimal> balanceByAccount = new Map<Id, Decimal>();
        for (FinancialAccountBalance row : [
                SELECT FinancialAccountId, Amount FROM FinancialAccountBalance
                WHERE FinancialAccountId IN :financialAccountIds AND Type = :PaymentService.BALANCE_TYPE]) {
            balanceByAccount.put(row.FinancialAccountId, row.Amount);
        }
        return balanceByAccount;
    }

    private static FinancialAccountTransaction newTransaction(Id financialAccountId, Decimal amount,
                                                             String debitOrCredit, String description,
                                                             String reference) {
        return new FinancialAccountTransaction(
            FinancialAccountId   = financialAccountId,
            Amount               = amount,
            TransactionDate      = System.now(),
            DebitCreditIndicator = debitOrCredit,
            Status               = PaymentService.TXN_STATUS_BOOKED,
            Description          = description.left(255),
            Is_Fee__c            = false,
            Nexora_Pay_Ref__c    = reference
        );
    }

    /** "NXPAY-" + 8 random easy-to-read characters */
    private static String newPayId() {
        String id = PAY_ID_PREFIX;
        for (Integer i = 0; i < PAY_ID_LENGTH; i++) {
            Integer index = Math.mod(Math.abs(Crypto.getRandomInteger()), PAY_ID_ALPHABET.length());
            id += PAY_ID_ALPHABET.substring(index, index + 1);
        }
        return id;
    }

    /** "NXP" + date and time + 4 random digits, e.g. NXP2612111430551234 */
    private static String newReference() {
        String random = String.valueOf(Math.mod(Math.abs(Crypto.getRandomInteger()), 10000)).leftPad(4, '0');
        return 'NXP' + System.now().formatGmt('yyMMddHHmmss') + random;
    }
}
