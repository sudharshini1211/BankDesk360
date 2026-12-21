/**
 * CustomerSetupService
 * Jira: BBB-34 (create customer), BBB-35 (financial account + opening transaction),
 *       BBB-38 (all-or-nothing), BBB-39 (risk carried as Service Flag), BBB-37 (starts portal user job)
 *
 * Called by flow "BD360 Application Approved" when Status changes to Approved.
 *
 * For each approved application it creates, in ONE transaction:
 *   1. Person Account (the customer) with the risk rating (restricted field) and the Service Flag
 *   2. Financial Account for the chosen product, opened at the MAIN branch (10 Dec: BD360_Setting__mdt
 *      Main_Branch_Code__c = the IFSC, Bengaluru NXRB000B001; the other branches are shown for the demo only)
 *   3. Financial Account Party linking the customer as Owner
 *   4. Opening deposit transaction (flow "BD360 Transaction Balance" then sets the balance and the level)
 * If any step fails, Database.rollback() undoes ALL of them and the error is saved (BBB-38).
 *
 * The debit card is NOT created here (team decision 30 Nov, BBB-36): the customer requests it in the portal.
 * The portal user is created afterwards by PortalUserSetupJob, because Salesforce does not allow
 * a User to be inserted in the same transaction as an Account ("mixed DML").
 */
