/**
 * Tests for EmailCopyController (issue #111). Synthetic data only.
 */
@isTest
private class EmailCopyControllerTest {

    @isTest
    static void listsTheCopiesOfARecordNewestFirst() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPC1234A', 'Salaried', 20000, 'Submitted', savings.Id);
        insert new List<EmailMessage>{
            new EmailMessage(RelatedToId = application.Id, Subject = 'Older', ToAddress = 'priya.sharma@nexorabank.example',
                Status = '3', Incoming = false, MessageDate = System.now().addMinutes(-5)),
            new EmailMessage(RelatedToId = application.Id, Subject = 'Newer', ToAddress = 'priya.sharma@nexorabank.example',
                Status = '5', Incoming = false, MessageDate = System.now())
        };

        List<EmailCopyController.EmailCopy> copies = EmailCopyController.getEmails(application.Id);

        Assert.areEqual(2, copies.size(), 'both copies listed');
        Assert.areEqual('Newer', copies[0].subject, 'newest first');
        Assert.isFalse(copies[0].sent, 'Draft = not sent');
        Assert.isTrue(copies[1].sent, 'Sent');
        Assert.areEqual('priya.sharma@nexorabank.example', copies[1].toAddress, 'recipient shown');
        Assert.isNotNull(copies[1].sentOn, 'date shown');
    }

    @isTest
    static void caseCopiesAndEmptyInputs() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Case request = new Case(AccountId = customer.Id, Subject = 'Test', Status = 'New', Origin = 'Portal');
        insert request;
        insert new EmailMessage(ParentId = request.Id, Subject = 'Case email', Status = '3', Incoming = false, MessageDate = System.now());

        Assert.areEqual(1, EmailCopyController.getEmails(request.Id).size(), 'case copy found through ParentId');
        Assert.areEqual(0, EmailCopyController.getEmails(null).size(), 'no record, no copies');
    }
}
