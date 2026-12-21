/**
 * Tests for LongStatementService (A107): approved statements longer than 12 months are built as a PDF,
 * saved on the case, emailed to the customer and the case is closed; problems keep the case open with a note.
 */
@IsTest
private class LongStatementServiceTest {

    /** An approved long statement request (2 years) for a customer with one older and one recent transaction. */
    private static Case approvedLongStatement(Account customer) {
        Id accountId = BD360TestData.getFinancialAccountId(customer.Id);
        insert new List<FinancialAccountTransaction>{
            new FinancialAccountTransaction(FinancialAccountId = accountId, Amount = 125000, DebitCreditIndicator = 'Credit',
                TransactionDate = System.now().addDays(-500), Description = 'Salary credit'),
            new FinancialAccountTransaction(FinancialAccountId = accountId, Amount = 1500.5, DebitCreditIndicator = 'Debit',
                TransactionDate = System.now().addDays(-30), Description = 'UPI payment')
        };
        Case request = new Case(
            RecordTypeId = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get('BD360_Statement_Request').getRecordTypeId(),
            AccountId = customer.Id, ContactId = customer.PersonContactId, Financial_Account__c = accountId,
            Statement_From__c = Date.today().addYears(-2), Statement_To__c = Date.today(),
            Long_Statement__c = true, Approval_Status__c = 'Approved', Status = 'New', Subject = 'Statement Request');
        insert request;
        return request;
    }

    @IsTest
    static void approvedStatementIsEmailedSavedAndClosed() {
        Account customer = BD360TestData.createCustomer('Kavya', 'Menon', 'Personal');
        Case request = approvedLongStatement(customer);

        Test.startTest();
        LongStatementService.Request input = new LongStatementService.Request();
        input.caseId = request.Id;
        LongStatementService.sendApprovedStatements(new List<LongStatementService.Request>{ input }); // flow entry
        Test.stopTest(); // the background job runs here

        Case saved = [SELECT Status, Resolution_Notes__c FROM Case WHERE Id = :request.Id];
        System.assertEquals('Closed', saved.Status, saved.Resolution_Notes__c);
        System.assert(saved.Resolution_Notes__c.contains('emailed'), saved.Resolution_Notes__c);
        ContentDocumentLink file = [SELECT ContentDocument.Title, ContentDocument.FileExtension FROM ContentDocumentLink WHERE LinkedEntityId = :request.Id LIMIT 1];
        System.assertEquals('pdf', file.ContentDocument.FileExtension, 'PDF file on the case');
        System.assert(!file.ContentDocument.Title.endsWithIgnoreCase('.pdf'), 'no double .pdf: ' + file.ContentDocument.Title);
        Integration_Log__c log = [SELECT Success__c FROM Integration_Log__c WHERE Endpoint__c = :EmailService.STATEMENT_EMAIL LIMIT 1];
        System.assert(log.Success__c, 'statement email logged as sent');
        // #123: the email says which period and when the customer asked for it
        List<EmailMessage> copies = [SELECT Id, Subject, HtmlBody, Status FROM EmailMessage WHERE ParentId = :request.Id];
        System.assertEquals(1, copies.size(), 'one email copy on the case');
        System.assertEquals('3', copies[0].Status, 'copy shows as Sent after the PDF is attached');
        System.assert(copies[0].HtmlBody.contains('Requested on: ' + System.today().format()), copies[0].HtmlBody);
        System.assert(copies[0].HtmlBody.contains('Statement period:'), copies[0].HtmlBody);
        // #124: the copy of the email carries the PDF too
        ContentDocumentLink attached = [SELECT ContentDocument.FileExtension FROM ContentDocumentLink WHERE LinkedEntityId = :copies[0].Id LIMIT 1];
        System.assertEquals('pdf', attached.ContentDocument.FileExtension, 'PDF attached to the email copy');
    }

    @IsTest
    static void pausedEmailKeepsTheCaseOpenWithTheFile() {
        Account customer = BD360TestData.createCustomer('Kavya', 'Menon', 'Personal');
        Case request = approvedLongStatement(customer);
        upsert new BD360_Notification_Switch__c(SetupOwnerId = UserInfo.getOrganizationId(), Paused__c = true);

        Test.startTest();
        String note = LongStatementService.sendOne(request.Id);
        Test.stopTest();

        Case saved = [SELECT Status, Resolution_Notes__c FROM Case WHERE Id = :request.Id];
        System.assertNotEquals('Closed', saved.Status);
        System.assert(note.contains('email was not sent') && note.contains('paused'), note);
        System.assertEquals(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :request.Id], 'PDF kept on the case');
    }

    @IsTest
    static void onlyOpenApprovedLongStatementsAreSent() {
        Account customer = BD360TestData.createCustomer('Kavya', 'Menon', 'Personal');
        Case request = approvedLongStatement(customer);
        update new Case(Id = request.Id, Approval_Status__c = 'Pending');
        System.assertEquals('Not an open, approved long statement request.', LongStatementService.sendOne(request.Id));
        LongStatementService.sendApprovedStatements(new List<LongStatementService.Request>()); // nothing to queue
        System.assertEquals(0, Limits.getQueueableJobs());
    }

    @IsTest
    static void missingAccountIsNotedNotThrown() {
        Account customer = BD360TestData.createCustomer('Kavya', 'Menon', 'Personal');
        Case request = approvedLongStatement(customer);
        Account stranger = BD360TestData.createCustomer('Arjun', 'Nair', 'Personal');
        // an account that is not the customer's: StatementService refuses, the case gets a note
        update new Case(Id = request.Id, Financial_Account__c = BD360TestData.getFinancialAccountId(stranger.Id));
        String note = LongStatementService.sendOne(request.Id);
        System.assert(note.startsWith('Statement could not be made'), note);
    }

    @IsTest
    static void amountsUseIndianGrouping() {
        System.assertEquals('1,25,000.00', LongStatementService.amount(125000));
        System.assertEquals('-1,500.50', LongStatementService.amount(-1500.5));
        System.assertEquals('999.00', LongStatementService.amount(999));
        System.assertEquals('0.00', LongStatementService.amount(null));
    }
}
