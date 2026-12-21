/**
 * EmailService
 * Sends the 15 Nexora Bank email templates (folder "BD360 Templates", see PROJECT_DOCUMENTATION.md section 15).
 * One place for all CUSTOMER emails, so every flow uses the same rules.
 * Staff get no email (user decision 14 Dec): staff alerts are the bell notification + Slack (SlackAlertService).
 *
 *   Record            Template (when templateName is empty, it is chosen here)        Sent to
 *   ApplicationForm   Submitted -> T01, Documents Requested -> T02,                   the applicant's email
 *                     Approved -> T03, Rejected -> T04
 *   Case              open: Card Block T08, Fee Dispute T09, Address Change T10,      the customer (Case.ContactId)
 *                     Statement T11; Closed: Debit Card with card -> T12, else T13
 *   IssuedCard        T14 (card expiry reminder)                                       the card holder
 *   OTP               T07 through sendOtp() (StepUpVerificationService)                the customer
 *
 * Placeholders the Classic merge cannot fill ({APPLICANT_FIRST_NAME}, {ACCOUNT_TYPE}, {OTP_CODE}, {REQUEST_TYPE})
 * are replaced here. Every send writes one Integration Log row (template + success/error, never the email text).
 * An email problem never stops the business process: errors are logged and returned, not thrown.
 *
 * Daily email limit (issue #111, user decision 13 Dec): this org may send only 15 emails a day to typed email
 * addresses. The code treats emails to portal users as free, but the 14 Dec check suggests they do count (external users). So when the person has an
 * active portal user, the email is sent to that User record (setTargetObjectId) and costs nothing; otherwise
 * (applicants who are not customers yet) it goes to the email address as before.
 * The Approved email (T03) waits for the Net Banking login: PortalUserSetupJob sends it right after it creates
 * the portal user (sendApprovedNow), so it is free and the username in it already exists.
 *
 * Copy in Salesforce (issue #111, user decision 14 Dec): Gmail blocks mail from this org (no DKIM, no own domain),
 * so every email is also saved as an EmailMessage record on the application / case / card / customer. Staff see it
 * in the record's Emails list (status Sent, or Draft when Salesforce could not send it). An OTP code is masked in
 * the copy; saving the copy never stops the business process.
 * "without sharing": the async flow path may run as a user who cannot see the applicant or the queue members.
 */
