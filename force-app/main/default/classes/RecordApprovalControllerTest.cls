/**
 * Tests for RecordApprovalController (approve / reject from the record page, 11 Dec).
 * A Priority customer's address change goes to approval process BD360_Address_Change_Standard
 * (queue BD360 Account Services). Synthetic data only.
 */
@isTest
private class RecordApprovalControllerTest {

    /** An address-change case that is waiting for approval. */
    private static Case pendingAddressChange() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        StepUpVerificationService.OtpResult otp = StepUpVerificationService.createOtp(customer.Id, 'Address Change');
        StepUpVerificationService.verifyOtp(otp.otpId, StepUpVerificationService.lastCodeSent);
        ServiceRequestService.RequestInput request = new ServiceRequestService.RequestInput();
        request.requestType = 'Address_Change';
        request.origin = 'Portal';
        request.otpId = otp.otpId;
        request.street = '12 MG Road';
        request.city = 'Bengaluru';
        request.state = 'Karnataka';
        request.postalCode = '560001';
        return ServiceRequestService.createRequest(request, customer.Id);
    }

    private static String statusOf(Id recordId) {
        return [SELECT Status FROM ProcessInstance WHERE TargetObjectId = :recordId ORDER BY CreatedDate DESC LIMIT 1].Status;
    }

    private static String errorOf(Id recordId, String action, String comments) {
        try {
            RecordApprovalController.decide(recordId, action, comments);
        } catch (AuraHandledException error) {
            return error.getMessage();
        }
        return null;
    }

    private static User standardUser() {
        Profile standard = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        String unique = 'nxappr' + Datetime.now().getTime() + Crypto.getRandomInteger();
        User person = new User(ProfileId = standard.Id, LastName = 'Approver Test', Alias = 'nxappr',
            Email = 'approver.test@nexorabank.example', Username = unique.replace('-', '') + '@nexorabank.bd360.test',
            TimeZoneSidKey = 'Asia/Kolkata', LocaleSidKey = 'en_IN', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
        insert person;
        return person;
    }

    @isTest
    static void showsThePendingRequestAndApprovesIt() {
        Case request = pendingAddressChange();

        Test.startTest();
        RecordApprovalController.PendingApproval pending = RecordApprovalController.getPendingApproval(request.Id);
        RecordApprovalController.decide(request.Id, 'Approve', 'Address proof checked.');
        Test.stopTest();

        System.assertNotEquals(null, pending.workitemId);
        System.assertEquals('BD360 Account Services', pending.approverName, 'waits with the approver queue');
        System.assertNotEquals(null, pending.processName);
        System.assertNotEquals(null, pending.submittedOn);
        System.assertEquals(true, pending.canAct, 'the test user is an administrator');
        System.assertEquals('Approved', statusOf(request.Id));
        System.assertEquals(null, RecordApprovalController.getPendingApproval(request.Id), 'nothing pending any more');
    }

    @isTest
    static void rejectNeedsAComment() {
        Case request = pendingAddressChange();

        Test.startTest();
        String missing = errorOf(request.Id, 'Reject', '  ');
        RecordApprovalController.decide(request.Id, 'Reject', 'The new address is outside India.');
        Test.stopTest();

        System.assert(missing.contains('comment'), missing);
        System.assertEquals('Rejected', statusOf(request.Id));
    }

    @isTest
    static void refusesUnknownActionsAndRecordsWithoutAPendingRequest() {
        Case request = pendingAddressChange();
        Account other = BD360TestData.createCustomer('Ravi', 'Kumar', 'Personal');

        System.assert(errorOf(request.Id, 'Recall', null).contains('Approve or Reject'));
        System.assert(errorOf(other.Id, 'Approve', null).contains('no longer waiting'));
        System.assertEquals(null, RecordApprovalController.getPendingApproval(other.Id));
        System.assertEquals(null, RecordApprovalController.getPendingApproval(null));
    }

    @isTest
    static void onlyApproversMayAct() {
        Case request = pendingAddressChange();
        Id queueId = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = 'BD360_Account_Services'].Id;
        User outsider;
        User me = new User(Id = UserInfo.getUserId());
        System.runAs(me) { // users and queue members are "setup" records: keep them apart from the case DML
            outsider = standardUser();
        }
        // let the outsider open the case, so the only thing missing is the approver role
        insert new CaseShare(CaseId = request.Id, UserOrGroupId = outsider.Id, CaseAccessLevel = 'Read');

        Test.startTest();
        System.runAs(outsider) {
            System.assertEquals(true, RecordApprovalController.canAct(outsider.Id), 'assigned directly to me');
            System.assertEquals(false, RecordApprovalController.canAct(queueId), 'not in the queue, not an admin');
            String message = errorOf(request.Id, 'Approve', null);
            System.assert(message != null && (message.contains('not an approver') || message.contains('no longer waiting')), message);
        }
        System.runAs(me) {
            insert new GroupMember(GroupId = queueId, UserOrGroupId = outsider.Id);
        }
        System.runAs(outsider) {
            System.assertEquals(true, RecordApprovalController.canAct(queueId), 'queue members may act');
        }
        Test.stopTest();

        System.assertEquals('Pending', statusOf(request.Id), 'the outsider could not decide');
    }
}
