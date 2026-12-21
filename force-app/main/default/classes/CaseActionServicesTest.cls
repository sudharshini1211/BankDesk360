/**
 * Tests for CardIssueService (BBB-36, BBB-44) and AddressChangeService (BBB-46).
 * Setting Approval Status = Approved also starts flow "BD360 Case After Approval"; the services are
 * safe to run twice because they skip closed cases.
 */
@isTest
private class CaseActionServicesTest {

    @isTest
    static void debitCardIsIssuedAutomaticallyForAnActiveAccountWithoutACard() {
        // 10 Dec (user decision): active account + no active card -> approved at once, card issued, case closed
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        ServiceRequestService.RequestInput request = new ServiceRequestService.RequestInput();
        request.requestType = 'Debit_Card_Request';
        request.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);

        Test.startTest();
        Case cardCase = ServiceRequestService.createRequest(request, customer.Id);
        // the flow issues the card on approval; calling the service again is safe (closed cases are skipped)
        CardIssueService.Request issue = new CardIssueService.Request();
        issue.caseId = cardCase.Id;
        CardIssueService.issueCards(new List<CardIssueService.Request>{ issue });
        Test.stopTest();

        IssuedCard card = [SELECT Card_Status__c, Masked_Card_Number__c, ExpiryDate, FinancialAccountId FROM IssuedCard WHERE AccountId = :customer.Id];
        System.assertEquals('Issued', card.Card_Status__c);
        System.assert(card.Masked_Card_Number__c.startsWith('XXXX XXXX XXXX '), 'Only a masked number is stored');
        System.assertEquals(Date.today().addYears(5), card.ExpiryDate);
        Case closed = [SELECT Status, Issued_Card__c, Approval_Status__c, Resolution_Notes__c FROM Case WHERE Id = :cardCase.Id];
        System.assertEquals('Approved', closed.Approval_Status__c);
        System.assert(closed.Resolution_Notes__c.contains('automatically'), closed.Resolution_Notes__c);
        System.assertEquals('Closed', closed.Status);
        System.assertEquals(card.Id, closed.Issued_Card__c);
    }

    @isTest
    static void customerWithAnActiveCardWaitsForAManualApproval() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        BD360TestData.createCard(customer.Id); // already has an active card
        ServiceRequestService.RequestInput request = new ServiceRequestService.RequestInput();
        request.requestType = 'Debit_Card_Request';
        request.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        Case cardCase = ServiceRequestService.createRequest(request, customer.Id);
        System.assertEquals('Pending', [SELECT Approval_Status__c FROM Case WHERE Id = :cardCase.Id].Approval_Status__c, 'not automatic');
        System.assertEquals(1, [SELECT COUNT() FROM IssuedCard WHERE AccountId = :customer.Id], 'No second card before approval');

        Test.startTest();
        update new Case(Id = cardCase.Id, Approval_Status__c = 'Approved'); // the agent approves
        CardIssueService.Request issue = new CardIssueService.Request();
        issue.caseId = cardCase.Id;
        CardIssueService.issueCards(new List<CardIssueService.Request>{ issue });
        Test.stopTest();

        System.assertEquals(2, [SELECT COUNT() FROM IssuedCard WHERE AccountId = :customer.Id], 'card issued after the manual approval');
        System.assertEquals('Closed', [SELECT Status FROM Case WHERE Id = :cardCase.Id].Status);
    }

    @isTest
    static void replacementMarksTheOldCardReplaced() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        IssuedCard oldCard = BD360TestData.createCard(customer.Id);
        oldCard.Card_Status__c = 'Blocked';
        update oldCard;
        ServiceRequestService.RequestInput request = new ServiceRequestService.RequestInput();
        request.requestType = 'Debit_Card_Request';
        request.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        request.cardId = oldCard.Id;
        Case replacementCase = ServiceRequestService.createRequest(request, customer.Id);

        Test.startTest();
        update new Case(Id = replacementCase.Id, Approval_Status__c = 'Approved');
        CardIssueService.Request issue = new CardIssueService.Request();
        issue.caseId = replacementCase.Id;
        CardIssueService.issueCards(new List<CardIssueService.Request>{ issue });
        Test.stopTest();

        System.assertEquals('Replaced', [SELECT Card_Status__c FROM IssuedCard WHERE Id = :oldCard.Id].Card_Status__c);
        IssuedCard newCard = [SELECT Replacement_Of__c, Card_Status__c FROM IssuedCard WHERE Id != :oldCard.Id AND AccountId = :customer.Id];
        System.assertEquals(oldCard.Id, newCard.Replacement_Of__c);
        System.assertEquals('Issued', newCard.Card_Status__c);
    }

    @isTest
    static void approvedAddressChangeUpdatesTheAddress() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Id addressType = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get('BD360_Address_Change').getRecordTypeId();
        Case addressCase = new Case(RecordTypeId = addressType, AccountId = customer.Id, Subject = 'Address Change',
            New_Street__c = '12 MG Road', New_City__c = 'Bengaluru', New_State__c = 'Karnataka', New_Postal_Code__c = '560001', Approval_Status__c = 'Pending');
        insert addressCase;

        Test.startTest();
        update new Case(Id = addressCase.Id, Approval_Status__c = 'Approved');
        AddressChangeService.Request apply = new AddressChangeService.Request();
        apply.caseId = addressCase.Id;
        AddressChangeService.applyAddressChanges(new List<AddressChangeService.Request>{ apply });
        Test.stopTest();

        Account updated = [SELECT PersonMailingStreet, PersonMailingCity, PersonMailingState, PersonMailingPostalCode FROM Account WHERE Id = :customer.Id];
        System.assertEquals('12 MG Road', updated.PersonMailingStreet);
        System.assertEquals('Bengaluru', updated.PersonMailingCity);
        System.assertEquals('Karnataka', updated.PersonMailingState, 'the state is copied too (issue #101)');
        System.assertEquals(1, [SELECT COUNT() FROM ContactPointAddress WHERE ParentId = :customer.Id AND City = 'Bengaluru' AND State = 'Karnataka']);
        System.assertEquals('Closed', [SELECT Status FROM Case WHERE Id = :addressCase.Id].Status);
    }

    @isTest
    static void notApprovedCasesAreIgnored() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        BD360TestData.createCard(customer.Id); // an active card, so the request is NOT approved automatically
        ServiceRequestService.RequestInput request = new ServiceRequestService.RequestInput();
        request.requestType = 'Debit_Card_Request';
        request.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        Case pending = ServiceRequestService.createRequest(request, customer.Id);

        Test.startTest();
        CardIssueService.Request issue = new CardIssueService.Request();
        issue.caseId = pending.Id;
        CardIssueService.issueCards(new List<CardIssueService.Request>{ issue });
        Test.stopTest();

        System.assertEquals(1, [SELECT COUNT() FROM IssuedCard WHERE AccountId = :customer.Id], 'only the card the customer already had');
    }
}
