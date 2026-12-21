// Scenario load step 9: resume notifications after the load.
BD360_Notification_Switch__c s = BD360_Notification_Switch__c.getOrgDefaults();
if (s == null || s.Id == null) {
    s = new BD360_Notification_Switch__c(SetupOwnerId = UserInfo.getOrganizationId());
}
s.Paused__c = false;
upsert s;
System.debug('PAUSED=' + NotificationSwitch.isPaused());
