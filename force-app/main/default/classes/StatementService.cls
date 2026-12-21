/**
 * StatementService
 * Plan story: instant account statement (replaces the "Statement Request" case, user decision 10 Dec).
 *
 * The logged-in Net Banking customer picks an account and a date range; this class returns everything the
 * portal needs to draw a PDF statement in the browser (LWC nexoraStatementPdf):
 *   - bank details for the top and bottom of the page (fictional Nexora Bank, demo only)
 *   - customer details (name, address, email, masked mobile) and the account (masked number)
 *   - opening balance, the transactions in the period (oldest first), totals and closing balance
 *   - the PDF password: birth year + last 4 digits of the registered mobile (for example 19960001)
 * No case is created and nothing is saved: the statement is made on the spot.
 *
 * Security - explain this in reviews:
 *   - The customer always comes from the logged-in user (PortalDataController.getCustomerId), never from the page.
 *   - The account must be linked to that customer (FinancialAccountParty), otherwise we refuse.
 *     Like PortalDataController this class runs "without sharing" because portal sharing cannot follow
 *     FinancialAccountParty; these WHERE clauses are the security.
 *   - The password is built here from the customer's own record and is only sent to that same customer.
 *   - Only masked numbers leave Apex (account and mobile show the last 4 digits only).
 */
