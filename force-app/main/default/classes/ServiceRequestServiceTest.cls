/**
 * Tests for ServiceRequestService (BBB-48, BBB-44, BBB-45, BBB-46, BBB-47, BBB-36, BBB-42, BBB-43).
 */
@isTest
private class ServiceRequestServiceTest {

    private static Id queueId(String developerName) {
        return [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = :developerName].Id;
    }

    private static ServiceRequestService.RequestInput input(String requestType) {
        ServiceRequestService.RequestInput request = new ServiceRequestService.RequestInput();
        request.requestType = requestType;
        request.origin = 'Portal';
        return request;
    }

    @isTest
    static void feeDisputeIsRoutedWithPriorityFromServiceFlag() {
        Account customer = BD360TestData.createCustomer('Arjun', 'Mehta', 'Premium'); // Enhanced checks
        FinancialAccountTransaction fee = BD360TestData.createFee(customer.Id);
        ServiceRequestService.RequestInput request = input('Fee_Dispute');
        request.transactionId = fee.Id;
        request.description = 'I kept the minimum balance.';

        Test.startTest();
        Case created = ServiceRequestService.createRequest(request, customer.Id);
        Test.stopTest();

        Case saved = [SELECT RecordType.DeveloperName, OwnerId, Priority, Origin, Service_Flag__c, Escalation_Level__c,
                      Disputed_Transaction__c, Financial_Account__c, ContactId, Approval_Status__c FROM Case WHERE Id = :created.Id];
        System.assertEquals('BD360_Fee_Dispute', saved.RecordType.DeveloperName);
        // 10 Dec: a Premium customer's request starts at L2 in the Team Leads queue
        System.assertEquals(queueId('BD360_Team_Leads'), saved.OwnerId, 'Premium lands in the L2 queue');
        System.assertEquals('High', saved.Priority, 'Premium gives High priority');
        System.assertEquals('Enhanced checks', saved.Service_Flag__c);
        System.assertEquals('Portal', saved.Origin);
        System.assertEquals('L2', saved.Escalation_Level__c);
        System.assertEquals(fee.Id, saved.Disputed_Transaction__c, 'Transaction attached (BBB-45)');
        System.assertEquals(BD360TestData.getFinancialAccountId(customer.Id), saved.Financial_Account__c);
        System.assertEquals(customer.PersonContactId, saved.ContactId);
        System.assertEquals('Not Required', saved.Approval_Status__c);
    }

    @isTest
    static void standardCustomerGetsMediumPriority() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Personal'); // Personal: Standard, Medium
        ServiceRequestService.RequestInput request = input('Statement_Request');
        request.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        request.statementFrom = Date.today().addMonths(-1);
        request.statementTo = Date.today();

        Test.startTest();
        Case created = ServiceRequestService.createRequest(request, customer.Id);
        Test.stopTest();

