/**
 * PortalDataController
 * Jira: BBB-41 (account and card summary), plan 1.4 (customer sees only own data)
 *
 * Used by the portal LWCs nexoraAccounts, nexoraProfile, nexoraHeader, requestCatalog, the staff page LWC
 * nexoraCustomer360, and by NexoraPortalController / ServiceRequestService / StepUpVerificationService.
 *
 * Security - explain this in reviews:
 *   - We NEVER take the customer from the page. For a portal user we read their own Account Id
 *     from their User record, so a customer cannot ask for someone else's data by changing a URL.
 *   - The class runs "without sharing" because Financial Accounts are linked to the customer through
 *     FinancialAccountParty, which portal sharing sets cannot follow. The WHERE clauses below are the
 *     security: every query is filtered by that one Account Id.
 *   - Only customer-safe fields are returned (in small wrapper classes). Risk rating, ID number and
 *     other internal fields are never read here.
 *   - Internal staff (no portal account) can preview a customer's summary on the Account page.
 */
public without sharing class PortalDataController {

    public class AccountRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String accountNumber;
        @AuraEnabled public String accountType;
        @AuraEnabled public Date openedOn;
        @AuraEnabled public Decimal balance;
        @AuraEnabled public String status;            // Active / Closed ... (FinancialAccount.Status)
        @AuraEnabled public Decimal minimumBalance;   // from the product (Product2.Minimum_Balance__c), for the fee hint
        @AuraEnabled public String branchName;        // home branch (all accounts open at the main branch, 10 Dec)
        @AuraEnabled public String ifsc;              // BranchUnit.BranchCode holds the IFSC, e.g. NXRB000B001
    }

    public class CardRow {
        @AuraEnabled public Id id;
        @AuraEnabled public String maskedNumber;
        @AuraEnabled public String status;
        @AuraEnabled public Date expiryDate;
    }

    public class Summary {
        @AuraEnabled public String customerName;
        @AuraEnabled public String serviceFlag;
        @AuraEnabled public List<AccountRow> accounts = new List<AccountRow>();
        @AuraEnabled public List<CardRow> cards = new List<CardRow>();
    }

    @AuraEnabled(cacheable=true)
    public static Summary getMySummary(Id previewAccountId) {
        Id customerId = getCustomerId(previewAccountId);
        Summary summary = new Summary();
        if (customerId == null) {
            return summary;
        }

        Account customer = [SELECT Name, Service_Flag__c FROM Account WHERE Id = :customerId];
        summary.customerName = customer.Name;
        summary.serviceFlag = customer.Service_Flag__c;

        // Financial accounts the customer owns
        Set<Id> financialAccountIds = new Set<Id>();
        for (FinancialAccountParty party : [SELECT FinancialAccountId FROM FinancialAccountParty WHERE AccountId = :customerId]) {
            financialAccountIds.add(party.FinancialAccountId);
        }

        // Balance = credits minus debits of the account's transactions (simple POC balance)
        Map<Id, Decimal> balanceByAccount = new Map<Id, Decimal>();
        for (FinancialAccountTransaction row : [
            SELECT FinancialAccountId, Amount, DebitCreditIndicator
            FROM FinancialAccountTransaction WHERE FinancialAccountId IN :financialAccountIds
        ]) {
            Decimal current = balanceByAccount.containsKey(row.FinancialAccountId) ? balanceByAccount.get(row.FinancialAccountId) : 0;
            Decimal amount = row.Amount == null ? 0 : row.Amount;
            balanceByAccount.put(row.FinancialAccountId, row.DebitCreditIndicator == 'Debit' ? current - amount : current + amount);
        }

        for (FinancialAccount bankAccount : [
            SELECT Id, Name, FinancialAccountNumber, Type, OpeningDate, Status, Product.Minimum_Balance__c,
                   BranchUnit.Name, BranchUnit.BranchCode
            FROM FinancialAccount WHERE Id IN :financialAccountIds ORDER BY OpeningDate
        ]) {
            AccountRow row = new AccountRow();
            row.id = bankAccount.Id;
            row.name = bankAccount.Name;
            row.accountNumber = bankAccount.FinancialAccountNumber;
            row.accountType = bankAccount.Type;
            row.openedOn = bankAccount.OpeningDate;
            row.status = bankAccount.Status;
            row.minimumBalance = bankAccount.Product == null ? null : bankAccount.Product.Minimum_Balance__c;
            row.balance = balanceByAccount.containsKey(bankAccount.Id) ? balanceByAccount.get(bankAccount.Id) : 0;
            row.branchName = bankAccount.BranchUnit == null ? null : bankAccount.BranchUnit.Name;
            row.ifsc = bankAccount.BranchUnit == null ? null : bankAccount.BranchUnit.BranchCode;
            summary.accounts.add(row);
        }

        for (IssuedCard card : [
            SELECT Id, Masked_Card_Number__c, Card_Status__c, ExpiryDate
            FROM IssuedCard WHERE AccountId = :customerId ORDER BY CreatedDate
        ]) {
            CardRow row = new CardRow();
            row.id = card.Id;
            row.maskedNumber = card.Masked_Card_Number__c;
            row.status = card.Card_Status__c;
            row.expiryDate = card.ExpiryDate;
            summary.cards.add(row);
        }
        return summary;
    }

    // ------------------------------------------------------------------ Phase 3B: Net Banking pages

    public class TransactionRow {
        @AuraEnabled public Id id;
        @AuraEnabled public Datetime transactionDate;
        @AuraEnabled public String description;
        @AuraEnabled public Decimal amount;
        @AuraEnabled public Boolean isCredit;
        @AuraEnabled public Boolean isFee;
        @AuraEnabled public String accountName;
    }

    public class Profile {
        @AuraEnabled public String firstName;
        @AuraEnabled public String fullName;
        @AuraEnabled public String email;
        @AuraEnabled public String phone;
        @AuraEnabled public String street;
        @AuraEnabled public String city;
        @AuraEnabled public String postalCode;
        @AuraEnabled public Date customerSince;
        @AuraEnabled public Boolean whatsAppOptIn;
        @AuraEnabled public Datetime lastLogin;
        @AuraEnabled public Boolean mustChangePassword;
        @AuraEnabled public String gender;   // PersonGender: picks the greeting avatar (Female / Male / other)
    }

    /**
     * The customer's own transactions, newest first. fromDate / toDate are optional (date filter on the Accounts page).
     * Same rule as above: the customer comes from the logged-in user, never from the page.
     */
    @AuraEnabled(cacheable=true)
    public static List<TransactionRow> getMyTransactions(Id previewAccountId, Date fromDate, Date toDate, Integer maxRows) {
        List<TransactionRow> rows = new List<TransactionRow>();
        Id customerId = getCustomerId(previewAccountId);
        if (customerId == null) {
            return rows;
        }
        Set<Id> financialAccountIds = new Set<Id>();
        for (FinancialAccountParty party : [SELECT FinancialAccountId FROM FinancialAccountParty WHERE AccountId = :customerId]) {
            financialAccountIds.add(party.FinancialAccountId);
        }
        Datetime fromTime = fromDate == null ? Datetime.newInstance(2000, 1, 1) : Datetime.newInstance(fromDate, Time.newInstance(0, 0, 0, 0));
        Datetime toTime = toDate == null ? System.now().addYears(1) : Datetime.newInstance(toDate.addDays(1), Time.newInstance(0, 0, 0, 0));
        Integer limitRows = (maxRows == null || maxRows <= 0 || maxRows > 200) ? 200 : maxRows;
        for (FinancialAccountTransaction row : [
            SELECT Id, TransactionDate, Description, Amount, DebitCreditIndicator, Is_Fee__c, FinancialAccount.Name
            FROM FinancialAccountTransaction
            WHERE FinancialAccountId IN :financialAccountIds AND TransactionDate >= :fromTime AND TransactionDate < :toTime
            ORDER BY TransactionDate DESC
            LIMIT :limitRows
        ]) {
            TransactionRow item = new TransactionRow();
            item.id = row.Id;
            item.transactionDate = row.TransactionDate;
            item.description = row.Description;
            item.amount = row.Amount;
            item.isCredit = row.DebitCreditIndicator != 'Debit';
            item.isFee = row.Is_Fee__c;
            item.accountName = row.FinancialAccount.Name;
            rows.add(item);
        }
        return rows;
    }

    /** Contact details for the Profile page and the header greeting / last login. */
    @AuraEnabled(cacheable=true)
    public static Profile getMyProfile(Id previewAccountId) {
        Profile profile = new Profile();
        Id customerId = getCustomerId(previewAccountId);
        if (customerId == null) {
            return profile;
        }
        Account customer = [SELECT FirstName, Name, PersonEmail, Phone, PersonMailingStreet, PersonMailingCity, PersonMailingPostalCode,
                            Customer_Since__c, WhatsApp_Opt_In__c, PersonGender FROM Account WHERE Id = :customerId];
        profile.firstName = customer.FirstName;
        profile.fullName = customer.Name;
        profile.email = customer.PersonEmail;
        profile.phone = customer.Phone;
        profile.street = customer.PersonMailingStreet;
        profile.city = customer.PersonMailingCity;
        profile.postalCode = customer.PersonMailingPostalCode;
        profile.customerSince = customer.Customer_Since__c;
        profile.whatsAppOptIn = customer.WhatsApp_Opt_In__c;
        profile.gender = customer.PersonGender;
        User me = [SELECT LastLoginDate, Must_Change_Password__c FROM User WHERE Id = :UserInfo.getUserId()];
        profile.lastLogin = me.LastLoginDate;
        profile.mustChangePassword = me.Must_Change_Password__c;
        return profile;
    }

    /** Portal user: always their own account. Internal user: the account being previewed.
     *  Shared by ServiceRequestService and StepUpVerificationService. */
    public static Id getCustomerId(Id previewAccountId) {
        User currentUser = [SELECT AccountId FROM User WHERE Id = :UserInfo.getUserId()];
        if (currentUser.AccountId != null) {
            return currentUser.AccountId;
        }
        return previewAccountId;
    }
}
