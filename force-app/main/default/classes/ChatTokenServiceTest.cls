/**
 * Tests for ChatTokenService: only a logged-in customer gets a chat identity token,
 * and the token is a well-formed JWT for that customer (issuer, key id, short expiry).
 */
@isTest
private class ChatTokenServiceTest {

    // Reads one base64url part of the token back into a map.
    private static Map<String, Object> decodePart(String part) {
        String base64 = part.replace('-', '+').replace('_', '/');
        while (Math.mod(base64.length(), 4) != 0) {
            base64 += '=';
        }
        return (Map<String, Object>) JSON.deserializeUntyped(EncodingUtil.base64Decode(base64).toString());
    }

    @isTest
    static void customerGetsAShortLivedTokenForThemselves() {
        ChatTokenService.testSignature = Blob.valueOf('test-signature');
        Id userId = UserInfo.getUserId();
        Id contactId = '003000000000001AAA';

        String token = ChatTokenService.tokenFor(userId, contactId);

        List<String> parts = token.split('\\.');
        Assert.areEqual(3, parts.size(), 'header.payload.signature');
        Map<String, Object> header = decodePart(parts[0]);
        Map<String, Object> payload = decodePart(parts[1]);
        Assert.areEqual('RS256', header.get('alg'));
        Assert.areEqual(ChatTokenService.KEY_ID, header.get('kid'));
        Assert.areEqual(ChatTokenService.ISSUER, payload.get('iss'));
        Assert.areEqual(String.valueOf(userId), payload.get('sub'), 'token is for the logged-in user only');
        Long lifetime = Long.valueOf(String.valueOf(payload.get('exp'))) - Long.valueOf(String.valueOf(payload.get('iat')));
        Assert.isTrue(lifetime > 0 && lifetime <= 3600, 'expires within the channel limit of 60 minutes');
        Assert.isFalse(token.contains('=') || token.contains('+') || token.contains('/'), 'base64url, no padding');
    }

    @isTest
    static void staffAndVisitorsGetNoToken() {
        ChatTokenService.testSignature = Blob.valueOf('test-signature');
        // The running test user is staff (no contact).
        Assert.isNull(ChatTokenService.getChatIdentityToken(), 'staff user');
        Assert.isNull(ChatTokenService.tokenFor(UserInfo.getUserId(), null), 'no contact');

        List<User> guests = [SELECT Id FROM User WHERE UserType = 'Guest' AND IsActive = true LIMIT 1];
        if (!guests.isEmpty()) {
            System.runAs(guests[0]) {
                Assert.isNull(ChatTokenService.getChatIdentityToken(), 'site visitor');
            }
        }
    }

    @isTest
    static void signingProblemMeansVisitorChatNotAnError() {
        ChatTokenService.testSignature = null; // real signing: fails if the certificate does not exist
        String token;
        try {
            token = ChatTokenService.tokenFor(UserInfo.getUserId(), '003000000000001AAA');
        } catch (Exception error) {
            Assert.fail('must never throw: ' + error.getMessage());
        }
        Assert.isTrue(token == null || token.split('\\.').size() == 3, 'either no token or a full token');
    }
}
