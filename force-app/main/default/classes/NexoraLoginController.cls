/**
 * NexoraLoginController
 * Custom login for the Nexora Bank LWR site (LWC nxLoginPanel on the Login page).
 * Plan story: SITE-REBUILD (Nexora Bank LWR site, 8 Dec 2026).
 *
 * How it works
 *   1. The visitor types username + password in nxLoginPanel.
 *   2. login() checks the input and calls Site.login(username, password, startUrl).
 *   3. Salesforce returns a URL that finishes the login (sets the session) and then opens startUrl.
 *      The LWC navigates to that URL.
 *
 * Security
 *   - Runs as the site guest user ("with sharing"); it reads no records.
 *   - The password is never stored, logged or sent back.
 *   - startUrl must be a path inside this site (starts with one "/"), so nobody can use the login page
 *     to send a customer to another website after login (open redirect).
 *   - Every failure shows the same friendly message, so the page does not tell an attacker whether a
 *     username exists.
 */
public with sharing class NexoraLoginController {

    public static final String FAILED_MESSAGE = 'The username or password is not correct. Please try again or use "Forgot password?".';
    public static final String MISSING_MESSAGE = 'Please enter your username and password.';
    /** Where a customer lands after login when no start URL is given (the Portal Home page). */
    public static final String DEFAULT_PAGE = '/portal-home';

    /** Tests cannot call Site.login (it needs a real site visit), so a test can set the result here. */
    @TestVisible private static PageReference testLoginResult;
    @TestVisible private static Boolean testLoginFails = false;

    /**
     * Logs the customer in. Returns the URL the browser must open to finish the login.
     * Throws an AuraHandledException with a friendly message when the login does not work.
     */
    @AuraEnabled
    public static String login(String username, String password, String startUrl) {
        if (String.isBlank(username) || String.isBlank(password)) {
            throw auraError(MISSING_MESSAGE);
        }
        PageReference result;
        try {
            result = callSiteLogin(username.trim(), password, safeStartUrl(startUrl));
        } catch (Exception error) {
            // Site.login throws when the credentials are wrong or the user is locked: same message for all
            result = null;
        }
        if (result == null) {
            throw auraError(FAILED_MESSAGE);
        }
        return result.getUrl();
    }

    /**
     * Only a path inside this site is allowed ("/portal-home", "/nexorabank/portal-home").
     * Anything else (blank, "https://...", "//other-site") becomes the Portal Home page of this site.
     */
    @TestVisible
    private static String safeStartUrl(String startUrl) {
        Boolean isLocalPath = String.isNotBlank(startUrl)
            && startUrl.startsWith('/')
            && !startUrl.startsWith('//')
            && !startUrl.contains('\\');
        if (isLocalPath) {
            return startUrl;
        }
        String prefix = Site.getPathPrefix() == null ? '' : Site.getPathPrefix();
        return prefix + DEFAULT_PAGE;
    }

    /** The one place that calls Site.login (replaced by the test values in a test). */
    private static PageReference callSiteLogin(String username, String password, String startUrl) {
        if (Test.isRunningTest()) {
            if (testLoginFails) {
                throw new LoginException('Your login attempt has failed.');
            }
            return testLoginResult;
        }
        return Site.login(username, password, startUrl);
    }

    private static AuraHandledException auraError(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }

    public class LoginException extends Exception {}
}