public without sharing class EmailService {

    public static final String OTP_TEMPLATE = 'BD360_OTP_Verification';
    /** Old staff escalation template (T15). No longer sent: staff alerts moved to Slack (14 Dec). */
    public static final String STAFF_TEMPLATE = 'BD360_Staff_Escalation';
    public static final String APPROVED_TEMPLATE = 'BD360_Application_Approved';
    /** Log name of the long statement email (A107); it has no Classic template. */
    public static final String STATEMENT_EMAIL = 'BD360_Long_Statement_PDF';

    /** Tests cannot create portal users: a test can say "this contact has this user" here. */
    @TestVisible
    private static Map<Id, Id> testUserIdByContactId;

    /** Tests read the prepared messages here (they are not really delivered in tests). */
    @TestVisible
    private static List<Messaging.SingleEmailMessage> preparedMessages = new List<Messaging.SingleEmailMessage>();

    public class Request {
        @InvocableVariable(label='Record Id' description='ApplicationForm, Case or IssuedCard' required=true)
        public Id recordId;
        @InvocableVariable(label='Template API name' description='Leave empty to choose from the record status / type')
        public String templateName;
    }

    public class Result {
        @InvocableVariable(label='Sent')
        public Boolean success = false;
        @InvocableVariable(label='Message')
        public String message;
    }

    /** What one email needs before it can be sent. */
    private class Mail {
        String templateName;
        Id whoId;                       // Contact for {!Contact.FirstName}; null for applicants and staff
        List<String> toAddresses = new List<String>(); // email addresses or contact Ids (count against the daily limit)
        List<Id> targetUserIds = new List<Id>();       // users (staff or portal customers): free, one email each
        Map<String, String> placeholders = new Map<String, String>();
        Id applicationId;               // for the log
        Id caseId;                      // for the log
        Id copyRecordId;                // record that keeps the Salesforce copy when there is no relatedId (OTP: the customer)
        // Emails without a Classic template (long statement PDF, A107): subject + HTML body written in Apex
        String subject;
        String htmlBody;
        Messaging.EmailFileAttachment attachment;
    }

    @InvocableMethod(label='BD360: Send Email Template' description='Sends a BD360 email template for an application, case or card. Never throws.')
    public static List<Result> send(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            results.add(sendOne(request.recordId, request.templateName));
        }
        return results;
    }

    /** Sends one email; the reason is in the result when nothing is sent. */
    public static Result sendOne(Id recordId, String templateName) {
        return sendOne(recordId, templateName, true);
    }

    /**
     * T03 Approved, called by PortalUserSetupJob after it created the portal user (no waiting any more).
     * When the portal user could not be created, the email still goes to the applicant's address.
     */
    public static Result sendApprovedNow(Id applicationId) {
        return sendOne(applicationId, APPROVED_TEMPLATE, false);
    }

    /**
     * Same as sendApprovedNow, for several applications, in a separate transaction (issue #113).
     * PortalUserSetupJob has just inserted Users (setup records); saving the email log and the EmailMessage copy
     * in that same transaction is refused by Salesforce ("mixed DML"), so the emails go out from here instead.
     */
    @future
    public static void sendApprovedEmailsLater(List<Id> applicationIds) {
        for (Id applicationId : applicationIds) {
            sendApprovedNow(applicationId);
        }
    }

    /** waitForLogin = true: an Approved email is held back until the portal user exists (see the class comment). */
    private static Result sendOne(Id recordId, String templateName, Boolean waitForLogin) {
        Result result = new Result();
        Mail mail;
        try {
            SObjectType type = recordId == null ? null : recordId.getSobjectType();
            if (templateName == STAFF_TEMPLATE) {
                // Staff emails were removed on 14 Dec: staff are alerted by the bell notification and Slack
                result.message = 'Staff emails are switched off: staff alerts go to Slack.';
                return result;
            }
            if (type == ApplicationForm.SObjectType) {
                mail = forApplication(recordId, templateName, waitForLogin);
            } else if (type == Case.SObjectType) {
                mail = forCase(recordId, templateName);
            } else if (type == IssuedCard.SObjectType) {
                mail = forCard(recordId, templateName);
            } else {
                result.message = 'Emails are only sent for applications, cases and cards.';
                return result;
            }
        } catch (MailException skip) {
            result.message = skip.getMessage(); // nothing to send, e.g. no email on file
            return result;
        }
        return deliver(mail, recordId);
    }

    /**
     * A107: emails the approved long statement (PDF attached) to the customer of the case.
     * Same rules as every other email: pause switch, portal user first (free), log row and a copy on the case.
     */
    public static Result sendStatement(Id caseId, Blob pdf, String fileName, Date fromDate, Date toDate) {
        Case request = [SELECT Id, CaseNumber, CreatedDate, ContactId, Contact.FirstName, Contact.Email FROM Case WHERE Id = :caseId];
        if (request.ContactId == null || String.isBlank(request.Contact.Email)) {
            Result noEmail = new Result();
            noEmail.message = 'The customer has no email address.';
            return noEmail;
        }
        Mail mail = new Mail();
        mail.templateName = STATEMENT_EMAIL; // name used in the log only (no Classic template)
        mail.caseId = caseId;
        addCustomer(mail, request.ContactId, request.ContactId);
        String period = fromDate.format() + ' to ' + toDate.format();
        mail.subject = 'Your Nexora Bank account statement (' + period + ')';
        mail.htmlBody = '<p>Dear ' + (String.isBlank(request.Contact.FirstName) ? 'customer' : request.Contact.FirstName.escapeHtml4()) + ',</p>'
            + '<p>As requested in service request ' + request.CaseNumber + ' on ' + request.CreatedDate.date().format()
            + ', your account statement for ' + period + ' is attached as a PDF.</p>'
            + '<p>Statement period: ' + period + '<br/>Requested on: ' + request.CreatedDate.date().format() + '</p>'
            + '<p>Nexora Bank will never ask for your password or one-time code by email or phone.</p>'
            + '<p>Nexora Bank (fictional bank - demo with synthetic data)</p>';
        Messaging.EmailFileAttachment file = new Messaging.EmailFileAttachment();
        file.setFileName(fileName);
        file.setContentType('application/pdf');
        file.setBody(pdf);
        mail.attachment = file;
        return deliver(mail, caseId);
    }

    /** T07 - called by StepUpVerificationService. Returns true when the template email was handed over. */
    public static Boolean sendOtp(Account customer, String code, String requestType) {
        Mail mail = new Mail();
        mail.templateName = OTP_TEMPLATE;
        mail.whoId = customer.PersonContactId;
        mail.copyRecordId = customer.Id;
        addCustomer(mail, customer.PersonContactId, customer.PersonEmail);
        mail.placeholders.put('{OTP_CODE}', code);
        mail.placeholders.put('{REQUEST_TYPE}', requestType == null ? 'your request' : requestType);
        return deliver(mail, null).success;
    }

    // ---------------------------------------------------------------- who gets what

    private static Mail forApplication(Id applicationId, String templateName, Boolean waitForLogin) {
        ApplicationForm application = [SELECT Id, Status__c, Account.PersonContactId FROM ApplicationForm WHERE Id = :applicationId];
        Mail mail = new Mail();
        mail.applicationId = applicationId;
        mail.templateName = String.isNotBlank(templateName) ? templateName : applicationTemplate(application.Status__c);
        if (mail.templateName == null) {
            throw new MailException('No email for application status ' + application.Status__c + '.');
        }
        List<Applicant> people = [SELECT FirstName, Email FROM Applicant WHERE ApplicationFormId = :applicationId ORDER BY CreatedDate LIMIT 1];
        if (people.isEmpty() || String.isBlank(people[0].Email)) {
            throw new MailException('The applicant has no email address.');
        }
        // Customer already has a portal user (after approval) -> free email to the user; else the applicant's address
        Id contactId = application.Account == null ? null : application.Account.PersonContactId;
        Id userId = portalUserId(contactId);
        if (waitForLogin && mail.templateName == APPROVED_TEMPLATE && userId == null) {
            throw new MailException('Approved email waits for the Net Banking login (PortalUserSetupJob sends it).');
        }
        if (userId != null) {
            mail.targetUserIds.add(userId);
        } else {
            mail.toAddresses.add(people[0].Email);
        }
        mail.placeholders.put('{APPLICANT_FIRST_NAME}', String.isBlank(people[0].FirstName) ? 'there' : people[0].FirstName);
        // Net Banking username = email + ".bd360" (same rule as PortalUserSetupJob); used by the Approved email
        mail.placeholders.put('{NET_BANKING_USERNAME}', people[0].Email + '.bd360');
        List<ApplicationFormProduct> products = [SELECT Product.Name FROM ApplicationFormProduct WHERE ApplicationFormId = :applicationId LIMIT 1];
        mail.placeholders.put('{ACCOUNT_TYPE}', products.isEmpty() || products[0].Product == null ? 'Nexora Bank account' : products[0].Product.Name);
        return mail;
    }

    @TestVisible
    private static String applicationTemplate(String status) {
        switch on status {
            when 'Submitted' { return 'BD360_Application_Received'; }
            when 'Documents Requested' { return 'BD360_Documents_Required'; }
            when 'Approved' { return 'BD360_Application_Approved'; }
            when 'Rejected' { return 'BD360_Application_Rejected'; }
            when else { return null; }
        }
    }

    private static Mail forCase(Id caseId, String templateName) {
        Case request = [SELECT Id, Status, ContactId, Contact.Email, Issued_Card__c, RecordType.DeveloperName, Long_Statement__c
                        FROM Case WHERE Id = :caseId];
        if (String.isBlank(templateName) && request.Long_Statement__c == true) {
            // A107: a statement longer than 12 months is answered by the PDF email (sendStatement) only;
            // the "statement ready" and "request resolved" emails would be wrong or doubled
            throw new MailException('Long statement: the customer gets the PDF email after approval instead.');
        }
        Mail mail = new Mail();
        mail.caseId = caseId;
        mail.templateName = String.isNotBlank(templateName) ? templateName
            : caseTemplate(request.RecordType.DeveloperName, request.Status, request.Issued_Card__c != null);
        if (mail.templateName == null) {
            throw new MailException('No customer email for this request type / status.');
        }
        if (request.ContactId == null || String.isBlank(request.Contact.Email)) {
            throw new MailException('The customer has no email address.');
        }
        mail.whoId = request.ContactId;
        addCustomer(mail, request.ContactId, request.ContactId);
        return mail;
    }

    @TestVisible
    private static String caseTemplate(String recordType, String status, Boolean hasCard) {
        if (recordType == null || !recordType.startsWith('BD360_')) {
            return null; // only BankDesk360 requests
        }
        if (status == 'Closed') {
            return (recordType == 'BD360_Debit_Card_Request' && hasCard) ? 'BD360_Debit_Card_Issued' : 'BD360_Request_Resolved';
        }
        switch on recordType {
            when 'BD360_Card_Block' { return 'BD360_Card_Blocked'; }
            when 'BD360_Fee_Dispute' { return 'BD360_Fee_Dispute_Received'; }
            when 'BD360_Address_Change' { return 'BD360_Address_Change_Received'; }
            when 'BD360_Statement_Request' { return 'BD360_Statement_Ready'; }
            when else { return null; } // a new debit card request gets its email when the card is issued
        }
    }

    private static Mail forCard(Id cardId, String templateName) {
        IssuedCard card = [SELECT Id, Account.PersonContactId, Account.PersonEmail FROM IssuedCard WHERE Id = :cardId];
        if (card.Account == null || card.Account.PersonContactId == null || String.isBlank(card.Account.PersonEmail)) {
            throw new MailException('The card holder has no email address.');
        }
        Mail mail = new Mail();
        mail.templateName = String.isNotBlank(templateName) ? templateName : 'BD360_Card_Expiry_Reminder';
        mail.whoId = card.Account.PersonContactId;
        addCustomer(mail, card.Account.PersonContactId, card.Account.PersonContactId);
        return mail;
    }

    // ---------------------------------------------------------------- free email to users (issue #111)

    /** The customer's portal user when there is one (free), otherwise the fallback (email address or contact Id). */
    private static void addCustomer(Mail mail, Id contactId, String fallback) {
        Id userId = portalUserId(contactId);
        if (userId != null) {
            mail.targetUserIds.add(userId);
        } else {
            mail.toAddresses.add(fallback);
        }
    }

    /** Id of the active portal user of a customer contact, or null. */
    private static Id portalUserId(Id contactId) {
        if (contactId == null) {
            return null;
        }
        if (testUserIdByContactId != null) {
            return testUserIdByContactId.get(contactId);
        }
        List<User> users = [SELECT Id FROM User WHERE ContactId = :contactId AND IsActive = true LIMIT 1];
        return users.isEmpty() ? null : users[0].Id;
    }

    // ---------------------------------------------------------------- render, send, log

    private static Result deliver(Mail mail, Id relatedId) {
        Result result = new Result();
        if (NotificationSwitch.isPaused()) {
            // A data load has paused all notifications (BD360 Notification Switch): nothing is sent or logged
            result.message = mail.templateName + ' not sent: notifications are paused for a data load.';
            return result;
        }
        Integration_Log__c log = IntegrationLogger.newLog('Email', mail.templateName, 'EMAIL', null);
        log.Application_Form__c = mail.applicationId;
        log.Case__c = mail.caseId;
        List<Messaging.SingleEmailMessage> messages = new List<Messaging.SingleEmailMessage>();
        try {
            messages = build(mail, relatedId);
            preparedMessages.addAll(messages);
            Messaging.sendEmail(messages);
            result.success = true;
            result.message = 'Sent ' + mail.templateName + ' to ' + mail.targetUserIds.size() + ' user(s) (free) and '
                + mail.toAddresses.size() + ' address(es) (counted).';
            log.Success__c = true;
        } catch (Exception error) {
            // Usually Deliverability is not "All email" (runbook R8) or the template is missing
            result.message = mail.templateName + ' not sent: ' + error.getMessage();
            log.Error_Message__c = IntegrationLogger.shorten(result.message, 32000);
        }
        result.message += saveCopies(mail, messages, relatedId != null ? relatedId : mail.copyRecordId, result.success);
        log.Response_Body__c = result.message;
        IntegrationLogger.saveLogs(new List<Integration_Log__c>{ log });
        return result;
    }

    /**
     * Saves each prepared email as an EmailMessage on the record, so it can be shown inside Salesforce.
     * Returns a short note for the log; never throws.
     */
    private static String saveCopies(Mail mail, List<Messaging.SingleEmailMessage> messages, Id recordId, Boolean sent) {
        if (messages.isEmpty() || recordId == null) {
            return '';
        }
        try {
            // email address of each user the emails went to (the copy shows a readable "To")
            Set<Id> userIds = new Set<Id>(mail.targetUserIds);
            Map<Id, User> userById = new Map<Id, User>([SELECT Id, Email FROM User WHERE Id IN :userIds]);
            String code = mail.placeholders.get('{OTP_CODE}');

            List<EmailMessage> copies = new List<EmailMessage>();
            for (Messaging.SingleEmailMessage message : messages) {
                EmailMessage copy = new EmailMessage();
                copy.Subject = message.getSubject();
                // Normally the code is masked. Demo switch on (A113): keep the code so the tester can read it here.
                copy.HtmlBody = showDemoOtp() ? message.getHtmlBody() : maskCode(message.getHtmlBody(), code);
                copy.FromName = senderName();
                copy.FromAddress = senderAddress();
                copy.ToAddress = message.getTargetObjectId() != null && userById.containsKey(message.getTargetObjectId())
                    ? userById.get(message.getTargetObjectId()).Email
                    : String.join(message.getToAddresses() == null ? new List<String>() : message.getToAddresses(), '; ');
                copy.Incoming = false;
                copy.MessageDate = System.now();
                // 3 = Sent, 5 = Draft (Salesforce could not send it). With an attachment the copy starts as Draft:
                // Salesforce only lets a file be added to a Draft email (#124); it is set to Sent just below.
                copy.Status = (sent && mail.attachment == null) ? '3' : '5';
                if (recordId.getSobjectType() == Case.SObjectType) {
                    copy.ParentId = recordId;     // a case shows it in its feed and Emails list
                } else {
                    copy.RelatedToId = recordId;  // application, card or customer
                }
                copies.add(copy);
            }
            insert copies;
            // #124: the long statement PDF is also attached to the copy, so staff see the email exactly as sent
            if (mail.attachment != null) {
                List<ContentVersion> files = new List<ContentVersion>();
                for (EmailMessage copy : copies) {
                    files.add(new ContentVersion(Title = mail.attachment.getFileName().removeEndIgnoreCase('.pdf'),
                        PathOnClient = mail.attachment.getFileName(), VersionData = mail.attachment.getBody(),
                        FirstPublishLocationId = copy.Id));
                }
                insert files;
                if (sent) {
                    for (EmailMessage copy : copies) {
                        copy.Status = '3'; // now Sent, with the PDF attached
                    }
                    update copies;
                }
            }
            return ' Copy saved in Salesforce.';
        } catch (Exception error) {
            return ' Copy not saved: ' + error.getMessage();
        }
    }

    /** Tests set this to true / false so they do not depend on the org's setting value. */
    @TestVisible
    private static Boolean demoOtpForTest;

    /**
     * DEMO ONLY (A113, issue #120): BD360 Setting "Show Demo OTP". Gmail blocks this org's mail, so with the
     * switch on, the saved copy keeps the OTP code and the tester can read it in Salesforce. Off by default;
     * turn it off after the demo. The code is still never written to the Integration Log.
     */
    private static Boolean showDemoOtp() {
        if (demoOtpForTest != null) {
            return demoOtpForTest;
        }
        BD360_Setting__mdt setting = BD360_Setting__mdt.getInstance('Default');
        return setting != null && setting.Show_Demo_OTP__c == true;
    }

    /** The OTP code never stays in a saved copy (unless the demo switch above is on). */
    @TestVisible
    private static String maskCode(String body, String code) {
        if (body == null || String.isBlank(code)) {
            return body;
        }
        return body.replace(code, '••••••');
    }

    /** Address of the org-wide sender (or the running user's address when there is none). */
    private static String senderAddress() {
        List<OrgWideEmailAddress> addresses = [SELECT Address FROM OrgWideEmailAddress WHERE DisplayName = :senderName() LIMIT 1];
        return addresses.isEmpty() ? UserInfo.getUserEmail() : addresses[0].Address;
    }

    /**
     * Merges the Classic template once, then makes one email per user (free) and one for the addresses (counted).
     */
    private static List<Messaging.SingleEmailMessage> build(Mail mail, Id relatedId) {
        if (mail.subject != null) {
            return buildWithoutTemplate(mail);
        }
        List<EmailTemplate> templates = [SELECT Id FROM EmailTemplate WHERE DeveloperName = :mail.templateName LIMIT 1];
        if (templates.isEmpty()) {
            throw new MailException('Email template ' + mail.templateName + ' was not found.');
        }
        Messaging.SingleEmailMessage merged = Messaging.renderStoredEmailTemplate(templates[0].Id, mail.whoId, relatedId);
        String subject = fill(merged.getSubject(), mail.placeholders);
        String body = fill(merged.getHtmlBody(), mail.placeholders);

        List<Messaging.SingleEmailMessage> messages = new List<Messaging.SingleEmailMessage>();
        for (Id userId : mail.targetUserIds) {
            Messaging.SingleEmailMessage message = newMessage(subject, body);
            message.setTargetObjectId(userId);   // to a user: does not count against the daily limit
            messages.add(message);
        }
        if (!mail.toAddresses.isEmpty()) {
            Messaging.SingleEmailMessage message = newMessage(subject, body);
            message.setToAddresses(mail.toAddresses);
            messages.add(message);
        }
        return messages;
    }

    /** Long statement email (A107): our own subject and body, plus the PDF attachment. One email per recipient. */
    private static List<Messaging.SingleEmailMessage> buildWithoutTemplate(Mail mail) {
        List<Messaging.SingleEmailMessage> messages = new List<Messaging.SingleEmailMessage>();
        for (Id userId : mail.targetUserIds) {
            Messaging.SingleEmailMessage message = newMessage(mail.subject, mail.htmlBody);
            message.setTargetObjectId(userId);
            messages.add(message);
        }
        if (!mail.toAddresses.isEmpty()) {
            Messaging.SingleEmailMessage message = newMessage(mail.subject, mail.htmlBody);
            message.setToAddresses(mail.toAddresses);
            messages.add(message);
        }
        for (Messaging.SingleEmailMessage message : messages) {
            if (mail.attachment != null) {
                message.setFileAttachments(new List<Messaging.EmailFileAttachment>{ mail.attachment });
            }
        }
        return messages;
    }

    /** One email with our subject, body and sender (not saved as an activity: required for user targets). */
    private static Messaging.SingleEmailMessage newMessage(String subject, String body) {
        Messaging.SingleEmailMessage message = new Messaging.SingleEmailMessage();
        message.setSubject(subject);
        message.setHtmlBody(body);
        message.setSaveAsActivity(false);
        Id senderId = orgWideSenderId();
        if (senderId != null) {
            message.setOrgWideEmailAddressId(senderId);
        } else {
            message.setSenderDisplayName(senderName());
        }
        return message;
    }

    @TestVisible
    private static String fill(String text, Map<String, String> placeholders) {
        if (text == null) {
            return null;
        }
        for (String key : placeholders.keySet()) {
            // escapeHtml4: a name like "O'Brien & Co" stays safe inside the HTML
            text = text.replace(key, placeholders.get(key) == null ? '' : placeholders.get(key).escapeHtml4());
        }
        return text;
    }

    /** Display name of the sender from BD360 Setting (default "Nexora Bank"). */
    private static String senderName() {
        BD360_Setting__mdt setting = BD360_Setting__mdt.getInstance('Default');
        return (setting == null || String.isBlank(setting.Email_Sender_Name__c)) ? 'Nexora Bank' : setting.Email_Sender_Name__c;
    }

    /** The org-wide address whose display name matches the sender name, if the admin created one. */
    private static Id orgWideSenderId() {
        List<OrgWideEmailAddress> addresses = [SELECT Id FROM OrgWideEmailAddress WHERE DisplayName = :senderName() LIMIT 1];
        return addresses.isEmpty() ? null : addresses[0].Id;
    }

    public class MailException extends Exception {}
}
