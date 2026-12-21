/**
 * PortalPasswordService
 * Demo Net Banking login (user decision, 2 Dec; extended to EVERY new customer on 10 Dec because new customers
 * with a real email address got no working password - the site's welcome email is off). Instead of an email link:
 *   1. When the portal user is created, the FIRST password is built from the customer's own details:
 *        first name (lower case, letters only) + date of birth (DDMMYYYY) + last 4 digits of the mobile number
 *        e.g. Suresh Kumar, 12/02/2004, 8989789089  ->  suresh120220049089
 *      For every new portal customer (any email address). Must_Change_Password__c = true.
 *   2. At the first Net Banking login a mandatory screen (LWC nexoraChangePassword, shown by bankHeader) asks for a
 *      new password of the customer's own choice, so nobody can predict the final password.
 * The passwords are never logged or stored by this class.
 * "without sharing": a portal customer changes only their OWN password (UserInfo.getUserId()).
 */
public without sharing class PortalPasswordService {


    /** Tests record the passwords here instead of really setting them (System.setPassword is not used in tests). */
    @TestVisible
    private static Map<Id, String> passwordsSetInTest = new Map<Id, String>();

    /** Tests set this to simulate Salesforce refusing a password (password policy). */
    @TestVisible
    private static Boolean refuseInTest = false;

    /** One customer whose first password should be set. */
    public class Customer {
        public Id userId;
        public String email;
        public String firstName;
        public Date birthDate;
        public String phone;
    }

    /** first name + DDMMYYYY + last 4 mobile digits; null when something is missing. */
    public static String firstPassword(String firstName, Date birthDate, String phone) {
        String name = firstName == null ? '' : firstName.toLowerCase().replaceAll('[^a-z]', '');
        String digits = phone == null ? '' : phone.replaceAll('[^0-9]', '');
        if (String.isBlank(name) || birthDate == null || digits.length() < 4) {
            return null;
        }
        String dob = String.valueOf(birthDate.day()).leftPad(2, '0') + String.valueOf(birthDate.month()).leftPad(2, '0') + String.valueOf(birthDate.year());
        return name + dob + digits.right(4);
    }

    /** Called by PortalUserSetupJob after the portal users are created (and once for the existing demo users). */
    public static void setFirstPasswords(List<Id> userIds) {
        List<Customer> customers = new List<Customer>();
        for (User portalUser : [SELECT Id, Email, Contact.FirstName, Contact.Account.PersonBirthdate, Contact.Account.Phone
                                FROM User WHERE Id IN :userIds AND ContactId != null]) {
            customers.add(toCustomer(portalUser));
        }
        applyFirstPasswords(customers);
    }

    /** The details the rule needs, read from the portal user's contact and person account. */
    @TestVisible
    private static Customer toCustomer(User portalUser) {
        Customer customer = new Customer();
        customer.userId = portalUser.Id;
        customer.email = portalUser.Email;
        customer.firstName = portalUser.Contact?.FirstName;
        customer.birthDate = portalUser.Contact?.Account?.PersonBirthdate;
        customer.phone = portalUser.Contact?.Account?.Phone;
        return customer;
    }

    /** Sets the first password for every new customer and switches on the "must change" flag. Returns how many were set. */
    @TestVisible
    private static Integer applyFirstPasswords(List<Customer> customers) {
        List<User> flagged = new List<User>();
        for (Customer customer : customers) {
            String password = firstPassword(customer.firstName, customer.birthDate, customer.phone);
            if (password == null) {
                IntegrationLogger.logError('Portal Password', null, 'First password not set for user ' + customer.userId + ': first name, date of birth or mobile missing.');
                continue;
            }
            try {
                applyPassword(customer.userId, password);
                flagged.add(new User(Id = customer.userId, Must_Change_Password__c = true));
            } catch (Exception error) {
                IntegrationLogger.logError('Portal Password', null, 'First password not set for user ' + customer.userId + ': ' + error.getMessage());
            }
        }
        Database.update(flagged, false);
        return flagged.size();
    }

    /** True when the logged-in customer still has to choose their own password. */
    @AuraEnabled(cacheable=false)
    public static Boolean mustChangePassword() {
        return [SELECT Must_Change_Password__c FROM User WHERE Id = :UserInfo.getUserId()].Must_Change_Password__c;
    }

    /** The logged-in customer sets their own new password (only while the first password is still in use). */
    @AuraEnabled
    public static void changeMyPassword(String newPassword, String confirmPassword) {
        User me = [SELECT Id, Must_Change_Password__c, Contact.FirstName, Contact.Account.PersonBirthdate, Contact.Account.Phone
                   FROM User WHERE Id = :UserInfo.getUserId()];
        if (me.Must_Change_Password__c != true) {
            throw auraError('Your password is already your own. Use "Forgot your password?" on the login page to change it.');
        }
        if (String.isBlank(newPassword) || newPassword != confirmPassword) {
            throw auraError('The two passwords do not match.');
        }
        if (newPassword.length() < 8 || !Pattern.matches('.*[A-Za-z].*', newPassword) || !Pattern.matches('.*[0-9].*', newPassword)) {
            throw auraError('Use at least 8 characters with letters and numbers.');
        }
        String first = firstPassword(me.Contact?.FirstName, me.Contact?.Account?.PersonBirthdate, me.Contact?.Account?.Phone);
        if (first != null && newPassword.toLowerCase() == first) {
            throw auraError('Choose a new password that is different from your first password.');
        }
        try {
            applyPassword(me.Id, newPassword);
        } catch (Exception error) {
            // e.g. the org password policy (complexity, history) refuses it
            throw auraError('This password is not allowed: ' + error.getMessage());
        }
        update new User(Id = me.Id, Must_Change_Password__c = false);
    }

    private static void applyPassword(Id userId, String password) {
        if (Test.isRunningTest()) {
            if (refuseInTest) {
                throw new InvalidParameterValueException('password', 'Your password must have a mix of letters and numbers.');
            }
            passwordsSetInTest.put(userId, password);
            return;
        }
        System.setPassword(userId, password);
    }

    private static AuraHandledException auraError(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }
}
