/**
 * ChatIdentityService
 * Plan story: CHAT (portal chat with the Nexora Bank Assistant), issue #52
 *
 * Finds WHO is chatting, using only the identity Salesforce itself verified:
 *   MessagingSession -> MessagingEndUser -> the verified Net Banking user -> that user's Contact and Person Account.
 * The verified user comes from either
 *   - AuthenticatedEndUserId, or
 *   - the verified chat key "v2/iamessage/AUTH/.../uid:<user Id>". Salesforce only creates an AUTH key after
 *     it checked the signed token from ChatTokenService (User Verification on channel BD360 Portal Chat).
 *     Visitor chats have an "UNAUTH" key, so a visitor can never get one.
 *
 * Why not MessagingEndUser.ContactId? Staff can link any contact to a chat by hand
 * ("Link a related contact"), so it can point at someone else. The authenticated user cannot be
 * typed or changed by the customer or by staff, so it is the only value the assistant trusts.
 *
 * Visitors who are not logged in get an empty result: the assistant then answers general
 * questions only. For a logged-in customer the chat is also linked to their contact and account,
 * so the team member sees the customer on the Messaging Session page.
 */
public without sharing class ChatIdentityService {

    // Tests only: AuthenticatedEndUserId cannot be set in a test, so a test can supply the logged-in user here.
    @TestVisible
    private static User testLoggedInCustomer;

    public class Request {
        @InvocableVariable(label='Messaging session Id' description='The chat (MessagingSession) Id from the conversation context.')
        public String sessionId;
    }

    public class Result {
        @InvocableVariable(label='Is logged in' description='True only for a customer logged in to Nexora Net Banking.')
        public Boolean isLoggedIn;
        @InvocableVariable(label='Customer contact Id' description='Contact Id of the logged-in customer; empty for visitors.')
        public String contactId;
        @InvocableVariable(label='Customer first name' description='First name to greet the logged-in customer; empty for visitors.')
        public String firstName;
    }

    @InvocableMethod(label='BD360: Identify Logged-in Chat Customer' description='Returns the Net Banking customer who is logged in to this chat (from the verified portal login), or nothing for visitors.')
    public static List<Result> identify(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            results.add(identifyOne(request.sessionId));
        }
        return results;
    }

    private static Result identifyOne(String sessionId) {
        Result result = new Result();
        result.isLoggedIn = false;
        result.contactId = '';
        result.firstName = '';

        User customer = loggedInCustomer(sessionId);
        if (customer == null) {
            return result; // visitor: general questions only
        }
        result.isLoggedIn = true;
        result.contactId = customer.ContactId;
        result.firstName = customer.FirstName == null ? '' : customer.FirstName;
        linkChatToCustomer(sessionId, customer);
        return result;
    }

    /**
     * The portal user verified by Salesforce for this chat, or null.
     * Used by the assistant's actions too (AgentHandoverCaseAction).
     */
    public static User loggedInCustomer(String sessionId) {
        if (String.isBlank(sessionId) || !sessionId.startsWith('0Mw')) {
            return null;
        }
        if (Test.isRunningTest() && testLoggedInCustomer != null) {
            return testLoggedInCustomer;
        }
        List<MessagingSession> sessions = [
            SELECT MessagingEndUser.AuthenticatedEndUserId, MessagingEndUser.MessagingPlatformKey
            FROM MessagingSession WHERE Id = :sessionId LIMIT 1
        ];
        if (sessions.isEmpty() || sessions[0].MessagingEndUser == null) {
            return null;
        }
        MessagingEndUser chatUser = sessions[0].MessagingEndUser;
        if (chatUser.AuthenticatedEndUserId != null) {
            return customerUser(chatUser.AuthenticatedEndUserId);
        }
        Id verifiedUserId = userIdFromVerifiedKey(chatUser.MessagingPlatformKey);
        return verifiedUserId == null ? null : customerUser(verifiedUserId);
    }

    /**
     * Reads the user Id from a VERIFIED chat key, e.g. "v2/iamessage/AUTH/<keyset>/uid:005...".
     * Returns null for visitor keys ("UNAUTH") and anything that is not a user Id.
     */
    @TestVisible
    private static Id userIdFromVerifiedKey(String platformKey) {
        if (String.isBlank(platformKey) || !platformKey.contains('/AUTH/') || !platformKey.contains('uid:')) {
            return null;
        }
        String subject = platformKey.substringAfterLast('uid:').trim();
        if (!(subject.length() == 15 || subject.length() == 18) || !subject.startsWith('005')) {
            return null;
        }
        try {
            return Id.valueOf(subject);
        } catch (Exception notAnId) {
            return null;
        }
    }

    /** Returns the user only if it is an active portal customer with a contact (never staff). */
    @TestVisible
    private static User customerUser(Id userId) {
        List<User> users = [
            SELECT Id, FirstName, Name, ContactId, AccountId
            FROM User WHERE Id = :userId AND IsActive = true AND ContactId != null LIMIT 1
        ];
        return users.isEmpty() ? null : users[0];
    }

    /** Shows the verified customer on the chat (Messaging User contact / account / name) for the team member. */
    private static void linkChatToCustomer(String sessionId, User customer) {
        try {
            MessagingSession session = [SELECT MessagingEndUserId FROM MessagingSession WHERE Id = :sessionId];
            update new MessagingEndUser(
                Id = session.MessagingEndUserId,
                ContactId = customer.ContactId,
                AccountId = customer.AccountId,
                Name = customer.Name
            );
        } catch (Exception error) {
            // Display only: never stop the chat because of it.
            System.debug(LoggingLevel.WARN, 'Could not link the chat to the customer: ' + error.getMessage());
        }
    }
}