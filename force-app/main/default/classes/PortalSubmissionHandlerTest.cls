/**
 * Tests for PortalSubmissionHandler and BD360PortalSubmissionTrigger (issue #71). Synthetic data only.
 * The KYC callout itself is not part of this test (KYC has its own tests); a mock answers any callout.
 */
@isTest
private class PortalSubmissionHandlerTest {

    /** Answers any callout the KYC flow might make after the status change. */
    private class AnyCalloutMock implements HttpCalloutMock {
        public HttpResponse respond(HttpRequest request) {
            HttpResponse response = new HttpResponse();
            response.setStatusCode(200);
            response.setBody('{}');
            return response;
        }
    }

    @isTest
    static void draftApplicationIsSubmittedByTheEvent() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm draft = BD360TestData.createApplication('Ira', 'Eventtest', 'ABCPE1234F', 'Salaried', 20000, 'Draft', savings.Id);
        Test.setMock(HttpCalloutMock.class, new AnyCalloutMock());

        Test.startTest();
        EventBus.publish(new BD360_Portal_Submission__e(Application_Id__c = draft.Id));
        Test.getEventBus().deliver();   // runs the trigger
        Test.stopTest();

        Assert.areEqual('Submitted', [SELECT Status__c FROM ApplicationForm WHERE Id = :draft.Id].Status__c,
            'the event moves a Draft application to Submitted');
    }

    // Issue #110: the CustomerSetup event creates the customer for an approved application
    @isTest
    static void customerSetupEventSetsUpApprovedApplication() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm approved = BD360TestData.createApplication('Asha', 'Eventtest', 'ABCPE1236F', 'Salaried', 20000, 'Approved', savings.Id);
        approved.Risk_Rating__c = 'Priority';
        approved.KYC_Result__c = 'Match';
        update approved;
        for (ApplicationFormProduct chosen : [SELECT Id FROM ApplicationFormProduct WHERE ApplicationFormId = :approved.Id]) {
            chosen.Opening_Deposit__c = BD360TestData.depositForLevel('Priority');
            update chosen;
        }

        Test.startTest();
        EventBus.publish(new BD360_Portal_Submission__e(
            Application_Id__c = approved.Id, Action__c = PortalSubmissionHandler.ACTION_CUSTOMER_SETUP));
        Test.getEventBus().deliver();   // runs the trigger
        Test.stopTest();

        ApplicationForm result = [SELECT Status__c, Customer_Setup_Done__c, AccountId, Setup_Error__c FROM ApplicationForm WHERE Id = :approved.Id];
        Assert.areEqual(null, result.Setup_Error__c, 'setup error: ' + result.Setup_Error__c);
        Assert.isTrue(result.Customer_Setup_Done__c, 'the event runs customer setup');
        Assert.isNotNull(result.AccountId, 'customer linked');
        Assert.areEqual('Approved', result.Status__c, 'a setup event never submits the application');
    }

    @isTest
    static void applicationThatIsNotDraftIsLeftAlone() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        ApplicationForm rejected = BD360TestData.createApplication('Ravi', 'Eventtest', 'ABCPE1235F', 'Salaried', 20000, 'Rejected', savings.Id);

        Test.startTest();
        PortalSubmissionHandler.submitDraftApplications(new List<BD360_Portal_Submission__e>{
            new BD360_Portal_Submission__e(Application_Id__c = rejected.Id),
            new BD360_Portal_Submission__e(Application_Id__c = 'not-an-id'),
            new BD360_Portal_Submission__e(Application_Id__c = null)
        });
        Test.stopTest();

        Assert.areEqual('Rejected', [SELECT Status__c FROM ApplicationForm WHERE Id = :rejected.Id].Status__c,
            'only Draft applications change; empty and broken Ids are skipped');
    }
}
