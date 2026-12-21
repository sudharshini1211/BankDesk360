/**
 * Tests for NexoraPortalController (plan story PORTAL-UX). Synthetic data only.
 * The tests run as an internal user, so they set NexoraPortalController.testCustomerId to act as the customer.
 */
@isTest
private class NexoraPortalControllerTest {

    @isTest
    static void dashboardShowsMaskedAccountsTotalAndCards() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        BD360TestData.createFee(customer.Id);           // 200 fee on the 5000 opening deposit
        BD360TestData.createCard(customer.Id);          // XXXX XXXX XXXX 4417
        NexoraPortalController.testCustomerId = customer.Id;

        Test.startTest();
        NexoraPortalController.Dashboard dashboard = NexoraPortalController.getDashboard();
        Test.stopTest();

        Assert.areEqual('Priya', dashboard.firstName);
        Assert.areEqual('Priya Sharma', dashboard.customerName);
        Assert.areEqual(1, dashboard.accounts.size());
        Assert.areEqual(4800, dashboard.accounts[0].balance, '5000 opening deposit minus the 200 fee');
        Assert.areEqual(4800, dashboard.totalBalance);
        Assert.isTrue(dashboard.accounts[0].maskedNumber.startsWith('•••• •••• •••• '), 'account number masked');
        Assert.areEqual(1, dashboard.cards.size());
        Assert.areEqual('•••• •••• •••• 4417', dashboard.cards[0].maskedNumber);
        Assert.areEqual('4417', dashboard.cards[0].last4);
        Assert.areEqual('PRIYA SHARMA', dashboard.cards[0].holderName);
        Assert.areEqual(false, dashboard.cards[0].isBlocked);
        Assert.areEqual(5, dashboard.cards[0].expiryLabel.length(), 'MM/YY');
    }

    @isTest
    static void noCustomerGivesEmptyResults() {
        // An internal user without a test customer has no portal account
        Assert.areEqual(0, NexoraPortalController.getDashboard().accounts.size());
        Assert.areEqual(0, NexoraPortalController.getVirtualCards().size());
        Assert.areEqual(0, NexoraPortalController.getTransactionFeed(null, null, 10).size());
    }

    @isTest
    static void virtualCardsAndFeedCategories() {
        Account customer = BD360TestData.createCustomer('Neha', 'Verma', 'Priority');
        IssuedCard card = BD360TestData.createCard(customer.Id);
        card.Card_Status__c = 'Blocked';
        update card;
        Id financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        BD360TestData.createFee(customer.Id);
        insert new FinancialAccountTransaction(FinancialAccountId = financialAccountId, Amount = 450, TransactionDate = System.now().addMinutes(-5),
            DebitCreditIndicator = 'Debit', Is_Fee__c = false, Description = 'POS purchase - card ending 4417');
        insert new FinancialAccountTransaction(FinancialAccountId = financialAccountId, Amount = 300, TransactionDate = System.now().addMinutes(-10),
            DebitCreditIndicator = 'Debit', Is_Fee__c = false, Description = 'Electricity bill');
        NexoraPortalController.testCustomerId = customer.Id;

        List<NexoraPortalController.VirtualCard> cards = NexoraPortalController.getVirtualCards();
        Assert.areEqual(1, cards.size());
        Assert.isTrue(cards[0].isBlocked, 'blocked card is flagged for the frost effect');

        Set<String> categories = new Set<String>();
        for (NexoraPortalController.FeedRow row : NexoraPortalController.getTransactionFeed(null, null, 50)) {
            categories.add(row.category);
            Assert.isTrue(row.reference.startsWith('NXB-'), 'receipt reference');
        }
        Assert.isTrue(categories.containsAll(new Set<String>{ 'Fees', 'Cards', 'Debits', 'Credits' }), String.valueOf(categories));
    }

    @isTest
    static void helpersMaskAndCategorise() {
        Assert.areEqual('', NexoraPortalController.maskNumber(null));
        Assert.areEqual('•••• •••• •••• 0012', NexoraPortalController.maskNumber('NXB-AF-00000012'));
        Assert.areEqual('Fees', NexoraPortalController.categoryFor('Charge', false, true));
        Assert.areEqual('Credits', NexoraPortalController.categoryFor('Salary', true, false));
        Assert.areEqual('Cards', NexoraPortalController.categoryFor('ATM withdrawal', false, false));
        Assert.areEqual('Debits', NexoraPortalController.categoryFor(null, false, false));
    }

    @isTest
    static void serviceRequestGoesThroughTheFlow() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        NexoraPortalController.testCustomerId = customer.Id;
        NexoraPortalController.ServiceRequest request = new NexoraPortalController.ServiceRequest();
        request.requestType = 'Statement_Request';
        request.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        request.statementFrom = Date.today().addMonths(-1);
        request.statementTo = Date.today();

        Test.startTest();
        String caseNumber = NexoraPortalController.raiseServiceRequest(request);
        Test.stopTest();

        Case created = [SELECT AccountId, Origin, RecordType.DeveloperName FROM Case WHERE CaseNumber = :caseNumber];
        Assert.areEqual(customer.Id, created.AccountId);
        Assert.areEqual('Portal', created.Origin);
    }

    @isTest
    static void portalFormSendsTheRequestAsJson() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        NexoraPortalController.testCustomerId = customer.Id;
        Map<String, Object> form = new Map<String, Object>{
            'requestType' => 'Statement_Request',
            'financialAccountId' => BD360TestData.getFinancialAccountId(customer.Id),
            'statementFrom' => String.valueOf(Date.today().addMonths(-1)),
            'statementTo' => String.valueOf(Date.today()),
            'description' => 'Monthly statement please'
        };

        Test.startTest();
        String caseNumber = NexoraPortalController.raiseServiceRequestJson(JSON.serialize(form));
        Test.stopTest();

        Case created = [SELECT AccountId, Origin FROM Case WHERE CaseNumber = :caseNumber];
        Assert.areEqual(customer.Id, created.AccountId, 'case is for the logged-in customer');
        Assert.areEqual('Portal', created.Origin);

        for (String bad : new List<String>{ null, '', '{"requestType":""}', 'not json' }) {
            try {
                NexoraPortalController.raiseServiceRequestJson(bad);
                Assert.fail('should be refused: ' + bad);
            } catch (AuraHandledException error) {
                Assert.isTrue(error.getMessage().contains('Choose') || error.getMessage().contains('could not read'), error.getMessage());
            }
        }
    }

    @isTest
    static void cardBlockWithoutCodeIsRefusedWithAClearMessage() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        IssuedCard card = BD360TestData.createCard(customer.Id);
        NexoraPortalController.testCustomerId = customer.Id;
        NexoraPortalController.ServiceRequest request = new NexoraPortalController.ServiceRequest();
        request.requestType = 'Card_Block';
        request.cardId = card.Id;

        String message;
        try {
            NexoraPortalController.raiseServiceRequest(request);
        } catch (AuraHandledException error) {
            message = error.getMessage();
        }
        Assert.isNotNull(message, 'card block needs the one-time code');
        Assert.areEqual('Issued', [SELECT Card_Status__c FROM IssuedCard WHERE Id = :card.Id].Card_Status__c, 'card not blocked');

        try {
            NexoraPortalController.raiseServiceRequest(null);
            Assert.fail('empty request');
        } catch (AuraHandledException error) {
            Assert.isTrue(error.getMessage().contains('Choose'), error.getMessage());
        }
    }

    @isTest
    static void verifiedCardBlockBlocksTheCard() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal');
        IssuedCard card = BD360TestData.createCard(customer.Id);
        StepUpVerificationService.OtpResult otp = StepUpVerificationService.createOtp(customer.Id, 'Card Block');
        StepUpVerificationService.verifyOtp(otp.otpId, StepUpVerificationService.lastCodeSent);
        NexoraPortalController.testCustomerId = customer.Id;
        NexoraPortalController.ServiceRequest request = new NexoraPortalController.ServiceRequest();
        request.requestType = 'Card_Block';
        request.cardId = card.Id;
        request.otpId = otp.otpId;
        request.description = 'Lost card';

        Test.startTest();
        String caseNumber = NexoraPortalController.raiseServiceRequest(request);
        Test.stopTest();

        Assert.isNotNull(caseNumber);
        // 10 Dec: the replacement is approved automatically (no other active card), so the blocked card becomes Replaced
        Assert.areEqual('Replaced', [SELECT Card_Status__c FROM IssuedCard WHERE Id = :card.Id].Card_Status__c);
        Assert.areEqual(1, [SELECT COUNT() FROM IssuedCard WHERE Replacement_Of__c = :card.Id AND Card_Status__c = 'Issued'], 'new card issued');
    }
}
