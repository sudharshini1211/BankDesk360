/**
 * Tests for PaymentService, PaymentController and PaymentRestService.
 * Priya owns one account with INR 10,000. "Other Customer" owns a
 * second account that Priya must NOT be able to pay from.
 */
@IsTest
private class PaymentServiceTest {

    private static final String CUSTOMER_PROFILE = 'BD360 Customer Portal User';

    @TestSetup
    static void setup() {
        // Portal users need an owner with a role, so make an admin with a role first
        UserRole role = new UserRole(Name = 'BD360 Payment Test Role');
        insert role;
        User admin = makeUser([SELECT Id FROM Profile WHERE Name = 'System Administrator'].Id,
                              'payadmin', null);
        admin.UserRoleId = role.Id;
        insert admin;

        System.runAs(admin) {
            Id personRt = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName()
                .get('PersonAccount').getRecordTypeId();
            Account priya = new Account(RecordTypeId = personRt, FirstName = 'Priya',
                LastName = 'PayTest', PersonEmail = 'priya.paytest@nexorabank.example');
            Account other = new Account(RecordTypeId = personRt, FirstName = 'Other',
                LastName = 'Customer', PersonEmail = 'other.paytest@nexorabank.example');
            insert new List<Account>{ priya, other };

            Id contactId = [SELECT PersonContactId FROM Account WHERE Id = :priya.Id].PersonContactId;
            User portalUser = makeUser([SELECT Id FROM Profile WHERE Name = :CUSTOMER_PROFILE].Id,
                                       'priyapay', contactId);
            insert portalUser;

            // FinancialAccountNumber and Type are required in the org
            FinancialAccount priyaFa = new FinancialAccount(Name = 'Priya Savings',
                FinancialAccountNumber = 'NXB-PAYTEST-0001', Type = 'Savings', Status = 'Active');
            FinancialAccount otherFa = new FinancialAccount(Name = 'Other Savings',
                FinancialAccountNumber = 'NXB-PAYTEST-0002', Type = 'Savings', Status = 'Active');
            insert new List<FinancialAccount>{ priyaFa, otherFa };

            insert new List<FinancialAccountParty>{
                new FinancialAccountParty(FinancialAccountId = priyaFa.Id,
                    AccountId = priya.Id, Role = PaymentService.OWNER_ROLE),
                new FinancialAccountParty(FinancialAccountId = otherFa.Id,
                    AccountId = other.Id, Role = PaymentService.OWNER_ROLE)
            };
            // Opening deposits: flow BD360_Transaction_Balance creates the Available Balance rows from them
            insert new List<FinancialAccountTransaction>{
                new FinancialAccountTransaction(FinancialAccountId = priyaFa.Id, Amount = 10000,
                    TransactionDate = System.now(), DebitCreditIndicator = 'Credit', Is_Fee__c = false,
                    Description = 'Opening deposit'),
                new FinancialAccountTransaction(FinancialAccountId = otherFa.Id, Amount = 5000,
                    TransactionDate = System.now(), DebitCreditIndicator = 'Credit', Is_Fee__c = false,
                    Description = 'Opening deposit')
            };
        }
    }

    // ---------------- helpers ----------------
    private static User makeUser(Id profileId, String alias, Id contactId) {
        String unique = alias + DateTime.now().getTime() + Crypto.getRandomInteger();
        return new User(
            ProfileId = profileId, ContactId = contactId,
            LastName = alias, Alias = alias.left(8),
            Email = alias + '@nexorabank.example',
            Username = unique.replace('-', '') + '@nexorabank.bd360.test',
            TimeZoneSidKey = 'Asia/Kolkata', LocaleSidKey = 'en_IN',
            EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'
        );
    }
    private static User portalUser() {
        return [SELECT Id FROM User WHERE LastName = 'priyapay' LIMIT 1];
    }
    private static Id priyaAccountId() {
        return [SELECT Id FROM FinancialAccount WHERE Name = 'Priya Savings' LIMIT 1].Id;
    }
    private static Id otherAccountId() {
        return [SELECT Id FROM FinancialAccount WHERE Name = 'Other Savings' LIMIT 1].Id;
    }
    private static Decimal balanceOf(Id faId) {
        return [SELECT Amount FROM FinancialAccountBalance WHERE FinancialAccountId = :faId LIMIT 1].Amount;
    }
    private static String portalError(Id faId, Decimal amount, String payee) {
        try {
            PaymentController.makePayment(faId, amount, payee, null);
        } catch (AuraHandledException e) {
            return e.getMessage();
        }
        return null;
    }
    private static void setupRest(String method, String body) {
        RestRequest req = new RestRequest();
        req.requestURI = '/services/apexrest/bd360/payments';
        req.httpMethod = method;
        if (body != null) req.requestBody = Blob.valueOf(body);
        RestContext.request = req;
        RestContext.response = new RestResponse();
    }