public with sharing class CustomerSetupService {

    public class Request {
        @InvocableVariable(label='Application Form Id' required=true)
        public Id applicationId;
    }

    @InvocableMethod(label='BD360: Set Up Customer' description='Creates the customer, financial account and opening transaction for approved applications, all or nothing.')
    public static void setUpCustomers(List<Request> requests) {
        Set<Id> applicationIds = new Set<Id>();
        for (Request request : requests) {
            applicationIds.add(request.applicationId);
        }
        setUp(applicationIds);
    }

    public static void setUp(Set<Id> applicationIds) {
        List<ApplicationForm> applications = [
            SELECT Id, Name, Risk_Rating__c, Risk_Reason__c, KYC_Result__c,
                Address_Street__c, Address_City__c, Address_Postal_Code__c, Gender__c
            FROM ApplicationForm
            WHERE Id IN :applicationIds AND Status__c = 'Approved' AND Customer_Setup_Done__c = false
        ];
        if (applications.isEmpty()) {
            return;
        }

        // Applicant (person details) and chosen product for each application
        Map<Id, Applicant> applicantByApp = new Map<Id, Applicant>();
        for (Applicant person : [
            SELECT ApplicationFormId, FirstName, LastName, Email, Phone, BirthDate
            FROM Applicant WHERE ApplicationFormId IN :applicationIds
        ]) {
            applicantByApp.put(person.ApplicationFormId, person);
        }
        Map<Id, ApplicationFormProduct> productByApp = new Map<Id, ApplicationFormProduct>();
        for (ApplicationFormProduct chosen : new ProductLineReader().read(applications)) {
            productByApp.put(chosen.ApplicationFormId, chosen);
        }

        Map<String, Service_Flag_Map__mdt> flagByRating = new Map<String, Service_Flag_Map__mdt>();
        for (Service_Flag_Map__mdt row : Service_Flag_Map__mdt.getAll().values()) {
            flagByRating.put(row.Risk_Rating__c, row);
        }

        Savepoint beforeSetup = Database.setSavepoint();
        try {
            Id personAccountRecordTypeId = getPersonAccountRecordTypeId();

            // ---- Step 1: customers (one Person Account per application)
            Map<Id, Account> customerByApp = new Map<Id, Account>();
            for (ApplicationForm application : applications) {
                Applicant person = applicantByApp.get(application.Id);
                if (person == null || String.isBlank(person.LastName)) {
                    throw new SetupException(application.Name + ' has no applicant last name.');
                }
                Account customer = new Account();
                customer.RecordTypeId = personAccountRecordTypeId;
                customer.FirstName = person.FirstName;
                customer.LastName = person.LastName;
                customer.PersonEmail = person.Email;
                customer.PersonBirthdate = person.BirthDate;
                customer.Phone = person.Phone;
                customer.Risk_Rating__c = application.Risk_Rating__c;
                customer.Risk_Reason__c = application.Risk_Reason__c;
                customer.Service_Flag__c = getServiceFlag(application, flagByRating);
                customer.Customer_Since__c = Date.today();
                customer.Source_Application__c = application.Id;
                // Phase 3A: address from the online form (state stays on the application - assumption A13)
                customer.PersonMailingStreet = application.Address_Street__c;
                customer.PersonMailingCity = application.Address_City__c;
                customer.PersonMailingPostalCode = application.Address_Postal_Code__c;
                // Site rebuild (8 Dec): gender from the application; the portal greeting picks its avatar from it
                customer.PersonGender = application.Gender__c;
                customerByApp.put(application.Id, customer);
            }
            insert customerByApp.values();

            // ---- Step 2: financial accounts, all opened at the main branch
            Id mainBranchId = getMainBranchId();
            Map<Id, FinancialAccount> bankAccountByApp = new Map<Id, FinancialAccount>();
            for (ApplicationForm application : applications) {
                ApplicationFormProduct chosen = productByApp.get(application.Id);
                if (chosen == null || chosen.ProductId == null) {
                    throw new SetupException(application.Name + ' has no product selected.');
                }
                FinancialAccount bankAccount = new FinancialAccount();
                bankAccount.Name = chosen.Product.Name + ' - ' + customerByApp.get(application.Id).LastName;
                bankAccount.FinancialAccountNumber = 'NXB-' + application.Name;
                bankAccount.ProductId = chosen.ProductId;
                bankAccount.Type = getFinancialAccountType(chosen.Product.Account_Type__c); // required standard picklist
                bankAccount.OpeningDate = Date.today();
                bankAccount.BranchUnitId = mainBranchId; // empty if the branch records are not loaded yet
                bankAccountByApp.put(application.Id, bankAccount);
            }
            insert bankAccountByApp.values();

            // ---- Step 3: link customer to account, Step 4: opening deposit
            //      (inserting the deposit runs flow BD360_Transaction_Balance, which also creates the
            //       "Available Balance" row that payments use – CustomerLevelService, issue #98)
            List<FinancialAccountParty> owners = new List<FinancialAccountParty>();
            List<FinancialAccountTransaction> openingDeposits = new List<FinancialAccountTransaction>();
            for (ApplicationForm application : applications) {
                FinancialAccount bankAccount = bankAccountByApp.get(application.Id);

                FinancialAccountParty owner = new FinancialAccountParty();
                owner.FinancialAccountId = bankAccount.Id;
                owner.AccountId = customerByApp.get(application.Id).Id;
                owner.Role = 'Owner';
                owners.add(owner);

                Decimal deposit = productByApp.get(application.Id).Opening_Deposit__c;
                FinancialAccountTransaction opening = new FinancialAccountTransaction();
                opening.FinancialAccountId = bankAccount.Id;
                opening.Amount = deposit == null ? 0 : deposit;
                opening.TransactionDate = System.now();
                opening.Description = 'Opening deposit';
                opening.DebitCreditIndicator = 'Credit'; // required standard picklist: money coming in
                opening.Is_Fee__c = false;
                openingDeposits.add(opening);
            }
            insert owners;
            insert openingDeposits;

            // ---- Mark the applications as done (link the customer)
            for (ApplicationForm application : applications) {
                application.AccountId = customerByApp.get(application.Id).Id;
                application.Customer_Setup_Done__c = true;
                application.Setup_Error__c = null;
            }
            saveAndLockApplications(applications);

            // ---- Portal logins run in a separate transaction (BBB-37)
            if (!Test.isRunningTest() || PortalUserSetupJob.runInTests) {
                System.enqueueJob(new PortalUserSetupJob(new List<Id>(new Map<Id, Account>(customerByApp.values()).keySet())));
            }
        } catch (Exception error) {
            // Nothing half-created is left behind (BBB-38)
            Database.rollback(beforeSetup);
            String message = 'Customer setup rolled back: ' + error.getMessage();
            List<ApplicationForm> failed = new List<ApplicationForm>();
            for (ApplicationForm application : applications) {
                failed.add(new ApplicationForm(Id = application.Id, Setup_Error__c = message));
                IntegrationLogger.logError('Customer Setup', application.Id, message);
            }
            saveAndLockApplications(failed);
        }
    }

    /**
     * Saves the applications and then locks them (issue #110).
     * The approval processes no longer lock the record themselves: a locked record can only be edited
     * by an admin, so the officer (Anil) or compliance user (Kabir) got ENTITY_IS_LOCKED and the
     * Approve click failed. Saving first and locking afterwards keeps "record locked after approval".
     * (Needs Setup > Process Automation Settings > "Enable record locking and unlocking in Apex".)
     */
    private static void saveAndLockApplications(List<ApplicationForm> rows) {
        update rows;
        List<Id> toLock = new List<Id>();
        Map<Id, Boolean> lockedById = Approval.isLocked(new List<Id>(new Map<Id, ApplicationForm>(rows).keySet()));
        for (Id rowId : lockedById.keySet()) {
            if (!lockedById.get(rowId)) {
                toLock.add(rowId);
            }
        }
        if (!toLock.isEmpty()) {
            Approval.lock(toLock);
        }
    }

    /**
     * Reads the chosen product line of each application, ignoring record sharing (issue #110).
     * A website application's product line is created (and owned) by the site guest user, and
     * ApplicationFormProduct sharing is Private, so the approver (Anil, Kabir) cannot see it and setup
     * failed with "no product selected". Safe: it only reads the product lines of applications the
     * running user can already see and that the approval process has set to Approved.
     */
    private without sharing class ProductLineReader {
        List<ApplicationFormProduct> read(List<ApplicationForm> applications) {
            Set<Id> approvedIds = new Map<Id, ApplicationForm>(applications).keySet();
            return [
                SELECT ApplicationFormId, ProductId, Product.Name, Product.Account_Type__c, Opening_Deposit__c
                FROM ApplicationFormProduct WHERE ApplicationFormId IN :approvedIds
            ];
        }
    }

    /** Service Flag from the carry-over table; Manual Review KYC always means Enhanced checks. */
    @TestVisible
    private static String getServiceFlag(ApplicationForm application, Map<String, Service_Flag_Map__mdt> flagByRating) {
        if (application.KYC_Result__c == 'Manual Review') {
            return 'Enhanced checks';
        }
        Service_Flag_Map__mdt row = flagByRating.get(application.Risk_Rating__c);
        return row == null ? 'Enhanced checks' : row.Service_Flag__c;
    }

    /**
     * Maps our Product2 account type to the standard FinancialAccount.Type values that every FSC org has.
     * A "Current" account is what FSC calls a "Checking" account; a Salary account is a savings account.
     */
    @TestVisible
    private static String getFinancialAccountType(String accountType) {
        if (accountType == 'Current') {
            return 'Checking';
        }
        return 'Savings'; // Savings, Salary, or not filled in
    }

    /** The main branch (BranchUnit whose BranchCode is the IFSC in BD360 Setting); null when it does not exist. */
    @TestVisible
    private static Id getMainBranchId() {
        BD360_Setting__mdt setting = BD360_Setting__mdt.getInstance('Default');
        String code = setting == null ? null : setting.Main_Branch_Code__c;
        if (String.isBlank(code)) {
            return null;
        }
        List<BranchUnit> branches = [SELECT Id FROM BranchUnit WHERE BranchCode = :code LIMIT 1];
        return branches.isEmpty() ? null : branches[0].Id;
    }

    private static Id getPersonAccountRecordTypeId() {
        List<RecordType> types = [
            SELECT Id FROM RecordType
            WHERE SobjectType = 'Account' AND IsPersonType = true AND IsActive = true
            LIMIT 1
        ];
        if (types.isEmpty()) {
            throw new SetupException('Person Accounts are not enabled in this org.');
        }
        return types[0].Id;
    }

    public class SetupException extends Exception {}
}
