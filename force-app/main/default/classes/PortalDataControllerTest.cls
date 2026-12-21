/**
 * Tests for PortalDataController (BBB-41).
 */
@isTest
private class PortalDataControllerTest {

    @isTest
    static void summaryShowsAccountsBalanceAndCards() {
        // Build a customer the same way CustomerSetupService does
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPK1234A', 'Salaried', 20000, 'Approved', savings.Id);
        application.Risk_Rating__c = 'Priority';
        update application;
        CustomerSetupService.setUp(new Set<Id>{ application.Id });
        Account customer = [SELECT Id FROM Account WHERE Source_Application__c = :application.Id];
        FinancialAccountParty party = [SELECT FinancialAccountId FROM FinancialAccountParty WHERE AccountId = :customer.Id];

        // A fee (debit) and a card
        insert new FinancialAccountTransaction(FinancialAccountId = party.FinancialAccountId, Amount = 200,
            TransactionDate = System.now(), DebitCreditIndicator = 'Debit', Is_Fee__c = true, Description = 'Minimum balance charge');
        insert new IssuedCard(AccountId = customer.Id, FinancialAccountId = party.FinancialAccountId,
            Masked_Card_Number__c = 'XXXX XXXX XXXX 4417', Card_Status__c = 'Issued', ExpiryDate = Date.today().addYears(4));

        Test.startTest();
        PortalDataController.Summary summary = PortalDataController.getMySummary(customer.Id); // internal preview
        Test.stopTest();

        System.assertEquals('Priya Sharma', summary.customerName);
        System.assertEquals('Standard', summary.serviceFlag);
        System.assertEquals(1, summary.accounts.size());
        System.assertEquals(4800, summary.accounts[0].balance, '5000 opening deposit minus 200 fee');
        System.assertEquals('Savings', summary.accounts[0].accountType);
        System.assertEquals(1, summary.cards.size());
        System.assertEquals('XXXX XXXX XXXX 4417', summary.cards[0].maskedNumber);
        System.assertEquals('Issued', summary.cards[0].status);
        System.assertEquals(1000, summary.accounts[0].minimumBalance, 'minimum balance comes from the product');
    }

    @isTest
    static void noCustomerGivesAnEmptySummary() {
        Test.startTest();
        PortalDataController.Summary summary = PortalDataController.getMySummary(null);
        Test.stopTest();

        System.assertEquals(null, summary.customerName);
        System.assertEquals(0, summary.accounts.size());
        System.assertEquals(0, summary.cards.size());
    }

    @isTest
    static void internalUserUsesThePreviewAccount() {
        Id someAccountId = '001000000000001';
        // The test runs as an internal admin (no portal account), so the preview id is used
        System.assertEquals(someAccountId, PortalDataController.getCustomerId(someAccountId));
    }

    @isTest
    static void transactionsAreListedAndFilteredByDate() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        BD360TestData.createFee(customer.Id);
        List<PortalDataController.TransactionRow> rows = PortalDataController.getMyTransactions(customer.Id, null, null, 10);
        Assert.areEqual(2, rows.size(), 'opening deposit + fee');
        // both rows have the same timestamp in a test, so check by type instead of position
        Integer fees = 0;
        Integer credits = 0;
        for (PortalDataController.TransactionRow row : rows) {
            fees += row.isFee ? 1 : 0;
            credits += row.isCredit ? 1 : 0;
        }
        Assert.areEqual(1, fees, 'one fee (debit)');
        Assert.areEqual(1, credits, 'one credit: the opening deposit');
        Assert.areEqual(0, PortalDataController.getMyTransactions(customer.Id, Date.today().addDays(-30), Date.today().addDays(-1), null).size(),
            'date filter excludes today');
        Assert.areEqual(2, PortalDataController.getMyTransactions(customer.Id, Date.today(), Date.today(), 500).size(), 'today only');
        Assert.isTrue(PortalDataController.getMyTransactions(null, null, null, null).isEmpty(), 'no customer, no rows');
    }

    @isTest
    static void profileShowsOwnContactDetails() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        PortalDataController.Profile profile = PortalDataController.getMyProfile(customer.Id);
        Assert.areEqual('Priya', profile.firstName, 'first name for the greeting');
        Assert.areEqual('priya.sharma@nexorabank.example', profile.email, 'email');
        Assert.areEqual(Date.today(), profile.customerSince, 'customer since');
        Assert.isFalse(profile.whatsAppOptIn, 'WhatsApp opt-in defaults to false');
        Assert.isNull(profile.gender, 'no gender saved yet: the greeting shows the neutral avatar');
        update new Account(Id = customer.Id, PersonGender = 'Female');
        Assert.areEqual('Female', PortalDataController.getMyProfile(customer.Id).gender, 'gender picks the avatar');
        Assert.isNull(PortalDataController.getMyProfile(null).fullName, 'no customer, empty profile');
    }

    @isTest
    static void accountShowsItsBranchAndIfsc() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        FinancialAccountParty party = [SELECT FinancialAccountId FROM FinancialAccountParty WHERE AccountId = :customer.Id LIMIT 1];
        BranchUnit branch = new BranchUnit(Name = 'Nexora Bank - Bengaluru Main Branch', BranchCode = 'NXRB000T901');
        insert branch;
        update new FinancialAccount(Id = party.FinancialAccountId, BranchUnitId = branch.Id);

        PortalDataController.Summary summary = PortalDataController.getMySummary(customer.Id);
        Assert.areEqual('Nexora Bank - Bengaluru Main Branch', summary.accounts[0].branchName);
        Assert.areEqual('NXRB000T901', summary.accounts[0].ifsc, 'BranchCode is shown as the IFSC');
    }
}
