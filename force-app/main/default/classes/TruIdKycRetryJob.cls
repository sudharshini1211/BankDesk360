/**
 * TruIdKycRetryJob
 * Story: KYC via TruID OCR (plan story, not in Jira)
 *
 * What it does:
 *   Runs the TruID OCR check again for documents that had a temporary problem
 *   (HTTP 408/429/5xx, timeout, or a "not read yet" matchStatus).
 *
 * How the "max 3 retries" rule works:
 *   - TruIdKycService schedules this job with retry number 1 after a temporary problem.
 *   - The job calls TruIdKycService again with that retry number (saved in Retry_Count__c).
 *   - If the problem is still there, TruIdKycService schedules the job again with number + 1.
 *   - On retry 3 TruIdKycService stops: "Retry limit reached" and KYC Result = Manual Review.
 *   - The validation rule Retry_Count_Max_3 is the safety net: a log row above 3 cannot be saved.
 *
 * Why a Queueable: it runs later in its own transaction, can make callouts
 * (Database.AllowsCallouts) and can schedule the next try itself.
 */
public with sharing class TruIdKycRetryJob implements Queueable, Database.AllowsCallouts {

    // Wait 1 minute between tries, so a busy TruID service has time to recover
    public static final Integer DELAY_MINUTES = 1;

    // Apex tests cannot chain Queueable jobs, so in tests the next job is only remembered here
    // and the test runs it itself. Set enqueueInTests = true to test the real enqueue line.
    @TestVisible
    private static TruIdKycRetryJob lastScheduledJob;
    @TestVisible
    private static Boolean enqueueInTests = false;

    // application Id -> retry number for this run, and which documents to check again
    @TestVisible
    private Map<Id, Integer> retryNumberByApp;
    @TestVisible
    private Map<Id, Set<String>> typesByApp;

    /** Remembers which applications and documents to retry. */
    public TruIdKycRetryJob(Map<Id, Integer> retryNumberByApp, Map<Id, Set<String>> typesByApp) {
        this.retryNumberByApp = retryNumberByApp;
        this.typesByApp = typesByApp;
    }

    /** Salesforce calls this when the job runs: just run the check again. */
    public void execute(QueueableContext context) {
        TruIdKycService.checkApplications(retryNumberByApp, typesByApp);
    }

    /**
     * Puts one retry job in the queue for all the given applications.
     * One job (not one per application) because an async transaction may queue only one job.
     */
    public static void schedule(Map<Id, Integer> retryNumberByApp, Map<Id, Set<String>> typesByApp) {
        TruIdKycRetryJob job = new TruIdKycRetryJob(retryNumberByApp, typesByApp);
        if (Test.isRunningTest() && !enqueueInTests) {
            lastScheduledJob = job;
            return;
        }
        if (Limits.getQueueableJobs() >= Limits.getLimitQueueableJobs()) {
            System.debug(LoggingLevel.ERROR, 'TruID retry not queued: queueable limit reached. Use the Retry KYC button.');
            return;
        }
        System.enqueueJob(job, Test.isRunningTest() ? 0 : DELAY_MINUTES);
    }
}
