/**
 * BD360PortalSubmissionTrigger (issue #71, user decision 8 Dec 2026)
 * Runs when the public website form is submitted (event BD360_Portal_Submission__e).
 * It runs as an internal user set in PlatformEventSubscriberConfig "BD360_Portal_Submission_Config",
 * not as the site guest. All the work is in PortalSubmissionHandler.
 */
trigger BD360PortalSubmissionTrigger on BD360_Portal_Submission__e (after insert) {
    PortalSubmissionHandler.submitDraftApplications(Trigger.new);
}
