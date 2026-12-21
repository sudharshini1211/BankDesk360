/**
 * SlackAlertService
 * Plan story SL (user decision, 11 Dec): Slack alerts for BANK STAFF. Customers get WhatsApp, staff get Slack.
 *
 * Flow "BD360 Case Slack Alert" calls this after every case save that is new, changes Escalation Level, or
 * changes Status (A106: status changes and closed cases; "Escalated" is skipped - the L2/L3 alert covers it).
 * The Slack call runs in a background job (SendJob), because a callout cannot run before the save commits:
 *   When                                   Slack channel (Slack_Setting__mdt.Default)
 *   new BankDesk360 request (L1, or L2)    the channel of the case's level
 *   Escalation Level changes to L2         L2 channel (team leads)  - SLA warning
 *   Escalation Level changes to L3         L3 channel (managers)    - SLA breached
 *
 * Privacy rule: the message carries only case number, request type, priority, level, owner, SLA due time
 * and a link to the case. NO customer name, account number, phone, address or subject text.
 *
 * Other rules (same as WhatsAppService):
 *   - Switch: Slack_Setting__mdt.Default.Enabled__c. Off = nothing is sent and nothing is logged.
 *   - Connection: Named Credential BD360_Slack (Slack Web API, chat.postMessage). The bot token is only in the
 *     External Credential BD360_Slack (typed in Setup, never in code or git).
 *   - Every attempt writes one Integration_Log__c row (Service Name "Slack"): channel, level, status code, Slack answer.
 *   - No automatic retry: the bell notification and the escalation email stay the official alerts.
 *   - Never throws: a Slack problem never stops the business process.
 *   - "without sharing": the async path may run as a portal customer, who cannot see queues or milestones.
 */