    // ---------------- Experience site (LWC controller) ----------------
    @IsTest
    static void portalPaymentCreatesTransactionAndReducesBalance() {
        Id faId = priyaAccountId();
        PaymentService.PaymentResult result;
        Test.startTest();
        System.runAs(portalUser()) {
            result = PaymentController.makePayment(faId, 1500, 'BESCOM', 'December bill');
        }
        Test.stopTest();

        FinancialAccountTransaction txn = [
            SELECT Amount, DebitCreditIndicator, Status, Description, FinancialAccountId
            FROM FinancialAccountTransaction WHERE Id = :result.transactionId];
        System.assertEquals(1500, txn.Amount);
        System.assertEquals(PaymentService.TXN_TYPE_DEBIT, txn.DebitCreditIndicator);
        System.assertEquals(PaymentService.TXN_STATUS_BOOKED, txn.Status);
        System.assert(txn.Description.contains('BESCOM'), 'Description should name the payee');
        System.assert(txn.Description.contains('(Portal)'), 'Description should name the channel');
        System.assertEquals(8500, balanceOf(faId));
        System.assertEquals(8500, result.newBalance);
    }

    @IsTest
    static void portalShowsOnlyMyAccounts() {
        List<PaymentService.AccountOption> options;
        System.runAs(portalUser()) {
            options = PaymentController.getMyAccounts();
        }
        System.assertEquals(1, options.size());
        System.assertEquals('Priya Savings', options[0].name);
        System.assertEquals(10000, options[0].balance);
    }

    @IsTest
    static void portalBlocksBadPayments() {
        Id mine = priyaAccountId();
        Id notMine = otherAccountId();
        System.runAs(portalUser()) {
            System.assert(portalError(mine, 20000, 'BESCOM').startsWith('Insufficient balance'));
            System.assertEquals('You can only pay from your own account.', portalError(notMine, 100, 'BESCOM'));
            System.assertEquals('Amount must be more than zero.', portalError(mine, 0, 'BESCOM'));
            System.assertEquals('Please enter who you are paying.', portalError(mine, 100, ' '));
            System.assertEquals('Please choose an account to pay from.', portalError(null, 100, 'BESCOM'));
            System.assert(portalError(mine, 200000, 'BESCOM').startsWith('A single payment cannot'));
        }
        System.assertEquals(10000, balanceOf(mine), 'Balance must not change on failed payments');
        System.assertEquals(5000, balanceOf(notMine));
        System.assertEquals(0, [SELECT COUNT() FROM FinancialAccountTransaction WHERE FinancialAccountId = :mine AND DebitCreditIndicator = 'Debit']);
    }

    @IsTest
    static void staffUserCannotPay() {
        // Running test user is internal (no AccountId)
        System.assertEquals('Only Nexora Bank customers can make payments.',
                            portalError(priyaAccountId(), 100, 'BESCOM'));
        Boolean failed = false;
        try {
            PaymentController.getMyAccounts();
        } catch (AuraHandledException e) {
            failed = true;
        }
        System.assert(failed, 'Staff user should not get customer accounts');
    }

    @IsTest
    static void portalUnexpectedErrorShowsFriendlyMessage() {
        Id faId = priyaAccountId();
        PaymentService.simulateUnexpectedError = true;
        System.runAs(portalUser()) {
            System.assertEquals('Something went wrong. Your account was not charged. Please try again.',
                                portalError(faId, 100, 'BESCOM'));
        }
    }

