/**
 * Tests for NexoraLoginController (custom login on the Nexora Bank LWR site).
 * Site.login cannot run in a test, so the controller's @TestVisible values stand in for it.
 */
@IsTest
private class NexoraLoginControllerTest {

    @IsTest
    static void successfulLoginReturnsTheUrlFromSalesforce() {
        NexoraLoginController.testLoginResult = new PageReference('/secur/frontdoor.jsp?sid=TEST');
        Test.startTest();
        String url = NexoraLoginController.login(' priya.customer@nexorabank.example.bd360 ', 'Synthetic#1', '/nexorabank/portal-home');
        Test.stopTest();
        Assert.areEqual('/secur/frontdoor.jsp?sid=TEST', url, 'The LWC must get the URL that finishes the login');
    }

    @IsTest
    static void wrongPasswordShowsTheFriendlyMessage() {
        NexoraLoginController.testLoginFails = true;
        assertLoginFails('priya.customer@nexorabank.example.bd360', 'wrong', null, NexoraLoginController.FAILED_MESSAGE);
    }

    @IsTest
    static void loginWithoutResultIsAFailure() {
        NexoraLoginController.testLoginResult = null; // Site.login returned nothing
        assertLoginFails('priya.customer@nexorabank.example.bd360', 'Synthetic#1', '', NexoraLoginController.FAILED_MESSAGE);
    }

    @IsTest
    static void missingUsernameOrPasswordIsRejectedBeforeLogin() {
        assertLoginFails('', 'Synthetic#1', null, NexoraLoginController.MISSING_MESSAGE);
        assertLoginFails('priya.customer@nexorabank.example.bd360', '  ', null, NexoraLoginController.MISSING_MESSAGE);
        assertLoginFails(null, null, null, NexoraLoginController.MISSING_MESSAGE);
    }

    @IsTest
    static void startUrlMustStayInsideTheSite() {
        Assert.areEqual('/nexorabank/portal-home', NexoraLoginController.safeStartUrl('/nexorabank/portal-home'), 'A local path is kept');
        String fallback = NexoraLoginController.safeStartUrl(null);
        Assert.isTrue(fallback.endsWith(NexoraLoginController.DEFAULT_PAGE), 'Blank goes to Portal Home');
        Assert.areEqual(fallback, NexoraLoginController.safeStartUrl('https://evil.example/steal'), 'Another website is not allowed');
        Assert.areEqual(fallback, NexoraLoginController.safeStartUrl('//evil.example'), 'Protocol-relative URL is not allowed');
        Assert.areEqual(fallback, NexoraLoginController.safeStartUrl('/\\evil.example'), 'Backslash trick is not allowed');
    }

    /** Calls login and checks that it fails with the expected message. */
    private static void assertLoginFails(String username, String password, String startUrl, String expectedMessage) {
        try {
            NexoraLoginController.login(username, password, startUrl);
            Assert.fail('Login should have failed');
        } catch (AuraHandledException error) {
            Assert.areEqual(expectedMessage, error.getMessage(), 'Friendly message expected');
        }
    }
}
