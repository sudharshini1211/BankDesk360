/**
 * WhatsAppService
 * Plan story WA (Phase 5C, "Should"): WhatsApp notifications through the Twilio WhatsApp Sandbox.
 * Notifications only - customers cannot chat with the assistant on WhatsApp (that stays on the website).
 *
 * What it sends (one short text, chosen here from the record):
 *   Record            When                                         Message
 *   ApplicationForm   Status = Approved / Rejected                  application decision
 *   Case              created (BD360_ request types)                request received + case number
 *   Case              Status = Closed                               request resolved
 *
 * The consent rule (the reason Account.WhatsApp_Opt_In__c exists):
 *   A message is sent ONLY when the customer's Person Account has WhatsApp_Opt_In__c = true
 *   and a mobile number. No opt-in = no message, never.
 *
 * Other rules:
 *   - Switch: WhatsApp_Setting__mdt.Default.Enabled__c. Off = nothing is sent.
 *   - Connection: Named Credential BD360_Twilio. The Twilio Account SID (in the URL) is in the setting,
 *     the Auth Token only in the External Credential (typed in Setup, never in code or git).
 *   - Every attempt writes one Integration_Log__c row (Service Name "WhatsApp"): message type, number
 *     masked to the last 4 digits, Twilio status code and status. The message text and full number are not stored.
 *   - No automatic retry: a notification is "nice to have"; the email is still the main channel.
 *   - Never throws: a WhatsApp problem never stops the business process.
 *   - "without sharing" for the same reason as EmailService: the async flow path may run as a user
 *     (e.g. a portal customer or an approver) who cannot see the customer record.
 *     setMyOptIn() only ever changes the logged-in portal customer's OWN account.
 */
