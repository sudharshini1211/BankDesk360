/**
 * Tests for CustomerSetupService (BBB-34, BBB-35, BBB-38, BBB-39).
 * Needs Person Accounts enabled and an FSC licence on the user running the tests.
 */
@isTest
private class CustomerSetupServiceTest {

    private static ApplicationForm approvedApplication(String rating, String kycResult, Id productId) {
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPK1234A', 'Salaried', 20000, 'Approved', productId);
        application.Risk_Rating__c = rating;
        application.Risk_Reason__c = 'Total points: 0';
        application.KYC_Result__c = kycResult;
        application.Gender__c = 'Female';
        update application;
        // 10 Dec: the level follows the balance, so the opening deposit must fit the rating
        // (no product line when the test passes no product)
        for (ApplicationFormProduct chosen : [SELECT Id FROM ApplicationFormProduct WHERE ApplicationFormId = :application.Id]) {
            chosen.Opening_Deposit__c = BD360TestData.depositForLevel(rating);
            update chosen;
        }
        return application;
    }

    // If setup rolled back, show the real reason in the test result instead of "List has no rows".
    private static void assertNoSetupError(Id applicationId) {
        ApplicationForm result = [SELECT Setup_Error__c FROM ApplicationForm WHERE Id = :applicationId];
        System.assertEquals(null, result.Setup_Error__c, 'Customer setup failed: ' + result.Setup_Error__c);
    }

    @isTest
    static void approvalCreatesCustomerAccountAndOpeningDeposit() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings');
        ApplicationForm application = approvedApplication('Priority', 'Match', savings.Id);
        BranchUnit mainBranch = new BranchUnit(Name = 'Nexora Bank - Bengaluru Main Branch', BranchCode = 'NXRB000B001', IsActive = true);
        insert mainBranch;

        Test.startTest();
        CustomerSetupService.Request request = new CustomerSetupService.Request();
        request.applicationId = application.Id;
        CustomerSetupService.setUpCustomers(new List<CustomerSetupService.Request>{ request });
        Test.stopTest();
        assertNoSetupError(application.Id);

        Account customer = [SELECT Id, IsPersonAccount, FirstName, LastName, PersonEmail, Risk_Rating__c, Service_Flag__c, Customer_Since__c,
                            PersonGender FROM Account WHERE Source_Application__c = :application.Id];
        System.assertEquals(true, customer.IsPersonAccount);
        System.assertEquals('Sharma', customer.LastName);
        System.assertEquals('priya.sharma@nexorabank.example', customer.PersonEmail);
        System.assertEquals('Priority', customer.Risk_Rating__c, 'Rating copied to the customer (restricted field)');
        System.assertEquals('Standard', customer.Service_Flag__c, 'Priority maps to Standard');
        System.assertEquals(Date.today(), customer.Customer_Since__c);
        System.assertEquals('Female', customer.PersonGender, 'Gender copied for the portal avatar');

        FinancialAccountParty owner = [SELECT FinancialAccountId, Role, FinancialAccount.ProductId FROM FinancialAccountParty WHERE AccountId = :customer.Id];
        System.assertEquals('Owner', owner.Role);
        System.assertEquals(savings.Id, owner.FinancialAccount.ProductId, 'Account has the chosen product');

        FinancialAccount bankAccount = [SELECT Type, BranchUnitId, Current_Balance__c FROM FinancialAccount WHERE Id = :owner.FinancialAccountId];
        System.assertEquals('Savings', bankAccount.Type, 'Savings product gives a Savings financial account');
        System.assertEquals(mainBranch.Id, bankAccount.BranchUnitId, 'every account is opened at the main branch (IFSC from BD360 Setting)');

        FinancialAccountTransaction opening = [SELECT Amount, Is_Fee__c, DebitCreditIndicator FROM FinancialAccountTransaction WHERE FinancialAccountId = :owner.FinancialAccountId];
        System.assertEquals(600000, opening.Amount);
        System.assertEquals('Credit', opening.DebitCreditIndicator);
        System.assertEquals(false, opening.Is_Fee__c);

        // Payments need an "Available Balance" row that starts at the opening deposit (issue #97)
        FinancialAccountBalance balance = [SELECT Amount FROM FinancialAccountBalance
                                           WHERE FinancialAccountId = :owner.FinancialAccountId AND Type = :PaymentService.BALANCE_TYPE];
        System.assertEquals(600000, balance.Amount);

