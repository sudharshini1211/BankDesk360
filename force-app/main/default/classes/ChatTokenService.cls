/**
 * ChatTokenService
 * Plan story: CHAT (portal chat with the Nexora Bank Assistant), issue #53
 *
 * Gives the logged-in Net Banking customer a signed "identity token" (JWT) for the portal chat.
 * The portal header hands it to the chat window (userVerificationAPI.setIdentityToken), and Salesforce
 * checks the signature against the public key in the keyset "BD360 Portal Chat Keyset".
 * After that the chat is a VERIFIED chat for this customer, and ChatIdentityService trusts it.
 *
 * Security
 *   - The token is only for the user who is logged in right now (UserInfo). Nothing typed by the
 *     customer goes into it, so nobody can ask for a token for someone else.
 *   - Visitors (guest user) and staff (no contact) get no token: their chat stays a visitor chat.
 *   - The private key never leaves Salesforce: it is the certificate BD360_Chat_Signing in
 *     Setup > Certificate and Key Management (private key not exportable). No secret is in this code.
 *   - The token is short-lived (55 minutes; the channel accepts at most 60).
 */
public with sharing class ChatTokenService {

    // Must match Salesforce setup exactly (these are names, not secrets).
    @TestVisible static final String CERTIFICATE_NAME = 'BD360_Chat_Signing';   // Certificate and Key Management
    @TestVisible static final String ISSUER = 'bd360-portal';                   // issuer of the keyset
    @TestVisible static final String KEY_ID = 'bd360-sf-signing';               // Key ID of the public key in the keyset
    private static final Integer LIFETIME_SECONDS = 55 * 60;

    // Tests only: a test cannot sign with a real certificate, so it supplies the signature here.
    @TestVisible private static Blob testSignature;

    /**
     * Returns a signed token for the logged-in customer, or null for visitors and staff
     * (or when signing is not possible, e.g. the certificate is missing - the chat then stays a visitor chat).
     */
    @AuraEnabled
    public static String getChatIdentityToken() {
        if (UserInfo.getUserType() == 'Guest') {
            return null;
        }
        User me = [SELECT Id, ContactId FROM User WHERE Id = :UserInfo.getUserId() LIMIT 1];
        return tokenFor(me.Id, me.ContactId);
    }

    /** Token for a user who has a customer contact; null for staff (no contact) or when signing fails. */
    @TestVisible
    private static String tokenFor(Id userId, Id contactId) {
        if (contactId == null) {
            return null; // staff user, not a Net Banking customer
        }
        try {
            return buildToken(userId);
        } catch (Exception error) {
            System.debug(LoggingLevel.ERROR, 'Chat token could not be signed: ' + error.getMessage());
            return null;
        }
    }

    /** Builds header.payload.signature, each part base64url encoded (standard JWT, RS256). */
    @TestVisible
    private static String buildToken(Id userId) {
        Long nowSeconds = Datetime.now().getTime() / 1000;

        Map<String, Object> header = new Map<String, Object>{
            'alg' => 'RS256', 'typ' => 'JWT', 'kid' => KEY_ID
        };
        Map<String, Object> payload = new Map<String, Object>{
            'iss' => ISSUER,
            'sub' => String.valueOf(userId),   // the Net Banking user Id: never changes, never typed by anyone
            'iat' => nowSeconds,
            'exp' => nowSeconds + LIFETIME_SECONDS
        };

        String unsigned = base64Url(Blob.valueOf(JSON.serialize(header))) + '.'
                        + base64Url(Blob.valueOf(JSON.serialize(payload)));
        Blob signature = (Test.isRunningTest() && testSignature != null)
            ? testSignature
            : Crypto.signWithCertificate('RSA-SHA256', Blob.valueOf(unsigned), CERTIFICATE_NAME);
        return unsigned + '.' + base64Url(signature);
    }

    /** JWT uses base64url: '+' becomes '-', '/' becomes '_', and no '=' padding. */
    @TestVisible
    private static String base64Url(Blob data) {
        return EncodingUtil.base64Encode(data).replace('+', '-').replace('/', '_').replace('=', '');
    }
}
