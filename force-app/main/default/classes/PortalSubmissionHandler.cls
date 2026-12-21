/**
 * PortalSubmissionHandler
 * Called by the trigger BD360PortalSubmissionTrigger for every BD360_Portal_Submission__e event.
 * Issue #71 (user decision 8 Dec 2026) and issue #110 (user decision 13 Dec 2026).
 *
 * Why a trigger here (the only Apex trigger in the project, and it is on an EVENT, not on a record):
 * a platform-event FLOW runs as the user who published the event, for example the site guest or the approver.
 * A platform-event TRIGGER can run as a named internal user (PlatformEventSubscriberConfig
 * "BD360_Portal_Submission_Config" = Nexora Bank), so the work below runs with that user's access.
 *
 * The event's Action__c field says what to do:
 *   - empty (website form submitted, #71): move the Draft application to Submitted. KYC, risk rating,
 *     approval and email flows then start as usual.
 *   - 'CustomerSetup' (#110, published by flow BD360_Application_Approved): create the customer, financial
 *     account, opening deposit and portal login for the approved application. Done here and not in the approver's
 *     own transaction, because an approver such as Kabir (read-only on applications) cannot save the application,
 *     and only an admin may create portal users.
 */
public with sharing class PortalSubmissionHandler {

    /** Event action that asks for customer setup (the other events are website submits). */
    public static final String ACTION_CUSTOMER_SETUP = 'CustomerSetup';

    /**
     * Entry point used by the trigger (the name is kept so the trigger and its subscription stay unchanged).
     * Splits the events by action and handles each group.
     */
    public static void submitDraftApplications(List<BD360_Portal_Submission__e> events) {
        Set<Id> toSubmit = new Set<Id>();
        Set<Id> toSetUp = new Set<Id>();
        for (BD360_Portal_Submission__e event : events) {
            Id applicationId = toId(event.Application_Id__c);
            if (applicationId == null) {
                continue; // empty or broken value: skip it
            }
            if (event.Action__c == ACTION_CUSTOMER_SETUP) {
                toSetUp.add(applicationId);
            } else {
                toSubmit.add(applicationId);
            }
        }
        submitDrafts(toSubmit);
        if (!toSetUp.isEmpty()) {
            // Only Approved applications without a customer yet are set up (CustomerSetupService checks this)
            CustomerSetupService.setUp(toSetUp);
        }
    }

    /** Moves the applications that are still Draft to Submitted; any other status is left alone. */
    private static void submitDrafts(Set<Id> applicationIds) {
        if (applicationIds.isEmpty()) {
            return;
        }
        List<ApplicationForm> drafts = [
            SELECT Id, Status__c FROM ApplicationForm
            WHERE Id IN :applicationIds AND Status__c = 'Draft'
        ];
        for (ApplicationForm application : drafts) {
            application.Status__c = 'Submitted';
        }
        // Status = Submitted starts BD360_Application_Submitted (KYC) and the other flows as usual.
        if (!drafts.isEmpty()) {
            update drafts;
        }
    }

    /** The text as a record Id, or null when it is empty or not an Id. */
    private static Id toId(String value) {
        if (String.isNotBlank(value) && value instanceof Id) {
            return (Id) value;
        }
        return null;
    }
}