        ApplicationForm updated = [SELECT AccountId, Customer_Setup_Done__c FROM ApplicationForm WHERE Id = :application.Id];
        System.assertEquals(customer.Id, updated.AccountId);
        System.assertEquals(true, updated.Customer_Setup_Done__c);
    }

    // Issue #110: setup saves the approved application and then locks it (the approval process no longer does)
    @isTest
    static void approvedApplicationIsLockedAfterSetup() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings');
        ApplicationForm application = approvedApplication('Priority', 'Match', savings.Id);
        System.assertEquals(false, Approval.isLocked(application.Id), 'not locked before setup');

        Test.startTest();
        CustomerSetupService.setUp(new Set<Id>{ application.Id });
        Test.stopTest();
        assertNoSetupError(application.Id);

        ApplicationForm updated = [SELECT Customer_Setup_Done__c FROM ApplicationForm WHERE Id = :application.Id];
        System.assertEquals(true, updated.Customer_Setup_Done__c, 'setup saved');
        System.assertEquals(true, Approval.isLocked(application.Id), 'record locked after setup');
    }

    @isTest
    static void higherRiskGetsEnhancedChecks() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings');
        ApplicationForm application = approvedApplication('Premium', 'Match', savings.Id);

        Test.startTest();
        CustomerSetupService.setUp(new Set<Id>{ application.Id });
        Test.stopTest();
        assertNoSetupError(application.Id);

        System.assertEquals('Enhanced checks', [SELECT Service_Flag__c FROM Account WHERE Source_Application__c = :application.Id].Service_Flag__c);
    }

    @isTest
    static void manualReviewAlwaysGetsEnhancedChecks() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings');
        ApplicationForm application = approvedApplication('Priority', 'Manual Review', savings.Id);

        Test.startTest();
        CustomerSetupService.setUp(new Set<Id>{ application.Id });
        Test.stopTest();
        assertNoSetupError(application.Id);

        System.assertEquals('Enhanced checks', [SELECT Service_Flag__c FROM Account WHERE Source_Application__c = :application.Id].Service_Flag__c);
    }

    @isTest
    static void failureRollsBackEverything() {
        // No product chosen -> step 2 fails after step 1 already inserted the customer
        ApplicationForm application = approvedApplication('Priority', 'Match', null);

        Test.startTest();
        CustomerSetupService.setUp(new Set<Id>{ application.Id });
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Account WHERE Source_Application__c = :application.Id], 'Customer insert was rolled back');
        System.assertEquals(0, [SELECT COUNT() FROM FinancialAccount], 'No half-created account');
        ApplicationForm result = [SELECT Customer_Setup_Done__c, Setup_Error__c FROM ApplicationForm WHERE Id = :application.Id];
        System.assertEquals(false, result.Customer_Setup_Done__c);
        System.assert(result.Setup_Error__c.contains('no product'), 'Error is saved on the application');
        System.assertEquals(1, [SELECT COUNT() FROM Integration_Log__c WHERE Service_Name__c = 'Customer Setup' AND Application_Form__c = :application.Id], 'Error is logged');
    }

    @isTest
    static void runningTwiceDoesNotCreateDuplicates() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings');
        ApplicationForm application = approvedApplication('Priority', 'Match', savings.Id);

        Test.startTest();
        CustomerSetupService.setUp(new Set<Id>{ application.Id });
        CustomerSetupService.setUp(new Set<Id>{ application.Id });
        Test.stopTest();
        assertNoSetupError(application.Id);

        System.assertEquals(1, [SELECT COUNT() FROM Account WHERE Source_Application__c = :application.Id]);
        System.assertEquals(1, [SELECT COUNT() FROM FinancialAccountBalance], 'Only one balance row');
    }

    @isTest
    static void accountTypeMapping() {
        System.assertEquals('Checking', CustomerSetupService.getFinancialAccountType('Current'));
        System.assertEquals('Savings', CustomerSetupService.getFinancialAccountType('Savings'));
        System.assertEquals('Savings', CustomerSetupService.getFinancialAccountType('Salary'));
        System.assertEquals('Savings', CustomerSetupService.getFinancialAccountType(null));
    }

    @isTest
    static void notApprovedApplicationIsIgnored() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings');
        ApplicationForm application = BD360TestData.createApplication('Wait', 'Ing', 'ABCPW5555A', 'Salaried', 1000, 'Under Review', savings.Id);

        Test.startTest();
        CustomerSetupService.setUp(new Set<Id>{ application.Id });
        Test.stopTest();

        System.assertEquals(0, [SELECT COUNT() FROM Account WHERE Source_Application__c = :application.Id]);
    }
}
