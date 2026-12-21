/**
 * SlackApprovalAlertService
 * Plan story SL (user decision, 14 Dec): approval requests are ALSO posted to Slack (channel
 * Slack_Setting__mdt.Default.Approval_Channel__c, e.g. #nexora-approvals). Salesforce stays the place to
 * decide: the bell notification and Items to Approve are unchanged, the Slack post is only an alert.
 *
 * Called right after an approval is submitted:
 *   RiskRatingService            application -> Onboarding Officers (L1) or Compliance (L2)
 *   ServiceRequestService        address change -> Account Services or Team Leads
 *   flow BD360_Fee_Reversal_Check  fee reversal above the agent limit -> Service Managers
 *
 * The background job (callouts are not allowed before the save is committed) reads the REAL pending
 * approval of each record (ProcessInstanceWorkitem), so the message always names the queue that must decide.
 * No pending approval (e.g. the submit failed) = nothing is posted.
 *
 * Privacy (same rule as SlackAlertService): reference number, request type, approval process, approver queue,
 * who submitted, and a link. NO customer name, PAN, Aadhaar, account number, phone, address or amounts.
 *
 * Switch: Slack Setting Enabled__c AND Approval_Channel__c filled. Never throws: Slack never stops an approval.
 * "without sharing": the submit may run as a portal customer, who cannot see approvals or queues.
 */
public without sharing class SlackApprovalAlertService {

    public class Request {
        @InvocableVariable(label='Record Id' description='ApplicationForm or Case that was just submitted for approval' required=true)
        public Id recordId;
    }

    // ---------------------------------------------------------------- entry points

    /** For flows (fee reversal): queues the Slack post for the submitted records. */
    @InvocableMethod(label='BD360: Send Slack Approval Alert' description='Queues a Slack post to the approvals channel for records just submitted for approval. No customer data. Never throws.')
    public static void notify(List<Request> requests) {
        List<Id> recordIds = new List<Id>();
        for (Request request : requests) {
            if (request.recordId != null) {
                recordIds.add(request.recordId);
            }
        }
        notifyLater(recordIds);
    }

    /** For Apex (RiskRatingService, ServiceRequestService): queues one background job when Slack is on. */
    public static void notifyLater(List<Id> recordIds) {
        try {
            if (recordIds == null || recordIds.isEmpty() || String.isBlank(approvalChannel())) {
                return; // switched off or no approval channel: no job, no log
            }
            System.enqueueJob(new SendJob(recordIds));
        } catch (Exception error) {
            // e.g. too many queued jobs in this transaction: the approval itself must still go through
            System.debug(LoggingLevel.WARN, 'Slack approval alert not queued: ' + error.getMessage());
        }
    }

    /** The background job: makes the Slack calls (callouts allowed here). */
    public class SendJob implements Queueable, Database.AllowsCallouts {
        private List<Id> recordIds;
        public SendJob(List<Id> recordIds) {
            this.recordIds = recordIds;
        }
        public void execute(QueueableContext context) {
            sendNow(recordIds);
        }
    }

    /** Posts one alert per pending approval now, then saves all log rows together. Returns how many were posted. */
    public static Integer sendNow(List<Id> recordIds) {
        String channel = approvalChannel();
        if (String.isBlank(channel)) {
            return 0;
        }
        Slack_Setting__mdt setting = SlackAlertService.getSetting();
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        Integer posted = 0;

        for (ProcessInstanceWorkitem item : pendingApprovals(recordIds)) {
            Id recordId = item.ProcessInstance.TargetObjectId;
            String reference = referenceFor(recordId);
            Integration_Log__c log = IntegrationLogger.newLog(SlackAlertService.SERVICE_NAME, 'Slack chat.postMessage', 'POST',
                'Approval | Channel: ' + channel + ' | Record: ' + reference + ' | Approver: ' + item.Actor.Name);
            if (recordId.getSobjectType() == Case.SObjectType) {
                log.Case__c = recordId;
            } else if (recordId.getSobjectType() == ApplicationForm.SObjectType) {
                log.Application_Form__c = recordId;
            }
            if (SlackAlertService.postMessage(setting, channel, buildText(item, reference), log)) {
                posted++;
            }
            logs.add(log);
        }
        SlackAlertService.saveLogs(logs);
        return posted;
    }

    // ---------------------------------------------------------------- helpers

    /** The approvals channel, or null when Slack is off or no channel is set. */
    private static String approvalChannel() {
        Slack_Setting__mdt setting = SlackAlertService.getSetting();
        if (setting == null || setting.Enabled__c != true) {
            return null;
        }
        return setting.Approval_Channel__c;
    }

    /** The open approval steps of these records (one per record and approver). */
    private static List<ProcessInstanceWorkitem> pendingApprovals(List<Id> recordIds) {
        return [
            SELECT Id, Actor.Name, ProcessInstance.TargetObjectId,
                   ProcessInstance.ProcessDefinition.Name, ProcessInstance.SubmittedBy.Name
            FROM ProcessInstanceWorkitem
            WHERE ProcessInstance.TargetObjectId IN :recordIds AND ProcessInstance.Status = 'Pending'
            ORDER BY CreatedDate
        ];
    }

    /** A short, customer-free label: "Address Change request 00001041" or "Application AF-00000099". */
    @TestVisible
    private static String referenceFor(Id recordId) {
        if (recordId.getSobjectType() == Case.SObjectType) {
            Case request = [SELECT CaseNumber, RecordType.Name FROM Case WHERE Id = :recordId];
            String type = request.RecordType == null ? 'Service' : request.RecordType.Name;
            return type + ' request ' + request.CaseNumber;
        }
        if (recordId.getSobjectType() == ApplicationForm.SObjectType) {
            ApplicationForm application = [SELECT Name FROM ApplicationForm WHERE Id = :recordId];
            return 'Application ' + application.Name;
        }
        return String.valueOf(recordId);
    }

    /** The Slack text (Slack "mrkdwn"). Staff data only - no customer details. */
    @TestVisible
    private static String buildText(ProcessInstanceWorkitem item, String reference) {
        String link = URL.getOrgDomainUrl().toExternalForm() + '/lightning/r/' + item.ProcessInstance.TargetObjectId + '/view';
        return ':ballot_box_with_check: *Approval needed*: ' + reference
            + '\nApprover: ' + item.Actor.Name + '  |  Process: ' + item.ProcessInstance.ProcessDefinition.Name
            + '\nSubmitted by: ' + item.ProcessInstance.SubmittedBy.Name
            + '\n<' + link + '|Open in Salesforce to approve or reject>';
    }
}