    @IsTest
    static void portalBlocksAccountWithoutBalanceRow() {
        Id faId = priyaAccountId();
        delete [SELECT Id FROM FinancialAccountBalance WHERE FinancialAccountId = :faId];
        System.runAs(portalUser()) {
            System.assertEquals('No balance found for this account. Please contact the bank.',
                                portalError(faId, 100, 'BESCOM'));
        }
    }

    // ---------------- Mobile app (REST) ----------------
    @IsTest
    static void restPaymentSucceedsAndIsLogged() {
        Id faId = priyaAccountId();
        String body = JSON.serialize(new Map<String, Object>{
            'financialAccountId' => faId, 'amount' => 2500, 'payee' => 'Airtel', 'note' => 'Recharge' });
        Test.startTest();
        System.runAs(portalUser()) {
            setupRest('POST', body);
            PaymentRestService.makePayment();
        }
        Test.stopTest();

        System.assertEquals(201, RestContext.response.statusCode);
        Map<String, Object> res = (Map<String, Object>) JSON.deserializeUntyped(
            RestContext.response.responseBody.toString());
        System.assertEquals('SUCCESS', res.get('status'));
        System.assertEquals(7500, balanceOf(faId));
        System.assert([SELECT Description FROM FinancialAccountTransaction
                       WHERE FinancialAccountId = :faId AND DebitCreditIndicator = 'Debit' LIMIT 1].Description.contains('(Mobile App)'));
        Integration_Log__c log = [SELECT Success__c, Status_Code__c FROM Integration_Log__c LIMIT 1];
        System.assertEquals(true, log.Success__c);
        System.assertEquals(201, log.Status_Code__c);
    }

    @IsTest
    static void restRejectsBadRequestsAndLogsThem() {
        Id faId = priyaAccountId();
        System.runAs(portalUser()) {
            setupRest('POST', JSON.serialize(new Map<String, Object>{
                'financialAccountId' => faId, 'amount' => 0, 'payee' => 'Airtel' }));
            PaymentRestService.makePayment();
            System.assertEquals(400, RestContext.response.statusCode);

            setupRest('POST', '{ not json');
            PaymentRestService.makePayment();
            System.assertEquals(400, RestContext.response.statusCode);
        }
        System.assertEquals(10000, balanceOf(faId));
        System.assertEquals(2, [SELECT COUNT() FROM Integration_Log__c WHERE Success__c = false]);
    }

    @IsTest
    static void restUnexpectedErrorRollsBackAndIsLogged() {
        Id faId = priyaAccountId();
        PaymentService.simulateUnexpectedError = true;
        System.runAs(portalUser()) {
            setupRest('POST', JSON.serialize(new Map<String, Object>{
                'financialAccountId' => faId, 'amount' => 300, 'payee' => 'Airtel' }));
            PaymentRestService.makePayment();
        }
        System.assertEquals(500, RestContext.response.statusCode);
        System.assertEquals(10000, balanceOf(faId), 'Nothing is charged on an unexpected error');
        System.assertEquals(0, [SELECT COUNT() FROM FinancialAccountTransaction WHERE FinancialAccountId = :faId AND DebitCreditIndicator = 'Debit'],
                            'The inserted transaction is rolled back');
        Integration_Log__c log = [SELECT Success__c, Status_Code__c, Service_Name__c FROM Integration_Log__c LIMIT 1];
        System.assertEquals(false, log.Success__c);
        System.assertEquals(500, log.Status_Code__c);
        System.assertEquals('Payments', log.Service_Name__c);
    }

    @IsTest
    static void restReturnsMyAccounts() {
        System.runAs(portalUser()) {
            setupRest('GET', null);
            PaymentRestService.getAccounts();
        }
        System.assertEquals(200, RestContext.response.statusCode);
        System.assert(RestContext.response.responseBody.toString().contains('Priya Savings'));
    }

    @IsTest
    static void restBlocksStaffUser() {
        setupRest('GET', null);
        PaymentRestService.getAccounts();
        System.assertEquals(403, RestContext.response.statusCode);
    }
}
