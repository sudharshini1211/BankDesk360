/**
 * Tests for ChatIdentityService (who is chatting: only the verified Net Banking login counts, issue #52).
 */
@isTest
private class ChatIdentityServiceTest {

    /** A test chat on the portal channel, or null if the org has no such channel. */
    private static MessagingSession newChat() {
        List<MessagingChannel> channels = [SELECT Id FROM MessagingChannel WHERE DeveloperName = 'BD360_Portal_Chat' LIMIT 1];
        if (channels.isEmpty()) {
            return null;
        }
        MessagingEndUser guest = new MessagingEndUser(Name = 'Guest', MessagingChannelId = channels[0].Id,
            MessagingPlatformKey = 'test-identity-key', MessageType = 'EmbeddedMessaging');
        insert guest;
        MessagingSession chat = new MessagingSession(MessagingChannelId = channels[0].Id, MessagingEndUserId = guest.Id, Status = 'Ended');
        insert chat;
        return chat;
    }

    private static ChatIdentityService.Result run(String sessionId) {
        ChatIdentityService.Request request = new ChatIdentityService.Request();
        request.sessionId = sessionId;
        return ChatIdentityService.identify(new List<ChatIdentityService.Request>{ request })[0];
    }

    @isTest
    static void visitorIsNotLoggedIn() {
        MessagingSession chat = newChat();
        ChatIdentityService.Result result = run(chat == null ? null : chat.Id);
        System.assertEquals(false, result.isLoggedIn);
        System.assertEquals('', result.contactId);
    }

    @isTest
    static void typedTextOrAWrongIdIsNeverACustomer() {
        System.assertEquals(false, run('priya.customer@nexorabank.example').isLoggedIn);
        System.assertEquals(false, run('0MwXXXXXXXXXXXXXXX').isLoggedIn);
        System.assertEquals(false, run(null).isLoggedIn);
        // Staff users (no contact) are never treated as a customer
        System.assertEquals(null, ChatIdentityService.customerUser(UserInfo.getUserId()));
    }

    @isTest
    static void loggedInCustomerIsReturnedAndShownOnTheChat() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        MessagingSession chat = newChat();
        if (chat == null) {
            return;
        }
        // User.AccountId is read-only, so build the in-memory user from JSON
        ChatIdentityService.testLoggedInCustomer = (User) JSON.deserialize(JSON.serialize(new Map<String, Object>{
            'FirstName' => 'Priya', 'Name' => 'Priya Sharma', 'ContactId' => priya.PersonContactId, 'AccountId' => priya.Id
        }), User.class);

        Test.startTest();
        ChatIdentityService.Result result = run(chat.Id);
        Test.stopTest();

        System.assertEquals(true, result.isLoggedIn);
        System.assertEquals(priya.PersonContactId, result.contactId);
        System.assertEquals('Priya', result.firstName);
        MessagingEndUser endUser = [SELECT ContactId, AccountId FROM MessagingEndUser WHERE Id = :chat.MessagingEndUserId];
        System.assertEquals(priya.PersonContactId, endUser.ContactId, 'Team member sees the customer on the chat');
    }

    @isTest
    static void handoverCaseUsesTheLoggedInCustomer() {
        Account priya = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        MessagingSession chat = newChat();
        if (chat == null) {
            return;
        }
        ChatIdentityService.testLoggedInCustomer = new User(FirstName = 'Priya', LastName = 'Sharma', ContactId = priya.PersonContactId);
        AgentHandoverCaseAction.Request request = new AgentHandoverCaseAction.Request();
        request.sessionId = chat.Id;
        request.reason = 'Card issue';
        AgentHandoverCaseAction.Result result = AgentHandoverCaseAction.saveHandover(new List<AgentHandoverCaseAction.Request>{ request })[0];
        System.assert(result.success, result.message);
        System.assertEquals(priya.PersonContactId, [SELECT ContactId FROM Case WHERE CaseNumber = :result.caseNumber].ContactId);
    }

    @isTest
    static void onlyAVerifiedChatKeyGivesAUserId() {
        Id me = UserInfo.getUserId();
        System.assertEquals(me, ChatIdentityService.userIdFromVerifiedKey('v2/iamessage/AUTH/BD360_Portal_Chat_Keyset/uid:' + me));
        System.assertEquals(null, ChatIdentityService.userIdFromVerifiedKey('v2/iamessage/UNAUTH/NA/uid:' + me), 'visitor key');
        System.assertEquals(null, ChatIdentityService.userIdFromVerifiedKey('v2/iamessage/AUTH/x/uid:priya@nexorabank.example'), 'not an Id');
        System.assertEquals(null, ChatIdentityService.userIdFromVerifiedKey('v2/iamessage/AUTH/x/uid:003000000000001AAA'), 'not a user Id');
        System.assertEquals(null, ChatIdentityService.userIdFromVerifiedKey('v2/iamessage/AUTH/x/uid:005zzzzzzzzzzzz!!!'), 'broken Id');
        System.assertEquals(null, ChatIdentityService.userIdFromVerifiedKey(null));
    }
}
