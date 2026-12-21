/**
 * Tests for NexoraPayService, NexoraPayController and NexoraPayRestService (Nexora Pay, plan story PAY-QR).
 * Three synthetic customers, each with a portal user and one account:
 *   Priya  - Rs 10,000   - normal customer (limit Rs 1,00,000)
 *   Kavya  - Rs 5,000    - normal customer
 *   Raj    - Rs 20,00,000 - PEP customer (limit Rs 10,00,000)
 */
@IsTest
private class NexoraPayServiceTest {

    private static final String CUSTOMER_PROFILE = 'BD360 Customer Portal User';

    @TestSetup
    static void setup() {
        // Portal users need an owner with a role, so make an admin with a role first
        UserRole role = new UserRole(Name = 'BD360 Nexora Pay Test Role');
        insert role;
        User admin = makeUser([SELECT Id FROM Profile WHERE Name = 'System Administrator'].Id, 'npadmin', null);
        admin.UserRoleId = role.Id;
        insert admin;

        System.runAs(admin) {
            // Raj opened his account with an application that was flagged PEP
            ApplicationForm pepApplication = new ApplicationForm(UsageType = 'DepositOrigination', Status__c = 'Draft',
                Identity_Type__c = 'PAN', Identity_Number__c = 'ABCPN1234P', PEP_Flag__c = true);
            insert pepApplication;

            Id personRt = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName()
                .get('PersonAccount').getRecordTypeId();
            Account priya = new Account(RecordTypeId = personRt, FirstName = 'Priya', LastName = 'Paytest',
                PersonEmail = 'priya.nxpay@nexorabank.example');
            Account kavya = new Account(RecordTypeId = personRt, FirstName = 'Kavya', LastName = 'Menontest',
                PersonEmail = 'kavya.nxpay@nexorabank.example');
            Account raj = new Account(RecordTypeId = personRt, FirstName = 'Raj', LastName = 'Peptest',
                PersonEmail = 'raj.nxpay@nexorabank.example', Source_Application__c = pepApplication.Id);
            insert new List<Account>{ priya, kavya, raj };

            Id profileId = [SELECT Id FROM Profile WHERE Name = :CUSTOMER_PROFILE].Id;
            Map<Id, Account> contacts = new Map<Id, Account>([
                SELECT Id, PersonContactId FROM Account WHERE Id IN (:priya.Id, :kavya.Id, :raj.Id)]);
            insert new List<User>{
                makeUser(profileId, 'nxpriya', contacts.get(priya.Id).PersonContactId),
                makeUser(profileId, 'nxkavya', contacts.get(kavya.Id).PersonContactId),
                makeUser(profileId, 'nxraj', contacts.get(raj.Id).PersonContactId)
            };

            FinancialAccount priyaFa = newAccount('Priya Savings', 'NXB-NXPAY-0001');
            FinancialAccount kavyaFa = newAccount('Kavya Savings', 'NXB-NXPAY-0002');
            FinancialAccount rajFa = newAccount('Raj Savings', 'NXB-NXPAY-0003');
            FinancialAccount closedFa = newAccount('Closed Savings', 'NXB-NXPAY-0004');
            closedFa.Status = 'Closed';
            insert new List<FinancialAccount>{ priyaFa, kavyaFa, rajFa, closedFa };

            insert new List<FinancialAccountParty>{
                new FinancialAccountParty(FinancialAccountId = priyaFa.Id, AccountId = priya.Id, Role = 'Owner'),
                new FinancialAccountParty(FinancialAccountId = kavyaFa.Id, AccountId = kavya.Id, Role = 'Owner'),
                new FinancialAccountParty(FinancialAccountId = rajFa.Id, AccountId = raj.Id, Role = 'Owner'),
                new FinancialAccountParty(FinancialAccountId = closedFa.Id, AccountId = kavya.Id, Role = 'Owner')
            };
            // Opening deposits: flow BD360_Transaction_Balance creates the Available Balance rows from them
            insert new List<FinancialAccountTransaction>{
                openingDeposit(priyaFa.Id, 10000),
                openingDeposit(kavyaFa.Id, 5000),
                openingDeposit(rajFa.Id, 2000000)
            };

            // Kavya, Raj and the closed account already have Pay IDs (as if their QR had been opened)
            NexoraPayService.assignPayIds(new List<FinancialAccount>{ kavyaFa, rajFa, closedFa });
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
    private static FinancialAccount newAccount(String name, String accountNumber) {
        return new FinancialAccount(Name = name, FinancialAccountNumber = accountNumber, Type = 'Savings', Status = 'Active');
    }
    private static FinancialAccountTransaction openingDeposit(Id faId, Decimal amount) {
        return new FinancialAccountTransaction(FinancialAccountId = faId, Amount = amount, TransactionDate = System.now(),
            DebitCreditIndicator = 'Credit', Is_Fee__c = false, Description = 'Opening deposit');
    }
    private static User userNamed(String alias) {
        return [SELECT Id FROM User WHERE LastName = :alias LIMIT 1];
    }
    private static FinancialAccount accountNamed(String name) {
        return [SELECT Id, Nexora_Pay_Id__c FROM FinancialAccount WHERE Name = :name LIMIT 1];
    }
    private static Decimal balanceOf(Id faId) {
        return [SELECT Amount FROM FinancialAccountBalance
                WHERE FinancialAccountId = :faId AND Type = 'Available Balance' LIMIT 1].Amount;
    }
    /** Runs a portal transfer and returns the error message, or null when it worked. */
    private static String portalError(Id fromId, String payId, Decimal amount) {
        try {
            NexoraPayController.sendMoney(fromId, payId, amount, null);
        } catch (AuraHandledException e) {
            return e.getMessage();
        }
        return null;
    }
    private static void setupRest(String method, String body, String payId) {
        RestRequest req = new RestRequest();
        req.requestURI = '/services/apexrest/bd360/nexorapay';
        req.httpMethod = method;
        if (payId != null) req.addParameter('payId', payId);
        if (body != null) req.requestBody = Blob.valueOf(body);
        RestContext.request = req;
        RestContext.response = new RestResponse();
    }
    private static Map<String, Object> restBody() {
        return (Map<String, Object>) JSON.deserializeUntyped(RestContext.response.responseBody.toString());
    }

    // ---------------- My QR codes ----------------
    @IsTest
    static void myPayInfoGivesEachAccountAStablePayIdAndQr() {
        NexoraPayService.MyPayInfo first;
        NexoraPayService.MyPayInfo second;
        System.runAs(userNamed('nxpriya')) {
            first = NexoraPayController.getMyPayInfo();
            second = NexoraPayController.getMyPayInfo();
        }
        Assert.areEqual(1, first.accounts.size(), 'Priya owns one active account');
        NexoraPayService.MyAccount account = first.accounts[0];
        Assert.isTrue(Pattern.matches('NXPAY-[A-Z0-9]{8}', account.payId), 'Pay ID format: ' + account.payId);
        Assert.areEqual('nexorapay://pay?id=' + account.payId, account.qrText);
        Assert.areEqual('•••• 0001', account.maskedNumber);
        Assert.areEqual(10000, account.balance);
        Assert.areEqual(account.payId, second.accounts[0].payId, 'The Pay ID must not change');
        Assert.areEqual(account.payId, accountNamed('Priya Savings').Nexora_Pay_Id__c, 'Pay ID saved on the account');
        Assert.areEqual(100000, first.transferLimit);
        Assert.areEqual('₹1,00,000', first.transferLimitText);
    }

    @IsTest
    static void closedAccountsAreNotListed() {
        NexoraPayService.MyPayInfo info;
        System.runAs(userNamed('nxkavya')) {
            info = NexoraPayController.getMyPayInfo();
        }
        Assert.areEqual(1, info.accounts.size(), 'Only the active account is shown');
        Assert.areEqual('Kavya Savings', info.accounts[0].name);
    }

    // ---------------- Scan: who am I paying? ----------------
    @IsTest
    static void findPayeeShowsOnlyMaskedDetails() {
        String kavyaPayId = accountNamed('Kavya Savings').Nexora_Pay_Id__c;
        NexoraPayService.Payee fromQr;
        NexoraPayService.Payee typed;
        System.runAs(userNamed('nxpriya')) {
            fromQr = NexoraPayController.findPayee('nexorapay://pay?id=' + kavyaPayId);
            // typed loosely: lower case with a space in the middle
            typed = NexoraPayController.findPayee(' ' + kavyaPayId.toLowerCase().left(8) + ' ' + kavyaPayId.toLowerCase().substring(8));
        }
        Assert.areEqual('Kavya M.', fromQr.displayName);
        Assert.areEqual('•••• 0002', fromQr.maskedNumber);
        Assert.areEqual('Savings', fromQr.accountType);
        Assert.areEqual(kavyaPayId, typed.payId);
    }

    @IsTest
    static void findPayeeRejectsUnknownBadAndClosed() {
        String closedPayId = accountNamed('Closed Savings').Nexora_Pay_Id__c;
        List<String> messages = new List<String>();
        System.runAs(userNamed('nxpriya')) {
            for (String input : new List<String>{ 'hello', 'NXPAY-ZZZZZZZZ', closedPayId, null }) {
                try {
                    NexoraPayController.findPayee(input);
                    messages.add('no error');
                } catch (AuraHandledException e) {
                    messages.add(e.getMessage());
                }
            }
        }
        Assert.areEqual('This is not a Nexora Pay QR code or Pay ID.', messages[0]);
        Assert.areEqual('No active Nexora Bank account was found for this QR code.', messages[1]);
        Assert.areEqual('No active Nexora Bank account was found for this QR code.', messages[2]);
        Assert.areEqual('This is not a Nexora Pay QR code or Pay ID.', messages[3]);
    }

    // ---------------- Send money ----------------
    @IsTest
    static void transferDebitsSenderAndCreditsReceiver() {
        Id priyaFa = accountNamed('Priya Savings').Id;
        FinancialAccount kavyaFa = accountNamed('Kavya Savings');
        NexoraPayService.TransferResult result;
        Test.startTest();
        System.runAs(userNamed('nxpriya')) {
            result = NexoraPayController.sendMoney(priyaFa, 'nexorapay://pay?id=' + kavyaFa.Nexora_Pay_Id__c, 1500, 'Lunch');
        }
        Test.stopTest();

        Assert.areEqual(8500, balanceOf(priyaFa), 'Sender balance goes down');
        Assert.areEqual(6500, balanceOf(kavyaFa.Id), 'Receiver balance goes up');
        Assert.areEqual(8500, result.newBalance);
        Assert.areEqual(1500, result.amount);
        Assert.areEqual('Kavya M.', result.payeeName);
        Assert.isTrue(result.reference.startsWith('NXP'), 'Reference: ' + result.reference);

        List<FinancialAccountTransaction> rows = [
            SELECT FinancialAccountId, Amount, DebitCreditIndicator, Status, Description
            FROM FinancialAccountTransaction WHERE Nexora_Pay_Ref__c = :result.reference
            ORDER BY DebitCreditIndicator];
        Assert.areEqual(2, rows.size(), 'One Debit and one Credit with the same reference');
        Assert.areEqual('Credit', rows[0].DebitCreditIndicator);
        Assert.areEqual(kavyaFa.Id, rows[0].FinancialAccountId);
        Assert.areEqual('Nexora Pay from Priya P. (•••• 0001) - Lunch (Portal)', rows[0].Description);
        Assert.areEqual('Debit', rows[1].DebitCreditIndicator);
        Assert.areEqual(priyaFa, rows[1].FinancialAccountId);
        Assert.areEqual(result.debitTransactionId, rows[1].Id);
        Assert.areEqual('Nexora Pay to Kavya M. (•••• 0002) - Lunch (Portal)', rows[1].Description);
        Assert.areEqual('Booked', rows[1].Status);
    }

    @IsTest
    static void transferBlocksBadInput() {
        Id priyaFa = accountNamed('Priya Savings').Id;
        Id kavyaFaId = accountNamed('Kavya Savings').Id;
        String kavyaPayId = accountNamed('Kavya Savings').Nexora_Pay_Id__c;
        String priyaPayId;
        System.runAs(userNamed('nxpriya')) {
            priyaPayId = NexoraPayController.getMyPayInfo().accounts[0].payId;
            Assert.areEqual('Please choose the account to send money from.', portalError(null, kavyaPayId, 100));
            Assert.areEqual('This is not a Nexora Pay QR code or Pay ID.', portalError(priyaFa, 'abc', 100));
            Assert.areEqual('Amount must be more than zero.', portalError(priyaFa, kavyaPayId, 0));
            Assert.areEqual('Amount must be more than zero.', portalError(priyaFa, kavyaPayId, null));
            Assert.areEqual('A single Nexora Pay transfer cannot be more than ₹1,00,000.', portalError(priyaFa, kavyaPayId, 150000));
            Assert.areEqual('Insufficient balance. Available: ₹10,000', portalError(priyaFa, kavyaPayId, 20000));
            Assert.areEqual('You can only send money from your own account.', portalError(kavyaFaId, kavyaPayId, 100));
            Assert.areEqual('You cannot send money to the same account.', portalError(priyaFa, priyaPayId, 100));
            Assert.areEqual('No active Nexora Bank account was found for this QR code.', portalError(priyaFa, 'NXPAY-ZZZZZZZZ', 100));
        }
        Assert.areEqual(10000, balanceOf(priyaFa), 'Nothing was taken');
        Assert.areEqual(5000, balanceOf(kavyaFaId), 'Nothing was added');
    }

    @IsTest
    static void pepCustomerCanSendUpToTenLakh() {
        Id rajFa = accountNamed('Raj Savings').Id;
        Id kavyaFaId = accountNamed('Kavya Savings').Id;
        String kavyaPayId = accountNamed('Kavya Savings').Nexora_Pay_Id__c;
        NexoraPayService.MyPayInfo info;
        String tooMuch;
        Test.startTest();
        System.runAs(userNamed('nxraj')) {
            info = NexoraPayController.getMyPayInfo();
            NexoraPayController.sendMoney(rajFa, kavyaPayId, 500000, null);
            tooMuch = portalError(rajFa, kavyaPayId, 1000001);
        }
        Test.stopTest();
        Assert.areEqual(1000000, info.transferLimit);
        Assert.areEqual('₹10,00,000', info.transferLimitText);
        Assert.areEqual(1500000, balanceOf(rajFa));
        Assert.areEqual(505000, balanceOf(kavyaFaId));
        Assert.areEqual('A single Nexora Pay transfer cannot be more than ₹10,00,000.', tooMuch);
    }

    @IsTest
    static void unexpectedErrorRollsBackBothSides() {
        Id priyaFa = accountNamed('Priya Savings').Id;
        FinancialAccount kavyaFa = accountNamed('Kavya Savings');
        Integer rowsBefore = [SELECT COUNT() FROM FinancialAccountTransaction];
        String message;
        NexoraPayService.simulateUnexpectedError = true;
        System.runAs(userNamed('nxpriya')) {
            message = portalError(priyaFa, kavyaFa.Nexora_Pay_Id__c, 500);
        }
        Assert.areEqual('Something went wrong. No money was sent. Please try again.', message);
        Assert.areEqual(rowsBefore, [SELECT COUNT() FROM FinancialAccountTransaction], 'No transaction kept');
        Assert.areEqual(10000, balanceOf(priyaFa));
        Assert.areEqual(5000, balanceOf(kavyaFa.Id));
    }

    @IsTest
    static void staffUsersCannotUseNexoraPay() {
        String message;
        try {
            NexoraPayController.getMyPayInfo(); // test runs as the admin, who is not a customer
        } catch (AuraHandledException e) {
            message = e.getMessage();
        }
        Assert.areEqual('Only Nexora Bank customers can make payments.', message);
    }

    // ---------------- Mobile app (REST) ----------------
    @IsTest
    static void restGetReturnsMyAccountsAndPayee() {
        String kavyaPayId = accountNamed('Kavya Savings').Nexora_Pay_Id__c;
        Map<String, Object> mine;
        Map<String, Object> payee;
        Integer badStatus;
        System.runAs(userNamed('nxpriya')) {
            setupRest('GET', null, null);
            NexoraPayRestService.getInfo();
            mine = restBody();

            setupRest('GET', null, kavyaPayId);
            NexoraPayRestService.getInfo();
            payee = (Map<String, Object>) restBody().get('payee');

            setupRest('GET', null, 'NXPAY-ZZZZZZZZ');
            NexoraPayRestService.getInfo();
            badStatus = RestContext.response.statusCode;
        }
        Assert.areEqual(1, ((List<Object>) mine.get('accounts')).size());
        Assert.areEqual(100000, (Decimal) mine.get('transferLimit'));
        Assert.areEqual('Kavya M.', payee.get('displayName'));
        Assert.areEqual(404, badStatus);

        // a staff user (the admin running the test) is refused
        setupRest('GET', null, null);
        NexoraPayRestService.getInfo();
        Assert.areEqual(403, RestContext.response.statusCode);
    }

    @IsTest
    static void restPostSendsMoneyAndLogsEveryCall() {
        Id priyaFa = accountNamed('Priya Savings').Id;
        String kavyaPayId = accountNamed('Kavya Savings').Nexora_Pay_Id__c;
        List<Integer> statuses = new List<Integer>();
        Map<String, Object> success;
        Test.startTest();
        System.runAs(userNamed('nxpriya')) {
            setupRest('POST', JSON.serialize(new Map<String, Object>{
                'fromAccountId' => priyaFa, 'payId' => kavyaPayId, 'amount' => 2000, 'note' => 'Rent share' }), null);
            NexoraPayRestService.sendMoney();
            statuses.add(RestContext.response.statusCode);
            success = restBody();

            setupRest('POST', JSON.serialize(new Map<String, Object>{
                'fromAccountId' => priyaFa, 'payId' => kavyaPayId, 'amount' => 999999 }), null);
            NexoraPayRestService.sendMoney();
            statuses.add(RestContext.response.statusCode);

            setupRest('POST', '{not json', null);
            NexoraPayRestService.sendMoney();
            statuses.add(RestContext.response.statusCode);

            NexoraPayService.simulateUnexpectedError = true;
            setupRest('POST', JSON.serialize(new Map<String, Object>{
                'fromAccountId' => priyaFa, 'payId' => kavyaPayId, 'amount' => 100 }), null);
            NexoraPayRestService.sendMoney();
            statuses.add(RestContext.response.statusCode);
            NexoraPayService.simulateUnexpectedError = false;
        }
        // a staff user (the admin running the test) is refused
        setupRest('POST', JSON.serialize(new Map<String, Object>{
            'fromAccountId' => priyaFa, 'payId' => kavyaPayId, 'amount' => 100 }), null);
        NexoraPayRestService.sendMoney();
        statuses.add(RestContext.response.statusCode);
        Test.stopTest();

        Assert.areEqual(new List<Integer>{ 201, 400, 400, 500, 403 }, statuses);
        Assert.areEqual('SUCCESS', success.get('status'));
        Assert.areEqual('Kavya M.', success.get('payeeName'));
        Assert.areEqual(8000, balanceOf(priyaFa), 'Only the first call moved money');
        Assert.areEqual(7000, balanceOf(accountNamed('Kavya Savings').Id));

        List<Integer> logged = new List<Integer>();
        for (Integration_Log__c log : [SELECT Status_Code__c FROM Integration_Log__c
                                       WHERE Service_Name__c = 'Nexora Pay' ORDER BY CreatedDate, Id]) {
            logged.add(log.Status_Code__c.intValue());
        }
        Assert.areEqual(5, logged.size(), 'One log row per POST');
    }

    // ---------------- small helpers ----------------
    @IsTest
    static void formattingHelpers() {
        Assert.areEqual('₹999', NexoraPayService.inr(999));
        Assert.areEqual('₹1,25,000.50', NexoraPayService.inr(125000.5));
        Assert.areEqual('₹10,00,000', NexoraPayService.inr(1000000));
        Assert.areEqual('₹0', NexoraPayService.inr(null));
        Assert.areEqual('-₹1,500', NexoraPayService.inr(-1500));
        Assert.areEqual('•••• 0077', NexoraPayService.maskNumber('NXB-AF-00000077'));
        Assert.areEqual('•••• ', NexoraPayService.maskNumber(null));
        NexoraPayService.assignPayIds(null); // nothing to do, no error
    }
}