public without sharing class SlackAlertService {

    public static final String SERVICE_NAME = 'Slack';

    /** Tests can put their own setting here (custom metadata cannot be inserted in tests). */
    @TestVisible
    public static Slack_Setting__mdt testSetting;

    /** Alert types the flow passes in (empty = New / Escalation, decided by the case's level). */
    public static final String TYPE_STATUS = 'Status';

    public class Request {
        @InvocableVariable(label='Case Id' required=true)
        public Id caseId;
        @InvocableVariable(label='Alert Type' description='New, Escalation or Status (status change incl. Closed). Empty = New/Escalation.')
        public String alertType;
        @InvocableVariable(label='Previous Status' description='Status before this save (only for Alert Type = Status)')
        public String previousStatus;
    }

    public class Result {
        @InvocableVariable(label='Sent')
        public Boolean success = false;
        @InvocableVariable(label='Message')
        public String message;
    }

    // ---------------------------------------------------------------- entry points

    /**
     * Called by the flow right after the case is saved. A callout is not allowed before the save is
     * committed, so this only queues one background job (SendJob) that makes the Slack calls.
     */
    @InvocableMethod(label='BD360: Send Slack Staff Alert' description='Queues a Slack post for a new, escalated, status-changed or closed service request to the channel of its level (L1/L2/L3). No customer data. Never throws.')
    public static void send(List<Request> requests) {
        List<Request> alerts = new List<Request>();
        for (Request request : requests) {
            if (request.caseId != null) {
                alerts.add(request);
            }
        }
        Slack_Setting__mdt setting = getSetting();
        if (alerts.isEmpty() || setting == null || setting.Enabled__c != true) {
            return; // switched off: no job, no log
        }
        System.enqueueJob(new SendJob(alerts));
    }

    /** The background job: posts the alerts (callouts allowed here). */
    public class SendJob implements Queueable, Database.AllowsCallouts {
        private List<Request> alerts;
        public SendJob(List<Request> alerts) {
            this.alerts = alerts;
        }
        public void execute(QueueableContext context) {
            sendAlerts(alerts);
        }
    }

    /** Posts the New / Escalation alert for these cases now (used by scripts and tests). */
    public static List<Result> sendNow(List<Id> caseIds) {
        List<Request> alerts = new List<Request>();
        for (Id caseId : caseIds) {
            Request alert = new Request();
            alert.caseId = caseId;
            alerts.add(alert);
        }
        return sendAlerts(alerts);
    }

    /** Posts one alert per request now. All Slack calls first, then all log rows are saved together. */
    public static List<Result> sendAlerts(List<Request> alerts) {
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        List<Result> results = new List<Result>();
        for (Request alert : alerts) {
            results.add(sendOne(alert, logs));
        }
        saveLogs(logs);
        return results;
    }

    /**
     * Saves the Slack log rows in system mode (this class is "without sharing").
     * Why not IntegrationLogger.saveLogs: an SLA escalation runs as the customer who created the case,
     * and by then the case belongs to a staff queue the customer cannot see, so a "with sharing" save
     * refuses the link to the case and the row was lost (issue #115).
     * If a row still fails, it is saved again without the case link (the case number is in Request Body),
     * so every Slack attempt leaves a log row.
     */
    public static void saveLogs(List<Integration_Log__c> logs) {
        if (logs.isEmpty()) {
            return;
        }
        Database.SaveResult[] results = Database.insert(logs, false);
        List<Integration_Log__c> retry = new List<Integration_Log__c>();
        for (Integer i = 0; i < results.size(); i++) {
            if (!results[i].isSuccess()) {
                System.debug(LoggingLevel.ERROR, 'Slack log not saved, retrying without the case link: ' + results[i].getErrors());
                Integration_Log__c copy = logs[i].clone(false, true);
                copy.Case__c = null;
                retry.add(copy);
            }
        }
        IntegrationLogger.saveLogs(retry);
    }

    /** Builds and posts the alert for one case; the log row is added to logs (not saved yet). */
    private static Result sendOne(Request alert, List<Integration_Log__c> logs) {
        Id caseId = alert.caseId;
        Boolean statusChange = alert.alertType == TYPE_STATUS;
        Result result = new Result();
        Slack_Setting__mdt setting = getSetting();
        if (setting == null || setting.Enabled__c != true) {
            result.message = 'Slack alerts are switched off (Slack Setting).';
            return result;
        }

        List<Case> cases = [
            SELECT Id, CaseNumber, Priority, Status, Escalation_Level__c, Owner.Name,
                   RecordType.Name, RecordType.DeveloperName
            FROM Case WHERE Id = :caseId
        ];
        if (cases.isEmpty()) {
            result.message = 'Case not found.';
            return result;
        }
        Case request = cases[0];
        String recordType = request.RecordType == null ? null : request.RecordType.DeveloperName;
        if (recordType == null || !recordType.startsWith('BD360_')) {
            result.message = 'Not a BankDesk360 service request - no Slack alert.';
            return result;
        }

        String level = String.isBlank(request.Escalation_Level__c) ? 'L1' : request.Escalation_Level__c;
        String channel = channelFor(setting, level);
        String summary = 'Level: ' + level + ' | Channel: ' + channel + ' | Case: ' + request.CaseNumber;
        if (statusChange) {
            summary = 'Status: ' + alert.previousStatus + ' -> ' + request.Status + ' | ' + summary;
        }
        Integration_Log__c log = IntegrationLogger.newLog(SERVICE_NAME, 'Slack chat.postMessage', 'POST', summary);
        log.Case__c = request.Id;

        if (String.isBlank(channel)) {
            result.message = 'Slack Setting has no channel for level ' + level + '.';
            log.Response_Body__c = 'Not sent: ' + result.message;
            logs.add(log);
            return result;
        }

        // The Slack call (shared with SlackApprovalAlertService)
        String text = statusChange
            ? buildStatusText(request, level, alert.previousStatus)
            : buildText(request, level, dueTime(request.Id));
        result.success = postMessage(setting, channel, text, log);
        result.message = result.success ? 'Slack ' + level + ' alert posted to ' + channel + '.' : log.Error_Message__c;
        logs.add(log);
        return result;
    }

    /**
     * Posts one message to one Slack channel and fills the log row (status, Slack answer, error).
     * Used by this class and by SlackApprovalAlertService. Never throws. Returns true when Slack said ok.
     */
    public static Boolean postMessage(Slack_Setting__mdt setting, String channel, String text, Integration_Log__c log) {
        // JSON body; the bot token header comes from the Named Credential
        String namedCredential = String.isBlank(setting.Named_Credential__c) ? 'BD360_Slack' : setting.Named_Credential__c;
        HttpRequest call = new HttpRequest();
        call.setEndpoint('callout:' + namedCredential + '/chat.postMessage');
        call.setMethod('POST');
        call.setHeader('Content-Type', 'application/json; charset=utf-8');
        call.setTimeout(20000);
        call.setBody(JSON.serialize(new Map<String, Object>{ 'channel' => channel, 'text' => text }));

        Long started = System.currentTimeMillis();
        try {
            HttpResponse response = new Http().send(call);
            log.Duration_ms__c = System.currentTimeMillis() - started;
            log.Status_Code__c = response.getStatusCode();
            // Slack answers HTTP 200 even for errors: {"ok": false, "error": "channel_not_found"}
            SlackAnswer answer = readAnswer(response.getBody());
            log.Response_Body__c = 'ok=' + answer.ok + (answer.error == null ? '' : ' | error=' + answer.error);
            log.Match_Status__c = answer.ok ? 'ok' : IntegrationLogger.shorten(answer.error, 50);
            if (response.getStatusCode() == 200 && answer.ok) {
                log.Success__c = true;
                return true;
            }
            log.Error_Message__c = 'Slack alert not sent: ' + response.getStatusCode() + ' ' + answer.error;
        } catch (Exception error) {
            // Timeout, or the running user has no access to the External Credential
            log.Duration_ms__c = System.currentTimeMillis() - started;
            log.Error_Message__c = IntegrationLogger.shorten('Slack alert not sent: ' + error.getMessage(), 32000);
        }
        return false;
    }

    // ---------------------------------------------------------------- message parts

    /** L1 -> L1 channel, L2 -> team leads, L3 -> managers. */
    @TestVisible
    private static String channelFor(Slack_Setting__mdt setting, String level) {
        if (level == 'L3') {
            return setting.L3_Channel__c;
        }
        if (level == 'L2') {
            return setting.L2_Channel__c;
        }
        return setting.L1_Channel__c;
    }

    /** The Slack text (Slack "mrkdwn": *bold*, <link|label>). Staff data only - no customer details. */
    @TestVisible
    private static String buildText(Case request, String level, Datetime due) {
        String headline;
        if (level == 'L3') {
            headline = ':rotating_light: *L3 - SLA breached*';
        } else if (level == 'L2') {
            headline = ':warning: *L2 - SLA warning*';
        } else {
            headline = ':inbox_tray: *L1 - New request*';
        }
        String link = URL.getOrgDomainUrl().toExternalForm() + '/lightning/r/Case/' + request.Id + '/view';
        return headline + ': ' + request.RecordType.Name + ' request *' + request.CaseNumber + '*'
            + '\nPriority: ' + request.Priority + '  |  Status: ' + request.Status
            + '\nOwner: ' + request.Owner.Name
            + '\nSLA due: ' + (due == null ? 'no open milestone' : due.format('dd MMM, hh:mm a', 'Asia/Kolkata') + ' IST')
            + '\n<' + link + '|Open case in Salesforce>';
    }

    /**
     * Status change or closed case (user decision 14 Dec, A106). Goes to the channel of the case's current level.
     * Staff data only: no subject, description, resolution text or customer details.
     */
    @TestVisible
    private static String buildStatusText(Case request, String level, String previousStatus) {
        String headline = request.Status == 'Closed'
            ? ':white_check_mark: *Closed*'
            : ':arrows_counterclockwise: *Status changed*';
        String link = URL.getOrgDomainUrl().toExternalForm() + '/lightning/r/Case/' + request.Id + '/view';
        return headline + ': ' + request.RecordType.Name + ' request *' + request.CaseNumber + '*'
            + '\nStatus: ' + request.Status + (String.isBlank(previousStatus) ? '' : ' (was ' + previousStatus + ')')
            + '  |  Priority: ' + request.Priority + '  |  Level: ' + level
            + '\nOwner: ' + request.Owner.Name
            + '\n<' + link + '|Open case in Salesforce>';
    }

    /** Target time of the case's open SLA milestone, or null. */
    private static Datetime dueTime(Id caseId) {
        List<CaseMilestone> open = [
            SELECT TargetDate FROM CaseMilestone
            WHERE CaseId = :caseId AND IsCompleted = false
            ORDER BY TargetDate LIMIT 1
        ];
        return open.isEmpty() ? null : open[0].TargetDate;
    }

    /** The two fields we keep from Slack's JSON answer. */
    @TestVisible
    private class SlackAnswer {
        @TestVisible Boolean ok = false;
        @TestVisible String error;
    }

    @TestVisible
    private static SlackAnswer readAnswer(String body) {
        SlackAnswer answer = new SlackAnswer();
        try {
            Map<String, Object> data = (Map<String, Object>) JSON.deserializeUntyped(body);
            answer.ok = data.get('ok') == true;
            answer.error = data.get('error') == null ? null : String.valueOf(data.get('error'));
        } catch (Exception notJson) {
            answer.error = 'Answer was not JSON.';
        }
        return answer;
    }

    /** The Slack Setting (Default record); in tests only the one a test sets. */
    public static Slack_Setting__mdt getSetting() {
        if (testSetting != null) {
            return testSetting;
        }
        // In tests Slack stays off unless the test sets testSetting: otherwise every test that creates a case
        // would also queue a Slack post and use that test's own callout mock (issue #115).
        if (Test.isRunningTest() || NotificationSwitch.isPaused()) {
            return null; // tests, or a data load has paused all notifications: Slack counts as off
        }
        return Slack_Setting__mdt.getInstance('Default');
    }
}
