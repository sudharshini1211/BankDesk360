/**
 * CustomerLevelService
 * User decision (10 Dec): the customer level (field Risk_Rating__c) comes from MONEY, not from risk points.
 *   Personal  : below Rs 5,00,000
 *   Priority  : Rs 5,00,000 to below Rs 1,00,00,000 (1 crore)
 *   Premium   : Rs 1 crore and above
 * The limits live in Risk_Rule__mdt ("Rating Band" rows, Min_Amount__c / Max_Amount__c), so the BA can change them.
 *
 *   - At onboarding the OPENING DEPOSIT decides the level (RiskRatingService calls levelFor()).
 *   - Afterwards the LIVE BALANCE decides: flow "BD360 Transaction Balance" calls recalculate() every time a
 *     transaction is created or changed. It refreshes FinancialAccount.Current_Balance__c, the "Available Balance"
 *     row (FinancialAccountBalance, used by payments – user decision 11 Dec, issue #98), the customer's
 *     Account.Total_Balance__c, Risk_Rating__c and Service_Flag__c.
 *     So ANY transaction (opening deposit, branch deposit, fee, fee reversal, payment, one added by hand)
 *     changes both balances in the same way, in one place.
 *   - The portal licence is NOT changed here: it is given once when the portal user is created (PortalUserSetupJob).
 *
 * Review level (user decision 10 Dec): only Premium goes to L2, the rest to L1. Safety rule: a PEP customer or a
 * KYC result other than Match always goes to L2 as well.
 *
 * Why "without sharing" (10 Dec, payments): a customer's own portal payment creates a transaction, so the
 * flow runs this class as the portal user. Portal users cannot edit FinancialAccount or Account, so the
 * balance update failed (INSUFFICIENT_ACCESS_ON_CROSS_REFERENCE_ENTITY). This is a system recalculation:
 * it only touches the accounts linked to the changed transaction and their owners, and is never called
 * from a page with ids chosen by the user.
 */