public without sharing class WhatsAppService {

    public static final String SERVICE_NAME = 'WhatsApp';

    /** Tests can put their own setting here (custom metadata cannot be inserted in tests). */
    @TestVisible
    private static WhatsApp_Setting__mdt testSetting;

    public class Request {
        @InvocableVariable(label='Record Id' description='ApplicationForm or Case' required=true)
        public Id recordId;
    }

    public class Result {
        @InvocableVariable(label='Sent')
        public Boolean success = false;
        @InvocableVariable(label='Message')
        public String message;
    }

    /** What one WhatsApp message needs before it can be sent. */
    private class Note {
        String messageType;   // e.g. "Request Received" - stored in the log instead of the text
        String body;          // the text the customer reads
        Account customer;     // opt-in and mobile number
        Id applicationId;     // for the log
        Id caseId;            // for the log
    }

    // ---------------------------------------------------------------- entry points

    @InvocableMethod(label='BD360: Send WhatsApp Notification' description='Sends a WhatsApp update (Twilio Sandbox) for an application decision or a service request, only if the customer opted in. Never throws.' callout=true)
    public static List<Result> send(List<Request> requests) {
        // Salesforce allows no callout after a record was saved in the same transaction,
        // so all Twilio calls happen first and all log rows are saved together at the end.
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            results.add(prepareAndSend(request.recordId, logs));
        }
        IntegrationLogger.saveLogs(logs);
        return results;
    }

    /** Sends one notification; when nothing is sent, the reason is in the result (and in the log). */
    public static Result sendOne(Id recordId) {
        List<Integration_Log__c> logs = new List<Integration_Log__c>();
        Result result = prepareAndSend(recordId, logs);
        IntegrationLogger.saveLogs(logs);
        return result;
    }

    /** Builds the message for one record and sends it; the log row is added to logs (not saved yet). */
    private static Result prepareAndSend(Id recordId, List<Integration_Log__c> logs) {
        if (NotificationSwitch.isPaused()) {
            Result paused = new Result();
            paused.message = 'Not sent: notifications are paused for a data load.';
            return paused; // nothing sent, nothing logged
        }
        Result result = new Result();
        Note note;
        try {
            SObjectType type = recordId == null ? null : recordId.getSobjectType();
            if (type == ApplicationForm.SObjectType) {
                note = forApplication(recordId);
            } else if (type == Case.SObjectType) {
                note = forCase(recordId);
            } else {
                result.message = 'WhatsApp updates are only sent for applications and service requests.';
                return result;
            }
        } catch (SkipException skip) {
            result.message = skip.getMessage(); // e.g. a status that has no WhatsApp message
            return result;
        }
        return deliver(note, logs);
    }

    /**
     * Portal Profile page: the logged-in customer switches WhatsApp updates on or off.
     * Only the customer's own Person Account is changed. The date is kept as consent evidence.
     */
    @AuraEnabled
    public static Boolean setMyOptIn(Boolean optIn) {
        User me = [SELECT AccountId FROM User WHERE Id = :UserInfo.getUserId()];
        if (me.AccountId == null) {
            // Staff change the tick box on the customer record instead
            String text = 'Only a Net Banking customer can change this setting here.';
            AuraHandledException refused = new AuraHandledException(text);
            refused.setMessage(text);
            throw refused;
        }
        Account customer = new Account(Id = me.AccountId);
        customer.WhatsApp_Opt_In__c = optIn == true;
        customer.WhatsApp_Opt_In_Date__c = System.now();
        update customer;
        return customer.WhatsApp_Opt_In__c;
    }

    // ---------------------------------------------------------------- which message

    private static Note forApplication(Id applicationId) {
        ApplicationForm application = [SELECT Id, Name, Status__c, AccountId FROM ApplicationForm WHERE Id = :applicationId];
        Note note = new Note();
        note.applicationId = applicationId;
        if (application.Status__c == 'Approved') {
            note.messageType = 'Application Approved';
            note.body = 'Nexora Bank: good news! Your account application ' + application.Name
                + ' is approved. Watch your email for your Net Banking login.';
        } else if (application.Status__c == 'Rejected') {
            note.messageType = 'Application Decision';
            note.body = 'Nexora Bank: we have finished reviewing your application ' + application.Name
                + '. Please check your email for the details.';
        } else {
            throw new SkipException('No WhatsApp message for application status ' + application.Status__c + '.');
        }
        // A brand-new applicant has no customer record (and no WhatsApp consent) until the account is set up
        note.customer = loadCustomer(application.AccountId);
        return note;
    }

    private static Note forCase(Id caseId) {
        Case request = [SELECT Id, CaseNumber, Status, AccountId, RecordType.DeveloperName, RecordType.Name FROM Case WHERE Id = :caseId];
        String recordType = request.RecordType == null ? null : request.RecordType.DeveloperName;
        if (recordType == null || !recordType.startsWith('BD360_') || recordType == 'BD360_Chat_Handover') {
            throw new SkipException('Not a BankDesk360 service request - no WhatsApp message.');
        }
        String requestName = request.RecordType.Name;
        Note note = new Note();
        note.caseId = caseId;
        if (request.Status == 'Closed') {
            note.messageType = 'Request Resolved';
            note.body = 'Nexora Bank: your ' + requestName + ' request ' + request.CaseNumber
                + ' is resolved. Details are in Net Banking under Service Requests.';
        } else {
            note.messageType = 'Request Received';
            note.body = 'Nexora Bank: we received your ' + requestName + ' request ' + request.CaseNumber
                + '. Track it in Net Banking under Service Requests.';
        }
        note.customer = loadCustomer(request.AccountId);
        return note;
    }

    private static Account loadCustomer(Id accountId) {
        if (accountId == null) {
            return null;
        }
        List<Account> customers = [SELECT Id, Phone, PersonMobilePhone, WhatsApp_Opt_In__c FROM Account WHERE Id = :accountId];
        return customers.isEmpty() ? null : customers[0];
    }

    // ---------------------------------------------------------------- send and log

    private static Result deliver(Note note, List<Integration_Log__c> logs) {
        Result result = new Result();
        WhatsApp_Setting__mdt setting = getSetting();
        if (setting == null || setting.Enabled__c != true) {
            // Switched off: no attempt, so no log row (otherwise every request would add one)
            result.message = 'WhatsApp notifications are switched off (WhatsApp Setting).';
            return result;
        }
        String toNumber = note.customer == null ? null
            : normalisePhone(String.isNotBlank(note.customer.PersonMobilePhone) ? note.customer.PersonMobilePhone : note.customer.Phone,
                             setting == null ? null : setting.Country_Code__c);

        Integration_Log__c log = IntegrationLogger.newLog(SERVICE_NAME, 'Twilio Messages.json', 'POST',
            'Type: ' + note.messageType + ' | To: ' + maskNumber(toNumber));
        log.Application_Form__c = note.applicationId;
        log.Case__c = note.caseId;

        // 1. The checks that decide whether we may send at all
        String skipReason = whySkip(setting, note.customer, toNumber);
        if (skipReason != null) {
            result.message = skipReason;
            log.Response_Body__c = 'Not sent: ' + skipReason;
            logs.add(log);
            return result;
        }

        // 2. The Twilio call (form-encoded, as the Twilio Messages API expects)
        String namedCredential = String.isBlank(setting.Named_Credential__c) ? 'BD360_Twilio' : setting.Named_Credential__c;
        HttpRequest request = new HttpRequest();
        request.setEndpoint('callout:' + namedCredential + '/Accounts/' + setting.Account_Sid__c + '/Messages.json');
        request.setMethod('POST');
        request.setHeader('Content-Type', 'application/x-www-form-urlencoded');
        request.setTimeout(20000);
        request.setBody(
            'To=' + EncodingUtil.urlEncode('whatsapp:' + toNumber, 'UTF-8')
            + '&From=' + EncodingUtil.urlEncode(setting.From_Number__c, 'UTF-8')
            + messagePart(setting, note.body));

        Long started = System.currentTimeMillis();
        try {
            HttpResponse response = new Http().send(request);
            log.Duration_ms__c = System.currentTimeMillis() - started;
            log.Status_Code__c = response.getStatusCode();
            TwilioAnswer answer = readAnswer(response.getBody());
            // Only the Twilio status / error is kept - the answer also repeats the full number and the text
            log.Response_Body__c = 'status=' + answer.status + ' | code=' + answer.code + ' | ' + answer.message;
            log.Match_Status__c = IntegrationLogger.shorten(answer.status, 50);
            if (response.getStatusCode() == 200 || response.getStatusCode() == 201) {
                result.success = true;
                log.Success__c = true;
                result.message = 'WhatsApp ' + note.messageType + ' sent (Twilio status ' + answer.status + ').';
            } else {
                result.message = 'WhatsApp not sent: Twilio ' + response.getStatusCode() + ' ' + answer.message;
                log.Error_Message__c = IntegrationLogger.shorten(result.message, 32000);
            }
        } catch (Exception error) {
            // Timeout, or the running user has no access to the External Credential
            log.Duration_ms__c = System.currentTimeMillis() - started;
            result.message = 'WhatsApp not sent: ' + error.getMessage();
            log.Error_Message__c = IntegrationLogger.shorten(result.message, 32000);
        }
        logs.add(log);
        return result;
    }

    /**
     * The message itself. Plain text goes in "Body". When the setting names a Twilio content template
     * (new trial senders accept only templates), the text is sent as its variable {{1}} instead.
     */
    @TestVisible
    private static String messagePart(WhatsApp_Setting__mdt setting, String text) {
        if (String.isBlank(setting.Content_Sid__c)) {
            return '&Body=' + EncodingUtil.urlEncode(text, 'UTF-8');
        }
        String variables = JSON.serialize(new Map<String, String>{ '1' => text });
        return '&ContentSid=' + EncodingUtil.urlEncode(setting.Content_Sid__c, 'UTF-8')
            + '&ContentVariables=' + EncodingUtil.urlEncode(variables, 'UTF-8');
    }

    /** Returns why the message must not be sent, or null when everything is in place. */
    @TestVisible
    private static String whySkip(WhatsApp_Setting__mdt setting, Account customer, String toNumber) {
        if (setting == null || setting.Enabled__c != true) {
            return 'WhatsApp notifications are switched off (WhatsApp Setting).';
        }
        if (String.isBlank(setting.Account_Sid__c) || String.isBlank(setting.From_Number__c)) {
            return 'WhatsApp Setting is missing the Twilio Account SID or the From number.';
        }
        if (customer == null) {
            return 'No customer record yet - no WhatsApp consent.';
        }
        if (customer.WhatsApp_Opt_In__c != true) {
            return 'Customer has not opted in to WhatsApp.';
        }
        if (toNumber == null) {
            return 'Customer has no valid mobile number.';
        }
        return null;
    }

    /**
     * Postel's law: accept "98765 43210", "+91-98765-43210", "919876543210"; send "+919876543210".
     * Returns null when the number cannot be a mobile number.
     */
    @TestVisible
    private static String normalisePhone(String phone, String countryCode) {
        if (String.isBlank(phone)) {
            return null;
        }
        Boolean hasPlus = phone.trim().startsWith('+');
        String digits = phone.replaceAll('[^0-9]', '');
        String code = String.isBlank(countryCode) ? '+91' : countryCode.trim();
        if (hasPlus && digits.length() >= 10) {
            return '+' + digits;
        }
        if (digits.length() == 10) {
            return code + digits;
        }
        if (digits.length() == 12 && digits.startsWith(code.replace('+', ''))) {
            return '+' + digits;
        }
        return null;
    }

    /** "+919876543210" becomes "••••3210" for the log. */
    @TestVisible
    private static String maskNumber(String phone) {
        if (String.isBlank(phone) || phone.length() < 4) {
            return '(none)';
        }
        return '••••' + phone.right(4);
    }

    /** The few fields we keep from Twilio's JSON answer (success: status; error: code + message). */
    @TestVisible
    private class TwilioAnswer {
        @TestVisible String status;
        @TestVisible String code;
        @TestVisible String message = '';
    }

    @TestVisible
    private static TwilioAnswer readAnswer(String body) {
        TwilioAnswer answer = new TwilioAnswer();
        try {
            Map<String, Object> data = (Map<String, Object>) JSON.deserializeUntyped(body);
            answer.status = data.get('status') == null ? null : String.valueOf(data.get('status'));
            answer.code = data.get('code') == null ? null : String.valueOf(data.get('code'));
            answer.message = data.get('message') == null ? '' : String.valueOf(data.get('message'));
        } catch (Exception notJson) {
            answer.message = 'Answer was not JSON.';
        }
        return answer;
    }

    private static WhatsApp_Setting__mdt getSetting() {
        return testSetting != null ? testSetting : WhatsApp_Setting__mdt.getInstance('Default');
    }

    public class SkipException extends Exception {}
}