        Case saved = [SELECT Priority, RecordType.DeveloperName, Statement_From__c FROM Case WHERE Id = :created.Id];
        System.assertEquals('Medium', saved.Priority);
        System.assertEquals('BD360_Statement_Request', saved.RecordType.DeveloperName, 'BBB-47');
        System.assertEquals(Date.today().addMonths(-1), saved.Statement_From__c);
    }

    @isTest
    static void cardBlockNeedsTheOneTimeCode() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        IssuedCard card = BD360TestData.createCard(customer.Id);
        ServiceRequestService.RequestInput request = input('Card_Block');
        request.cardId = card.Id;

        Test.startTest();
        try {
            ServiceRequestService.createRequest(request, customer.Id);
            System.assert(false, 'Expected an error');
        } catch (ServiceRequestService.RequestException error) {
            System.assert(error.getMessage().contains('one-time code'), error.getMessage());
        }
        Test.stopTest();

        System.assertEquals('Issued', [SELECT Card_Status__c FROM IssuedCard WHERE Id = :card.Id].Card_Status__c, 'Nothing happens without the code');
    }

    @isTest
    static void verifiedCardBlockBlocksCardAndRequestsReplacement() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        IssuedCard card = BD360TestData.createCard(customer.Id);
        StepUpVerificationService.OtpResult otp = StepUpVerificationService.createOtp(customer.Id, 'Card Block');
        StepUpVerificationService.verifyOtp(otp.otpId, StepUpVerificationService.lastCodeSent);
        ServiceRequestService.RequestInput request = input('Card_Block');
        request.cardId = card.Id;
        request.otpId = otp.otpId;
        request.description = 'Lost at the railway station';

        Test.startTest();
        Case blockCase = ServiceRequestService.createRequest(request, customer.Id);
        Test.stopTest();

        IssuedCard blocked = [SELECT Card_Status__c, Block_Reason__c FROM IssuedCard WHERE Id = :card.Id];
        // 10 Dec: the replacement request is approved automatically, so the blocked card is already Replaced
        System.assertEquals('Replaced', blocked.Card_Status__c);
        System.assertEquals('Lost at the railway station', blocked.Block_Reason__c);
        System.assertEquals(queueId('BD360_Card_Services'), blockCase.OwnerId);
        System.assertEquals(true, [SELECT OTP_Verified__c FROM Case WHERE Id = :blockCase.Id].OTP_Verified__c);

        Case replacement = [SELECT RecordType.DeveloperName, Issued_Card__c, Approval_Status__c, Financial_Account__c
                            FROM Case WHERE ParentId = :blockCase.Id];
        System.assertEquals('BD360_Debit_Card_Request', replacement.RecordType.DeveloperName, 'Replacement request created');
        // the issued replacement card is now linked to the request (it replaces the blocked one)
        System.assertEquals(card.Id, [SELECT Replacement_Of__c FROM IssuedCard WHERE Id = :replacement.Issued_Card__c].Replacement_Of__c);
        System.assertEquals('Approved', replacement.Approval_Status__c, 'no other active card -> approved automatically');
        System.assertEquals(1, [SELECT COUNT() FROM IssuedCard WHERE Replacement_Of__c = :card.Id AND Card_Status__c = 'Issued'], 'replacement card issued');
        System.assertEquals(blockCase.Id, [SELECT Case__c FROM OTP_Verification__c WHERE Id = :otp.otpId].Case__c, 'Code is used up');
    }

    @isTest
    static void anotherCustomersCardIsRefused() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Account arjun = BD360TestData.createCustomer('Arjun', 'Mehta', 'Premium');
        IssuedCard arjunsCard = BD360TestData.createCard(arjun.Id);
        ServiceRequestService.RequestInput request = input('Debit_Card_Request');
        request.financialAccountId = BD360TestData.getFinancialAccountId(arjun.Id);
        request.cardId = arjunsCard.Id;

        Test.startTest();
        try {
            ServiceRequestService.createRequest(request, priya.Id);
            System.assert(false, 'Expected an error');
        } catch (ServiceRequestService.RequestException error) {
            System.assert(error.getMessage().contains('not yours'), error.getMessage());
        }
        Test.stopTest();
    }

    @isTest
    static void longStatementGoesToAccountServicesApproval() {
        // A107: more than 12 months (here 2 years) -> long statement, approval by Account Services
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        ServiceRequestService.RequestInput request = input('Statement_Request');
        request.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        request.statementFrom = Date.today().addYears(-2);
        request.statementTo = Date.today();

        Test.startTest();
        Case created = ServiceRequestService.createRequest(request, customer.Id);
        Test.stopTest();

        Case saved = [SELECT Long_Statement__c, Approval_Status__c FROM Case WHERE Id = :created.Id];
        System.assert(saved.Long_Statement__c);
        System.assertEquals('Pending', saved.Approval_Status__c);
        System.assertEquals(1, [SELECT COUNT() FROM ProcessInstance WHERE TargetObjectId = :created.Id], 'sent for approval');
    }

    @isTest
    static void statementPeriodLimitsAreChecked() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        ServiceRequestService.RequestInput tooLong = input('Statement_Request');
        tooLong.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        tooLong.statementFrom = Date.today().addYears(-6);
        tooLong.statementTo = Date.today();
        ServiceRequestService.RequestInput future = input('Statement_Request');
        future.financialAccountId = tooLong.financialAccountId;
        future.statementFrom = Date.today();
        future.statementTo = Date.today().addDays(3);
        for (ServiceRequestService.RequestInput request : new List<ServiceRequestService.RequestInput>{ tooLong, future }) {
            try {
                ServiceRequestService.createRequest(request, customer.Id);
                System.assert(false, 'Expected an error');
            } catch (ServiceRequestService.RequestException error) {
                System.assert(error.getMessage().contains('5 years') || error.getMessage().contains('future'), error.getMessage());
            }
        }
        ServiceRequestService.RequestInput shortOne = input('Statement_Request');
        shortOne.statementFrom = Date.today().addMonths(-3);
        shortOne.statementTo = Date.today();
        System.assert(!ServiceRequestService.isLongStatement(shortOne), '3 months is not a long statement');
    }

    @isTest
    static void addressChangeIsSubmittedForApproval() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        StepUpVerificationService.OtpResult otp = StepUpVerificationService.createOtp(customer.Id, 'Address Change');
        StepUpVerificationService.verifyOtp(otp.otpId, StepUpVerificationService.lastCodeSent);
        ServiceRequestService.RequestInput request = input('Address_Change');
        request.otpId = otp.otpId;
        request.street = '12 MG Road';
        request.city = 'Bengaluru';
        request.state = 'Karnataka';
        request.postalCode = '560001';

        Test.startTest();
        Case created = ServiceRequestService.createRequest(request, customer.Id);
        Test.stopTest();

        Case saved = [SELECT Approval_Status__c, New_City__c FROM Case WHERE Id = :created.Id];
        System.assertEquals('Pending', saved.Approval_Status__c);
        System.assertEquals('Bengaluru', saved.New_City__c);
        System.assertEquals(1, [SELECT COUNT() FROM ProcessInstance WHERE TargetObjectId = :created.Id], 'Sent for approval (BBB-46)');
    }

    @isTest
    static void missingDetailsAreRefused() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        ServiceRequestService.RequestInput badDates = input('Statement_Request');
        badDates.financialAccountId = BD360TestData.getFinancialAccountId(customer.Id);
        badDates.statementFrom = Date.today();
        badDates.statementTo = Date.today().addDays(-5);

        Test.startTest();
        Integer errors = 0;
        for (ServiceRequestService.RequestInput request : new List<ServiceRequestService.RequestInput>{
                badDates, input('Fee_Dispute'), input('Address_Change'), input('Card_Block'), input('Debit_Card_Request'), input('Unknown_Type') }) {
            try {
                ServiceRequestService.createRequest(request, customer.Id);
            } catch (ServiceRequestService.RequestException error) {
                errors++;
            }
        }
        Test.stopTest();

        System.assertEquals(6, errors, 'Each incomplete request is refused with a message');
        System.assertEquals(0, [SELECT COUNT() FROM Case WHERE AccountId = :customer.Id]);
    }

    @isTest
    static void portalMethodsWorkForTheCustomer() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        FinancialAccountTransaction fee = BD360TestData.createFee(customer.Id);
        ServiceRequestService.RequestInput request = input('Fee_Dispute');
        request.transactionId = fee.Id;
        request.accountId = customer.Id; // internal preview; a portal user always uses their own account

        Test.startTest();
        request.origin = 'Portal';
        String caseNumber = ServiceRequestService.createRequest(request, customer.Id).CaseNumber;
        List<ServiceRequestService.RequestRow> rows = ServiceRequestService.getMyRequests(customer.Id);
        List<ServiceRequestService.Choice> fees = ServiceRequestService.getMyFeeTransactions(customer.Id);
        List<ServiceRequestService.RequestType> types = ServiceRequestService.getRequestTypes();
        Test.stopTest();

        System.assertNotEquals(null, caseNumber);
        System.assertEquals(1, rows.size());
        System.assertEquals(caseNumber, rows[0].caseNumber);
        System.assertEquals('Fee Dispute', rows[0].requestType);
        System.assertEquals(1, fees.size());
        System.assert(fees[0].label.contains('Minimum balance charge'));
        System.assertEquals(5, types.size(), 'Five request types (BBB-43)');
        System.assertEquals('Card_Block', types[0].developerName, 'Sorted by Sort Order');
    }
}
