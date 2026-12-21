// Scenario load step 0: pause all customer/staff notifications (email, OTP email, WhatsApp, Slack, portal welcome).
// Run bd360-scenario-9-resume.apex when the load is finished.
BD360_Notification_Switch__c s = BD360_Notification_Switch__c.getOrgDefaults();
if (s == null || s.Id == null) {
    s = new BD360_Notification_Switch__c(SetupOwnerId = UserInfo.getOrganizationId());
}
s.Paused__c = true;
upsert s;
System.debug('PAUSED=' + NotificationSwitch.isPaused());
