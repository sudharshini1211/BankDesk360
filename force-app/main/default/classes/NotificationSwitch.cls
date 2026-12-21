/**
 * NotificationSwitch
 * One place that says whether notifications are paused (custom setting BD360 Notification Switch, org default).
 * Used while scripts load demo data (user decision 14 Dec): no customer email, OTP email, WhatsApp, Slack post
 * or portal welcome email is sent while Paused = true. No record, or Paused = false, means normal.
 */
public with sharing class NotificationSwitch {

    /** true while a data load has paused all notifications. */
    public static Boolean isPaused() {
        BD360_Notification_Switch__c switchRecord = BD360_Notification_Switch__c.getOrgDefaults();
        return switchRecord != null && switchRecord.Paused__c == true;
    }
}
