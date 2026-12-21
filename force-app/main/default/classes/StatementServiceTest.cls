/**
 * Tests for StatementService (instant PDF statement). Synthetic data only (@nexorabank.example).
 * The tests run as an internal user, so they set StatementService.testCustomerId to act as the customer.
 */
@isTest
private class StatementServiceTest {

    /** A customer with a birth date and mobile, so a password can be built (1996 + 0001). */
    private static Account makeCustomer() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');   // 5000 opening deposit today
        update new Account(Id = customer.Id, PersonBirthdate = Date.newInstance(1996, 4, 12), Phone = '+91 90000 00001');
        return customer;
    }

    @isTest
    static void statementHasBalancesLinesAndPassword() {
        Account customer = makeCustomer();
        Id financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        insert new List<FinancialAccountTransaction>{
            // before the period: becomes the opening balance
            new FinancialAccountTransaction(FinancialAccountId = financialAccountId, Amount = 1000, DebitCreditIndicator = 'Credit',
                TransactionDate = System.now().addDays(-20), Description = 'Salary'),
            // inside the period
            new FinancialAccountTransaction(FinancialAccountId = financialAccountId, Amount = 300, DebitCreditIndicator = 'Debit',
                TransactionDate = System.now().addDays(-2), Description = 'Electricity bill')
        };
        BD360TestData.createFee(customer.Id);   // 200 debit today
        StatementService.testCustomerId = customer.Id;

        Test.startTest();
        StatementService.Statement statement = StatementService.getStatement(financialAccountId, Date.today().addDays(-10), Date.today());
        Test.stopTest();

        Assert.areEqual('19960001', statement.password, 'birth year + last 4 digits of the mobile');
        Assert.areEqual('Priya Sharma', statement.customerName);
        Assert.areEqual('••••••0001', statement.maskedMobile);
        Assert.isTrue(statement.maskedAccountNumber.startsWith('•••• •••• •••• '), 'account number masked');
        Assert.areEqual(1000, statement.openingBalance, 'salary before the period');
        Assert.areEqual(3, statement.lines.size(), 'bill, opening deposit and fee');
        Assert.areEqual(5000, statement.totalCredits);
        Assert.areEqual(500, statement.totalDebits);
        Assert.areEqual(5500, statement.closingBalance, '1000 + 5000 - 300 - 200');
        Assert.areEqual(statement.closingBalance, statement.lines[2].balance, 'running balance ends at the closing balance');
        Assert.areEqual('Electricity bill', statement.lines[0].description, 'oldest first');
        Assert.areEqual(300, statement.lines[0].debit);
        Assert.isNull(statement.lines[0].credit);
        Assert.isTrue(statement.lines[0].reference.startsWith('NXB-'));
        Assert.isTrue(statement.fileName.endsWith('.pdf'));
        Assert.isFalse(statement.isTruncated);
        Assert.areEqual('Nexora Bank', statement.bankName);
    }

    @isTest
    static void otherCustomersAccountIsRefused() {
        Account priya = makeCustomer();
        Account neha = BD360TestData.createCustomer('Neha', 'Verma', 'Priority');
        StatementService.testCustomerId = priya.Id;
        try {
            StatementService.getStatement(BD360TestData.getFinancialAccountId(neha.Id), Date.today().addDays(-5), Date.today());
            Assert.fail('Another customer\'s account must be refused');
        } catch (AuraHandledException error) {
            Assert.areEqual('Choose one of your accounts.', error.getMessage());
        }
    }

    @isTest
    static void missingBirthDateOrMobileIsRefused() {
        Account customer = BD360TestData.createCustomer('Arun', 'Iyer', 'Priority');
        update new Account(Id = customer.Id, PersonBirthdate = null, Phone = null);
        StatementService.testCustomerId = customer.Id;
        try {
            StatementService.getStatement(BD360TestData.getFinancialAccountId(customer.Id), Date.today().addDays(-5), Date.today());
            Assert.fail('No password possible, so no statement');
        } catch (AuraHandledException error) {
            Assert.isTrue(error.getMessage().contains('date of birth or mobile number is missing'), error.getMessage());
        }
    }

    @isTest
    static void notLoggedInIsRefused() {
        // Internal user without a test customer: no portal account
        try {
            StatementService.getStatement(null, Date.today(), Date.today());
            Assert.fail('Must be logged in');
        } catch (AuraHandledException error) {
            Assert.isTrue(error.getMessage().contains('log in'), error.getMessage());
        }
    }

    @isTest
    static void periodRules() {
        Assert.areEqual('Choose the From and To dates.', periodError(null, Date.today()));
        Assert.areEqual('The From date must be on or before the To date.', periodError(Date.today(), Date.today().addDays(-1)));
        Assert.areEqual('The To date cannot be in the future.', periodError(Date.today(), Date.today().addDays(1)));
        Assert.isTrue(periodError(Date.today().addDays(-400), Date.today()).contains('at most 12 months'));
        Assert.isNull(periodError(Date.today().addDays(-StatementService.MAX_DAYS), Date.today()), 'exactly 12 months is allowed');
    }

    @isTest
    static void passwordRules() {
        Assert.areEqual('19960001', StatementService.passwordFor(Date.newInstance(1996, 4, 12), '9000000001'));
        Assert.areEqual('19903789', StatementService.passwordFor(Date.newInstance(1990, 1, 2), '+91 96007-03789'), 'spaces and signs ignored');
        Assert.isNull(StatementService.passwordFor(null, '9000000001'));
        Assert.isNull(StatementService.passwordFor(Date.newInstance(1996, 4, 12), '123'));
    }

    @isTest
    static void accountOfThisCustomerButNoIdIsRefused() {
        Account customer = makeCustomer();
        StatementService.testCustomerId = customer.Id;
        try {
            StatementService.getStatement(null, Date.today().addDays(-5), Date.today());
            Assert.fail('An account is required');
        } catch (AuraHandledException error) {
            Assert.areEqual('Choose one of your accounts.', error.getMessage());
        }
    }

    private static String periodError(Date fromDate, Date toDate) {
        try {
            StatementService.checkPeriod(fromDate, toDate);
            return null;
        } catch (AuraHandledException error) {
            return error.getMessage();
        }
    }
}