public without sharing class StatementService {

    public static final Integer MAX_DAYS = 366;   // one statement covers at most 12 months (assumption A77)
    @TestVisible static final Integer MAX_ROWS = 500;   // keeps the PDF small
    public static final Integer MAX_LONG_DAYS = 1827;  // A107: up to 5 years by email, after approval
    public static final Integer MAX_LONG_ROWS = 2000;  // emailed PDF (made on the server)

    /** Tests run as an internal user; they set this to act as a customer. Never used outside tests. */
    @TestVisible private static Id testCustomerId;

    // ------------------------------------------------------------------ what the PDF needs

    public class Line {
        @AuraEnabled public Date valueDate;
        @AuraEnabled public String description;
        @AuraEnabled public String reference;
        @AuraEnabled public Decimal debit;     // money out (null when it is a credit)
        @AuraEnabled public Decimal credit;    // money in (null when it is a debit)
        @AuraEnabled public Decimal balance;   // running balance after this line
    }

    public class Statement {
        // bank (top and bottom of every page)
        @AuraEnabled public String bankName = 'Nexora Bank';
        @AuraEnabled public String branch = 'Nexora Bank - Bengaluru Main Branch';   // 10 Dec: replaced by the account's branch + IFSC
        @AuraEnabled public String helpline = '1800-000-0000';
        @AuraEnabled public String supportEmail = 'support@nexorabank.example';
        @AuraEnabled public String website = 'https://your-site.my.site.com/nexorabank/';
        // customer
        @AuraEnabled public String customerName;
        @AuraEnabled public String address;
        @AuraEnabled public String email;
        @AuraEnabled public String maskedMobile;
        // account and period
        @AuraEnabled public String accountName;
        @AuraEnabled public String accountType;
        @AuraEnabled public String maskedAccountNumber;
        @AuraEnabled public Date fromDate;
        @AuraEnabled public Date toDate;
        @AuraEnabled public Datetime generatedOn;
        // money
        @AuraEnabled public Decimal openingBalance = 0;
        @AuraEnabled public Decimal totalCredits = 0;
        @AuraEnabled public Decimal totalDebits = 0;
        @AuraEnabled public Decimal closingBalance = 0;
        @AuraEnabled public List<Line> lines = new List<Line>();
        @AuraEnabled public Boolean isTruncated = false;   // true when more than MAX_ROWS lines
        // file
        @AuraEnabled public String fileName;
        @AuraEnabled public String password;               // birth year + last 4 digits of the mobile
    }

    /**
     * Builds the statement for one of the logged-in customer's accounts.
     * Not cacheable: the password and balances must always be fresh.
     */
    @AuraEnabled
    public static Statement getStatement(Id financialAccountId, Date fromDate, Date toDate) {
        Id customerId = customerId();
        if (customerId == null) {
            throw auraError('Please log in to Nexora Net Banking to download a statement.');
        }
        checkPeriod(fromDate, toDate);
        Statement result = buildStatement(customerId, financialAccountId, fromDate, toDate, MAX_ROWS);
        if (result.password == null) {
            throw auraError('We cannot protect your statement because your date of birth or mobile number is missing. '
                + 'Please call us on 1800-000-0000 or ask in the chat.');
        }
        return result;
    }

    /**
     * Builds the statement of one account of one customer. Used by getStatement (portal download, up to 12 months)
     * and by LongStatementService (emailed PDF after approval, up to 5 years). The caller checks the period.
     */
    public static Statement buildStatement(Id customerId, Id financialAccountId, Date fromDate, Date toDate, Integer maxRows) {
        // 1. The account must belong to this customer
        List<FinancialAccountParty> links = [
            SELECT FinancialAccount.Name, FinancialAccount.Type, FinancialAccount.FinancialAccountNumber,
                FinancialAccount.BranchUnit.Name, FinancialAccount.BranchUnit.BranchCode
            FROM FinancialAccountParty
            WHERE AccountId = :customerId AND FinancialAccountId = :financialAccountId
            LIMIT 1
        ];
        if (financialAccountId == null || links.isEmpty()) {
            throw auraError('Choose one of your accounts.');
        }

        // 2. Customer details and the password parts
        Account customer = [
            SELECT Name, PersonBirthdate, Phone, PersonEmail, PersonMailingStreet, PersonMailingCity, PersonMailingPostalCode
            FROM Account WHERE Id = :customerId
        ];
        // Null when the birth date or mobile is missing: the portal download then refuses (getStatement)
        String password = passwordFor(customer.PersonBirthdate, customer.Phone);

        Statement result = new Statement();
        result.customerName = customer.Name;
        result.address = joinParts(new List<String>{ customer.PersonMailingStreet, customer.PersonMailingCity, customer.PersonMailingPostalCode });
        result.email = customer.PersonEmail;
        result.maskedMobile = '••••••' + digitsOnly(customer.Phone).right(4);
        result.accountName = links[0].FinancialAccount.Name;
        result.accountType = links[0].FinancialAccount.Type;
        if (links[0].FinancialAccount.BranchUnit != null) {
            // 10 Dec: the account's branch and IFSC (every account is opened at the main branch)
            result.branch = links[0].FinancialAccount.BranchUnit.Name + ' (IFSC ' + links[0].FinancialAccount.BranchUnit.BranchCode + ')';
        }
        result.maskedAccountNumber = NexoraPortalController.maskNumber(links[0].FinancialAccount.FinancialAccountNumber);
        result.fromDate = fromDate;
        result.toDate = toDate;
        result.generatedOn = System.now();
        result.password = password;
        result.fileName = 'Nexora-Statement-' + digitsOnly(links[0].FinancialAccount.FinancialAccountNumber).right(4)
            + '-' + String.valueOf(fromDate) + '-to-' + String.valueOf(toDate) + '.pdf';

        // 3. Opening balance = every transaction before the first day (the portal works out balances the same way)
        Datetime fromTime = Datetime.newInstance(fromDate, Time.newInstance(0, 0, 0, 0));
        Datetime toTime = Datetime.newInstance(toDate.addDays(1), Time.newInstance(0, 0, 0, 0));
        for (AggregateResult total : [
            SELECT DebitCreditIndicator direction, SUM(Amount) amount
            FROM FinancialAccountTransaction
            WHERE FinancialAccountId = :financialAccountId AND TransactionDate < :fromTime
            GROUP BY DebitCreditIndicator
        ]) {
            Decimal amount = total.get('amount') == null ? 0 : (Decimal) total.get('amount');
            result.openingBalance += (String) total.get('direction') == 'Debit' ? -amount : amount;
        }

        // 4. The lines in the period, oldest first, with a running balance
        Decimal running = result.openingBalance;
        for (FinancialAccountTransaction row : [
            SELECT Id, TransactionDate, Description, Amount, DebitCreditIndicator
            FROM FinancialAccountTransaction
            WHERE FinancialAccountId = :financialAccountId AND TransactionDate >= :fromTime AND TransactionDate < :toTime
            ORDER BY TransactionDate ASC
            LIMIT :(maxRows + 1)
        ]) {
            if (result.lines.size() == maxRows) {
                result.isTruncated = true;
                break;
            }
            Decimal amount = row.Amount == null ? 0 : row.Amount;
            Boolean isDebit = row.DebitCreditIndicator == 'Debit';
            Line line = new Line();
            line.valueDate = row.TransactionDate == null ? null : row.TransactionDate.date();
            line.description = String.isBlank(row.Description) ? 'Transaction' : row.Description;
            line.reference = 'NXB-' + String.valueOf(row.Id).right(8).toUpperCase();   // same as the transaction feed
            line.debit = isDebit ? amount : null;
            line.credit = isDebit ? null : amount;
            running += isDebit ? -amount : amount;
            line.balance = running;
            if (isDebit) {
                result.totalDebits += amount;
            } else {
                result.totalCredits += amount;
            }
            result.lines.add(line);
        }
        result.closingBalance = running;
        return result;
    }

    // ------------------------------------------------------------------ helpers

    /** Birth year + last 4 digits of the mobile, e.g. 1996 and 9000000001 -> "19960001". Null when a part is missing. */
    @TestVisible
    static String passwordFor(Date birthDate, String phone) {
        String digits = digitsOnly(phone);
        if (birthDate == null || digits.length() < 4) {
            return null;
        }
        return String.valueOf(birthDate.year()) + digits.right(4);
    }

    /** Dates are required, From must not be after To, To must not be in the future, and at most 12 months. */
    @TestVisible
    static void checkPeriod(Date fromDate, Date toDate) {
        if (fromDate == null || toDate == null) {
            throw auraError('Choose the From and To dates.');
        }
        if (fromDate > toDate) {
            throw auraError('The From date must be on or before the To date.');
        }
        if (toDate > Date.today()) {
            throw auraError('The To date cannot be in the future.');
        }
        if (fromDate.daysBetween(toDate) > MAX_DAYS) {
            throw auraError('A statement can cover at most 12 months. For a longer period (up to 5 years), '
                + 'request it by email: it is sent after our team approves it.');
        }
    }

    private static String digitsOnly(String value) {
        return value == null ? '' : value.replaceAll('[^0-9]', '');
    }

    private static String joinParts(List<String> parts) {
        List<String> filled = new List<String>();
        for (String part : parts) {
            if (String.isNotBlank(part)) {
                filled.add(part.trim());
            }
        }
        return String.join(filled, ', ');
    }

    private static Id customerId() {
        if (Test.isRunningTest() && testCustomerId != null) {
            return testCustomerId;
        }
        return PortalDataController.getCustomerId(null);
    }

    private static AuraHandledException auraError(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }
}
