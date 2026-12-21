/**
 * EmailCopyController
 * Backs the LWC "nexoraEmailCopies" (issue #111, user decision 14 Dec 2026): lists the copies of the emails
 * Nexora Bank sent for a record (EmailService saves each one as an EmailMessage), so staff can see them inside
 * Salesforce. Needed because Gmail blocks this org's mail (no own domain / DKIM) and because ApplicationForm has no
 * standard "Emails" related list in this org.
 * "with sharing": a user only sees the copies of records they can open.
 */
public with sharing class EmailCopyController {

    /** One email copy as the panel shows it. */
    public class EmailCopy {
        @AuraEnabled public Id id;
        @AuraEnabled public String subject;
        @AuraEnabled public String toAddress;
        @AuraEnabled public Datetime sentOn;
        @AuraEnabled public Boolean sent;   // false = Salesforce could not send it (saved as Draft)
    }

    /** The newest 20 email copies of an application, case, card or customer (newest first). Read only. */
    @AuraEnabled(cacheable=true)
    public static List<EmailCopy> getEmails(Id recordId) {
        List<EmailCopy> result = new List<EmailCopy>();
        if (recordId == null) {
            return result;
        }
        for (EmailMessage message : [
            SELECT Id, Subject, ToAddress, MessageDate, Status
            FROM EmailMessage
            WHERE RelatedToId = :recordId OR ParentId = :recordId
            ORDER BY MessageDate DESC
            LIMIT 20
        ]) {
            EmailCopy copy = new EmailCopy();
            copy.id = message.Id;
            copy.subject = message.Subject;
            copy.toAddress = message.ToAddress;
            copy.sentOn = message.MessageDate;
            copy.sent = message.Status != '5';   // 5 = Draft
            result.add(copy);
        }
        return result;
    }
}
