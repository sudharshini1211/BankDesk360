/**
 * Tests for ApplicationDecisionService (BBB-31).
 * The approval processes are already in the org, so the test submits a real approval request first.
 */
@isTest
private class ApplicationDecisionServiceTest {

    private static ApplicationForm applicationInApproval() {
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPK1234A', 'Salaried', 20000, 'Draft', null);
        application.Risk_Rating__c = 'Priority';
        application.Review_Level__c = 'L1'; // 10 Dec: the approval process is picked by the review level
        application.Status__c = 'Under Review';
        update application;

        Approval.ProcessSubmitRequest submit = new Approval.ProcessSubmitRequest();
        submit.setObjectId(application.Id);
        Approval.process(submit);
        return application;
    }

    private static ApplicationDecisionService.Result decide(Id applicationId, String decision, String comment) {
        ApplicationDecisionService.Request request = new ApplicationDecisionService.Request();
        request.applicationId = applicationId;
        request.decision = decision;
        request.comment = comment;
        return ApplicationDecisionService.decide(new List<ApplicationDecisionService.Request>{ request })[0];
    }

    @isTest
    static void rejectClosesApprovalAndSavesComment() {
        ApplicationForm application = applicationInApproval();

        Test.startTest();
        ApplicationDecisionService.Result result = decide(application.Id, 'Reject', 'ID document does not match the applicant.');
        Test.stopTest();

        System.assertEquals(true, result.success, result.message);
        ApplicationForm saved = [SELECT Status__c, Decision_Comment__c FROM ApplicationForm WHERE Id = :application.Id];
        System.assertEquals('Rejected', saved.Status__c);
        System.assertEquals('ID document does not match the applicant.', saved.Decision_Comment__c);
        System.assertEquals(0, [SELECT COUNT() FROM ProcessInstanceWorkitem WHERE ProcessInstance.TargetObjectId = :application.Id],
            'The approval request left the queue');
    }

    @isTest
    static void requestDocumentsSetsTheRightStatus() {
        ApplicationForm application = applicationInApproval();

        Test.startTest();
        ApplicationDecisionService.Result result = decide(application.Id, 'Request Documents', 'Please upload address proof.');
        Test.stopTest();

        System.assertEquals(true, result.success, result.message);
        System.assertEquals('Documents Requested', [SELECT Status__c FROM ApplicationForm WHERE Id = :application.Id].Status__c);
    }

    @isTest
    static void commentIsRequired() {
        ApplicationForm application = applicationInApproval();

        Test.startTest();
        ApplicationDecisionService.Result result = decide(application.Id, 'Reject', '   ');
        Test.stopTest();

        System.assertEquals(false, result.success);
        System.assertEquals('Under Review', [SELECT Status__c FROM ApplicationForm WHERE Id = :application.Id].Status__c, 'Nothing changes without a comment');
    }

    @isTest
    static void unknownDecisionIsRefused() {
        ApplicationForm application = BD360TestData.createApplication('Test', 'User', 'ABCPT0000A', 'Salaried', 1000, 'Draft', null);

        Test.startTest();
        ApplicationDecisionService.Result result = decide(application.Id, 'Maybe', 'comment');
        Test.stopTest();

        System.assertEquals(false, result.success);
    }
}