public without sharing class CustomerLevelService {

    public static final String LEVEL_PERSONAL = 'Personal';
    public static final String LEVEL_PREMIUM = 'Premium';
    public static final String REVIEW_L1 = 'L1';
    public static final String REVIEW_L2 = 'L2';

    /** Input from the flow: the financial account whose transaction changed. */
    public class Request {
        @InvocableVariable(label='Financial Account Id' required=true)
        public Id financialAccountId;
    }

    @InvocableMethod(label='BD360: Recalculate Balance and Customer Level'
        description='Refreshes the account balance and the customer level after a transaction is created or changed.')
    public static void recalculateFromFlow(List<Request> requests) {
        Set<Id> financialAccountIds = new Set<Id>();
        for (Request request : requests) {
            if (request.financialAccountId != null) {
                financialAccountIds.add(request.financialAccountId);
            }
        }
        recalculate(financialAccountIds);
    }

    /**
     * 1. Current balance of each financial account = credits minus debits of its transactions.
     * 2. Total balance of each owner (person account) = sum of the current balances of all the accounts they own.
     * 3. Level and Service Flag of each owner from that total.
     */
    public static void recalculate(Set<Id> financialAccountIds) {
        if (financialAccountIds == null || financialAccountIds.isEmpty()) {
            return;
        }

        // Step 1: balance per financial account
        Map<Id, Decimal> balanceByAccount = new Map<Id, Decimal>();
        for (Id accountId : financialAccountIds) {
            balanceByAccount.put(accountId, 0);
        }
        for (FinancialAccountTransaction row : [
            SELECT FinancialAccountId, Amount, DebitCreditIndicator
            FROM FinancialAccountTransaction WHERE FinancialAccountId IN :financialAccountIds
        ]) {
            Decimal amount = row.Amount == null ? 0 : row.Amount;
            Decimal current = balanceByAccount.get(row.FinancialAccountId);
            balanceByAccount.put(row.FinancialAccountId, row.DebitCreditIndicator == 'Debit' ? current - amount : current + amount);
        }
        List<FinancialAccount> accountsToUpdate = new List<FinancialAccount>();
        for (Id accountId : balanceByAccount.keySet()) {
            accountsToUpdate.add(new FinancialAccount(Id = accountId, Current_Balance__c = balanceByAccount.get(accountId)));
        }
        update accountsToUpdate;
        syncAvailableBalances(balanceByAccount);

        // Step 2: the owners of these accounts
        Set<Id> customerIds = new Set<Id>();
        for (FinancialAccountParty party : [
            SELECT AccountId FROM FinancialAccountParty
            WHERE FinancialAccountId IN :financialAccountIds AND Role = 'Owner' AND AccountId != null
        ]) {
            customerIds.add(party.AccountId);
        }
        if (customerIds.isEmpty()) {
            return;
        }
        Map<Id, Decimal> totalByCustomer = new Map<Id, Decimal>();
        for (Id customerId : customerIds) {
            totalByCustomer.put(customerId, 0);
        }
        for (FinancialAccountParty party : [
            SELECT AccountId, FinancialAccount.Current_Balance__c FROM FinancialAccountParty
            WHERE AccountId IN :customerIds AND Role = 'Owner'
        ]) {
            Decimal balance = party.FinancialAccount.Current_Balance__c == null ? 0 : party.FinancialAccount.Current_Balance__c;
            totalByCustomer.put(party.AccountId, totalByCustomer.get(party.AccountId) + balance);
        }

        // Step 3: level and Service Flag (KYC Manual Review or PEP keep "Enhanced checks", as at onboarding)
        List<Account> customersToUpdate = new List<Account>();
        for (Account customer : [
            SELECT Id, Source_Application__r.KYC_Result__c, Source_Application__r.PEP_Flag__c
            FROM Account WHERE Id IN :customerIds
        ]) {
            Decimal total = totalByCustomer.get(customer.Id);
            String level = levelFor(total);
            Boolean enhanced = customer.Source_Application__r != null
                && (customer.Source_Application__r.KYC_Result__c == 'Manual Review' || customer.Source_Application__r.PEP_Flag__c == true);
            Service_Flag_Map__mdt row = settingsFor(level);
            String serviceFlag = (enhanced || row == null) ? 'Enhanced checks' : row.Service_Flag__c;
            customersToUpdate.add(new Account(Id = customer.Id, Total_Balance__c = total, Risk_Rating__c = level, Service_Flag__c = serviceFlag));
        }
        update customersToUpdate;
    }

    /**
     * Sets the "Available Balance" row of each account to the same credits-minus-debits total.
     * An account without the row gets one, so payments always find it.
     */
    private static void syncAvailableBalances(Map<Id, Decimal> balanceByAccount) {
        Map<Id, FinancialAccountBalance> rowByAccount = new Map<Id, FinancialAccountBalance>();
        for (FinancialAccountBalance row : [
            SELECT Id, FinancialAccountId FROM FinancialAccountBalance
            WHERE FinancialAccountId IN :balanceByAccount.keySet() AND Type = :PaymentService.BALANCE_TYPE
        ]) {
            rowByAccount.put(row.FinancialAccountId, row);
        }
        List<FinancialAccountBalance> rowsToSave = new List<FinancialAccountBalance>();
        for (Id accountId : balanceByAccount.keySet()) {
            FinancialAccountBalance row = rowByAccount.get(accountId);
            if (row == null) {
                row = new FinancialAccountBalance(FinancialAccountId = accountId, Type = PaymentService.BALANCE_TYPE);
            }
            row.Amount = balanceByAccount.get(accountId);
            row.BalanceAsOfDate = System.now();
            rowsToSave.add(row);
        }
        upsert rowsToSave;
    }

    /** The level whose amount range contains this amount (a negative balance counts as 0). */
    public static String levelFor(Decimal amount) {
        Decimal value = (amount == null || amount < 0) ? 0 : amount;
        String level = null;
        Decimal bestMin = null;
        for (Risk_Rule__mdt rule : Risk_Rule__mdt.getAll().values()) {
            if (rule.Active__c != true || rule.Rule_Category__c != 'Rating Band' || rule.Min_Amount__c == null) {
                continue;
            }
            // pick the band with the highest minimum that the amount reaches (no gaps between bands)
            if (value >= rule.Min_Amount__c && (bestMin == null || rule.Min_Amount__c > bestMin)) {
                bestMin = rule.Min_Amount__c;
                level = rule.Rating__c;
            }
        }
        return level == null ? LEVEL_PERSONAL : level;
    }

    /** The carry-over row for a level: Service Flag, case priority, portal profile, review level, L2 queue. */
    public static Service_Flag_Map__mdt settingsFor(String level) {
        for (Service_Flag_Map__mdt row : Service_Flag_Map__mdt.getAll().values()) {
            if (row.Risk_Rating__c == level) {
                return row;
            }
        }
        return null;
    }

    /** L2 for Premium (from the settings), PEP, or a KYC result other than Match; otherwise L1. */
    public static String reviewLevelFor(String level, Boolean pep, String kycResult) {
        if (pep == true || (kycResult != null && kycResult != 'Match')) {
            return REVIEW_L2;
        }
        Service_Flag_Map__mdt row = settingsFor(level);
        if (row != null && String.isNotBlank(row.Review_Level__c)) {
            return row.Review_Level__c;
        }
        return level == LEVEL_PREMIUM ? REVIEW_L2 : REVIEW_L1;
    }
}
