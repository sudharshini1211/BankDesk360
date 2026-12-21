/**
 * Tests for AgentHandoverCaseAction (chat hand-over case, issue #51).
 */
@isTest
private class AgentHandoverCaseActionTest {

    /** Creates a test chat on the org's portal messaging channel, or returns null if none exists. */
    private static MessagingSession newChat() {
        List<MessagingChannel> channels = [SELECT Id FROM MessagingChannel WHERE DeveloperName = 'BD360_Portal_Chat' LIMIT 1];
        if (channels.isEmpty()) {
            return null;
        }
        MessagingEndUser guest = new MessagingEndUser(
            Name = 'Guest',
            MessagingChannelId = channels[0].Id,
            MessagingPlatformKey = 'test-guest-key',
            MessageType = 'EmbeddedMessaging'
        );
        insert guest;
        MessagingSession chat = new MessagingSession(MessagingChannelId = channels[0].Id, MessagingEndUserId = guest.Id, Status = 'Ended');
        insert chat;
        return chat;
    }

    private static AgentHandoverCaseAction.Result run(AgentHandoverCaseAction.Request request) {
        return AgentHandoverCaseAction.saveHandover(new List<AgentHandoverCaseAction.Request>{ request })[0];
    }

    @isTest
    static void visitorDetailsAreSavedAsUnverifiedAndLinkedToTheChat() {
        MessagingSession chat = newChat();
        AgentHandoverCaseAction.Request request = new AgentHandoverCaseAction.Request();
        request.sessionId = chat == null ? null : chat.Id;
        request.customerName = 'Ravi Kumar';
        request.contactDetail = 'ravi.kumar@nexorabank.example';
        request.reason = 'Wants to discuss a home loan';
        request.summary = 'Visitor asked about home loans and wants to speak to a person.';

        Test.startTest();
        AgentHandoverCaseAction.Result result = run(request);
        Test.stopTest();

        System.assert(result.success, result.message);
        Case saved = [SELECT Subject, Origin, SuppliedName, SuppliedEmail, ContactId, Description, AI_Case_Summary__c, Owner.Name, RecordType.DeveloperName
                      FROM Case WHERE CaseNumber = :result.caseNumber];
        System.assertEquals('Live chat hand-over: Wants to discuss a home loan', saved.Subject);
        System.assertEquals('Agentforce', saved.Origin);
        System.assertEquals('Ravi Kumar', saved.SuppliedName);
        System.assertEquals('ravi.kumar@nexorabank.example', saved.SuppliedEmail);
        System.assertEquals(null, saved.ContactId, 'A visitor is never linked to a customer record');
        System.assert(saved.Description.contains('UNVERIFIED'), saved.Description);
        if (chat != null) {
            System.assertEquals(saved.Id, [SELECT CaseId FROM MessagingSession WHERE Id = :chat.Id].CaseId, 'Case is linked to the chat');
        }
    }

    @isTest
    static void verifiedCustomerIsLinkedWhenThereIsNoChatRecord() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        AgentHandoverCaseAction.Request request = new AgentHandoverCaseAction.Request();
        request.verifiedCustomerId = priya.PersonContactId;
        request.reason = 'Question about a fee';

        Test.startTest();
        AgentHandoverCaseAction.Result result = run(request);
        Test.stopTest();

        System.assert(result.success, result.message);
        Case saved = [SELECT ContactId, AccountId, Description FROM Case WHERE CaseNumber = :result.caseNumber];
        System.assertEquals(priya.PersonContactId, saved.ContactId);
        System.assertEquals(priya.Id, saved.AccountId);
        System.assert(saved.Description.contains('VERIFIED portal login'), saved.Description);
    }

    @isTest
    static void inARealChatOnlyTheLoggedInUserCountsAndOneCasePerChat() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        MessagingSession chat = newChat();
        if (chat == null) {
            return; // org without the portal channel
        }
        AgentHandoverCaseAction.Request request = new AgentHandoverCaseAction.Request();
        request.sessionId = chat.Id;
        request.verifiedCustomerId = priya.PersonContactId; // a guest chat must NOT become Priya
        request.reason = 'Question about a fee';

        Test.startTest();
        AgentHandoverCaseAction.Result first = run(request);
        AgentHandoverCaseAction.Result second = run(request);
        Test.stopTest();

        Case saved = [SELECT ContactId FROM Case WHERE CaseNumber = :first.caseNumber];
        System.assertEquals(null, saved.ContactId, 'Not logged in: never linked to a customer');
        System.assertEquals(first.caseNumber, second.caseNumber, 'One case per chat');
    }

    @isTest
    static void phoneNumberGoesToSuppliedPhoneAndSensitiveNumbersAreMasked() {
        AgentHandoverCaseAction.Request request = new AgentHandoverCaseAction.Request();
        request.sessionId = 'not-a-session';
        request.verifiedCustomerId = 'typed-by-user';
        request.contactDetail = '+91 98765 43210';
        request.reason = 'Card problem 4111 1111 1111 1111';
        request.summary = 'My PAN is ABCDE1234F and Aadhaar 1234 5678 9012.';

        AgentHandoverCaseAction.Result result = run(request);

        System.assert(result.success, result.message);
        Case saved = [SELECT SuppliedPhone, Subject, AI_Case_Summary__c, ContactId FROM Case WHERE CaseNumber = :result.caseNumber];
        System.assertEquals('+919876543210', saved.SuppliedPhone);
        System.assertEquals(null, saved.ContactId, 'Typed text is never treated as a customer Id');
        System.assert(!saved.Subject.contains('4111'), saved.Subject);
        System.assert(!saved.AI_Case_Summary__c.contains('ABCDE1234F'), saved.AI_Case_Summary__c);
        System.assert(!saved.AI_Case_Summary__c.contains('9012'), saved.AI_Case_Summary__c);
    }

    @isTest
    static void problemsAreReportedNotThrown() {
        AgentHandoverCaseAction.Request request = new AgentHandoverCaseAction.Request();
        request.reason = 'x';
        request.customerName = 'A'.repeat(100); // trimmed to 80, still saves
        request.contactDetail = 'not-an-email';
        System.assert(run(request).success);
        System.assertEquals(null, AgentHandoverCaseAction.maskSensitive(null));
    }
}
