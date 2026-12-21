/**
 * PortalUserSetupJob
 * Jira: BBB-37 (portal login created and setup email sent)
 *
 * Why a Queueable job: Salesforce does not allow inserting a User in the same transaction
 * as an Account ("MIXED_DML_OPERATION"). CustomerSetupService creates the customer, then
 * starts this job, which runs a moment later in its own transaction.
 *
 * Licence by level (10 Dec, user decision): the profile - and so the licence - comes from the customer's level
 * when the user is created (Service_Flag_Map__mdt.Portal_Profile_Name__c) and is NEVER changed afterwards:
 *   Personal -> BD360 Portal Login User     (Customer Community Login, 20)
 *   Priority -> BD360 Customer Portal User  (Customer Community Plus Login, 20)
 *   Premium  -> BD360 Portal Plus User      (Customer Community Plus, 10)
 * If a licence pool is full, Salesforce refuses the user and the error is logged (Integration Log, Portal User Setup).
 *
 * Prerequisites (runbook):
 *   - Digital Experiences enabled and the portal profiles exist (fallback: BD360_Setting__mdt Portal_Profile_Name__c).
 *   - The customer's owner (the approver) must have a Role, or Salesforce refuses portal users.
 */
public with sharing class PortalUserSetupJob implements Queueable {

    // In Apex tests CustomerSetupService only starts this job when a test sets this to true
    // (portal users need Digital Experiences, which a test cannot switch on).
    public static Boolean runInTests = false;

    // Tests use this to simulate a missing portal profile.
    @TestVisible
    private static String profileNameOverride;

    private List<Id> customerIds;

    public PortalUserSetupJob(List<Id> customerIds) {
        this.customerIds = customerIds;
    }

    public void execute(QueueableContext context) {
        createPortalUsers(customerIds);
    }

    public static void createPortalUsers(List<Id> customerIds) {
        BD360_Setting__mdt setting = BD360_Setting__mdt.getInstance('Default');
        String defaultProfileName = setting != null ? setting.Portal_Profile_Name__c : 'BD360 Customer Portal User';

        // Profile name for each level, then the profile Ids (one query)
        Map<String, String> profileNameByLevel = new Map<String, String>();
        for (Service_Flag_Map__mdt row : Service_Flag_Map__mdt.getAll().values()) {
            if (String.isNotBlank(row.Portal_Profile_Name__c)) {
                profileNameByLevel.put(row.Risk_Rating__c, row.Portal_Profile_Name__c);
            }
        }
        Set<String> wantedNames = new Set<String>(profileNameByLevel.values());
        wantedNames.add(defaultProfileName);
        if (profileNameOverride != null) {
            wantedNames.add(profileNameOverride);
        }
        Map<String, Id> profileIdByName = new Map<String, Id>();
        for (Profile portalProfile : [SELECT Id, Name FROM Profile WHERE Name IN :wantedNames]) {
            profileIdByName.put(portalProfile.Name, portalProfile.Id);
        }

        List<User> newUsers = new List<User>();
        List<Id> applicationIds = new List<Id>(); // same order as newUsers: whose Approved email to send afterwards
        for (Account customer : [
            SELECT Id, FirstName, LastName, PersonEmail, PersonContactId, Source_Application__c, Risk_Rating__c
            FROM Account WHERE Id IN :customerIds AND IsPersonAccount = true
        ]) {
            if (String.isBlank(customer.PersonEmail)) {
                IntegrationLogger.logError('Portal User Setup', customer.Source_Application__c, 'Customer has no email, portal user not created.');
                continue;
            }
            // the level at onboarding (opening deposit) picks the profile / licence, once
            String profileName = profileNameOverride != null ? profileNameOverride
                : (profileNameByLevel.containsKey(customer.Risk_Rating__c) ? profileNameByLevel.get(customer.Risk_Rating__c) : defaultProfileName);
            if (!profileIdByName.containsKey(profileName)) {
                IntegrationLogger.logError('Portal User Setup', customer.Source_Application__c, 'Portal profile "' + profileName + '" not found. Create it (runbook step) and retry.');
                continue;
            }
            User portalUser = new User();
            portalUser.ContactId = customer.PersonContactId;
            portalUser.ProfileId = profileIdByName.get(profileName);
            portalUser.FirstName = customer.FirstName;
            portalUser.LastName = customer.LastName;
            portalUser.Email = customer.PersonEmail;
            portalUser.Username = customer.PersonEmail + '.bd360';
            portalUser.CommunityNickname = (customer.LastName + String.valueOf(customer.Id).right(6)).left(40);
            portalUser.Alias = ((customer.FirstName == null ? '' : customer.FirstName.left(1)) + customer.LastName).left(8);
            portalUser.TimeZoneSidKey = 'Asia/Kolkata';
            portalUser.LocaleSidKey = 'en_IN';
            portalUser.EmailEncodingKey = 'UTF-8';
            portalUser.LanguageLocaleKey = 'en_US';
            newUsers.add(portalUser);
            applicationIds.add(customer.Source_Application__c);
        }
        if (newUsers.isEmpty()) {
            return;
        }

        // Ask Salesforce to send the "welcome / set your password" email (acceptance criterion of BBB-37)
        Database.DMLOptions options = new Database.DMLOptions();
        // ...except while a data load has paused all notifications (BD360 Notification Switch)
        options.EmailHeader.triggerUserEmail = !NotificationSwitch.isPaused();
        options.optAllOrNone = false;
        Database.SaveResult[] results = Database.insert(newUsers, options);

        List<Id> createdUserIds = new List<Id>();
        for (Integer i = 0; i < results.size(); i++) {
            if (results[i].isSuccess()) {
                createdUserIds.add(results[i].getId());
            } else {
                IntegrationLogger.logError('Portal User Setup', null, newUsers[i].Username + ': ' + results[i].getErrors()[0].getMessage());
            }
        }
        assignPortalPermissionSet(createdUserIds);
        // Demo login: first password = first name + DOB + last 4 mobile digits, changed at first login (PortalPasswordService)
        PortalPasswordService.setFirstPasswords(createdUserIds);

        // Issue #111: the Approved email waited for the login. Sent to the new portal user (free); when the
        // user could not be created, EmailService sends it to the applicant's email address instead.
        // Issue #113: sent from a separate transaction (@future), because the email log and copy cannot be saved
        // in the same transaction as the new Users ("mixed DML").
        List<Id> toEmail = new List<Id>();
        for (Id applicationId : applicationIds) {
            if (applicationId != null) {
                toEmail.add(applicationId);
            }
        }
        if (!toEmail.isEmpty()) {
            EmailService.sendApprovedEmailsLater(toEmail);
        }
    }

    private static void assignPortalPermissionSet(List<Id> userIds) {
        List<PermissionSet> portalSets = [SELECT Id FROM PermissionSet WHERE Name = 'BD360_Portal_Customer' LIMIT 1];
        if (userIds.isEmpty() || portalSets.isEmpty()) {
            return;
        }
        List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
        for (Id userId : userIds) {
            assignments.add(new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = portalSets[0].Id));
        }
        Database.insert(assignments, false);
    }
}
