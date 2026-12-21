/**
 * BD360TestData
 * Small helper used only by BankDesk360 test classes, so every test builds the same
 * simple records in the same way. Every test creates its own data (no org data is used).
 */
@isTest
public class BD360TestData {

    public static Product2 createProduct(String name) {
        Product2 product = new Product2(Name = name, IsActive = true, Account_Type__c = 'Savings', Minimum_Balance__c = 1000);
        insert product;
        return product;
    }

    /**
     * Creates an ApplicationForm with one Applicant and one ApplicationFormProduct.
     * Status is given by the test. We use 'Draft' when we call services directly,
     * so the "Submitted" flow does not also start.
     */
    public static ApplicationForm createApplication(String firstName, String lastName, String identityNumber,
                                                    String employmentType, Decimal monthlyDeposit, String status, Id productId) {
        ApplicationForm application = new ApplicationForm(
            UsageType = 'DepositOrigination', // required standard field in FSC: opening a bank account is a deposit
            Status__c = status,
            Identity_Type__c = 'PAN',
            Identity_Number__c = identityNumber,
            Employment_Type__c = employmentType,
            Expected_Monthly_Deposit__c = monthlyDeposit,
            KYC_Consent_Given__c = true,
            // Phase 5B: terms must be accepted before Status = Submitted (validation rule)
            Terms_Accepted__c = true,
            Terms_Version__c = '1.0',
            Terms_Accepted_On__c = System.now()
        );
        insert application;

        insert new Applicant(
            ApplicationFormId = application.Id,
            FirstName = firstName,
            LastName = lastName,
            Email = firstName.toLowerCase() + '.' + lastName.toLowerCase() + '@nexorabank.example',
            BirthDate = Date.newInstance(1995, 6, 15)
        );

        if (productId != null) {
            insert new ApplicationFormProduct(ApplicationFormId = application.Id, ProductId = productId, Opening_Deposit__c = 5000);
        }
        return application;
    }

    /** A real customer built the same way approval builds one (Person Account + account + opening deposit). */
    public static Account createCustomer(String firstName, String lastName, String rating) {
        Product2 savings = createProduct('Nexora Savings Account');
        String identityNumber = 'ABCP' + lastName.left(1).toUpperCase()
            + String.valueOf(Math.mod(Math.abs(Crypto.getRandomInteger()), 10000)).leftPad(4, '0') + 'A';
        ApplicationForm application = createApplication(firstName, lastName, identityNumber, 'Salaried', 20000, 'Approved', savings.Id);
        application.Risk_Rating__c = rating;
        application.KYC_Result__c = 'Match';
        update application;
        // 10 Dec: the level follows the balance, so the opening deposit must fit the level asked for
        ApplicationFormProduct chosen = [SELECT Id FROM ApplicationFormProduct WHERE ApplicationFormId = :application.Id LIMIT 1];
        chosen.Opening_Deposit__c = depositForLevel(rating);
        update chosen;
        CustomerSetupService.setUp(new Set<Id>{ application.Id });
        return [SELECT Id, Name, PersonContactId, PersonEmail, Service_Flag__c FROM Account WHERE Source_Application__c = :application.Id];
    }

    /** An opening deposit inside the band of the level: Personal < 5 lakh <= Priority < 1 crore <= Premium. */
    public static Decimal depositForLevel(String level) {
        if (level == 'Premium') {
            return 15000000;
        }
        if (level == 'Priority') {
            return 600000;
        }
        return 5000;
    }

    public static Id getFinancialAccountId(Id customerId) {
        return [SELECT FinancialAccountId FROM FinancialAccountParty WHERE AccountId = :customerId LIMIT 1].FinancialAccountId;
    }

    public static IssuedCard createCard(Id customerId) {
        IssuedCard card = new IssuedCard(AccountId = customerId, FinancialAccountId = getFinancialAccountId(customerId),
            Masked_Card_Number__c = 'XXXX XXXX XXXX 4417', Card_Status__c = 'Issued', ExpiryDate = Date.today().addYears(4));
        insert card;
        return card;
    }

    public static FinancialAccountTransaction createFee(Id customerId) {
        FinancialAccountTransaction fee = new FinancialAccountTransaction(FinancialAccountId = getFinancialAccountId(customerId),
            Amount = 200, TransactionDate = System.now(), DebitCreditIndicator = 'Debit', Is_Fee__c = true, Description = 'Minimum balance charge');
        insert fee;
        return fee;
    }
}
