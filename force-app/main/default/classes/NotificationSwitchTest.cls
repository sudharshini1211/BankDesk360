/**
 * Tests for NotificationSwitch: while Paused = true no email, OTP email, WhatsApp or Slack post is sent.
 */
@IsTest
private class NotificationSwitchTest {

    private static void pause(Boolean paused) {
        upsert new BD360_Notification_Switch__c(SetupOwnerId = UserInfo.getOrganizationId(), Paused__c = paused);
    }

    @IsTest
    static void noRecordMeansNotPaused() {
        System.assertEquals(false, NotificationSwitch.isPaused());
        pause(false);
        System.assertEquals(false, NotificationSwitch.isPaused());
    }

    @IsTest
    static void pausedStopsEmailOtpWhatsAppAndSlack() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        Case request = new Case(
            RecordTypeId = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get('BD360_Statement_Request').getRecordTypeId(),
            AccountId = customer.Id, ContactId = customer.PersonContactId, Status = 'New', Subject = 'Switch test');
        pause(true);
        insert request;
        System.assert(NotificationSwitch.isPaused());

        Test.startTest();
        EmailService.Result email = EmailService.sendOne(request.Id, null);
        WhatsAppService.Result whatsApp = WhatsAppService.sendOne(request.Id);
        StepUpVerificationService.createOtp(customer.Id, 'Card Block');
        Test.stopTest();

        System.assert(!email.success && email.message.contains('paused'), email.message);
        System.assert(!whatsApp.success && whatsApp.message.contains('paused'), whatsApp.message);
        System.assertEquals(0, EmailService.preparedMessages.size(), 'no email prepared (template or OTP)');
        System.assertEquals(null, SlackAlertService.getSetting(), 'Slack counts as off');
        System.assertEquals(0, [SELECT COUNT() FROM Integration_Log__c WHERE Service_Name__c IN ('Email', 'WhatsApp', 'Slack', 'OTP Email')]);
    }
}
