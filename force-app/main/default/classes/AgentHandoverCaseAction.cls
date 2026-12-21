/**
 * AgentHandoverCaseAction
 * Plan story: CHAT (portal chat with the Nexora Bank Assistant), issues #51, #52
 *
 * Called by the Nexora Bank Assistant just BEFORE it hands a chat over to a person.
 * It opens one "Live chat hand-over" Case and links it to the chat (MessagingSession.CaseId),
 * so the team member who accepts the chat (e.g. Rahul) sees on the Messaging Session page:
 *   - who the customer is (verified portal customer, or the name/contact the visitor typed),
 *   - why they want a person, and
 *   - a short summary of the chat so far.
 *
 * Safety rules (explain in reviews):
 *   - A visitor's name / email / phone are UNVERIFIED. They are stored only in the Supplied* fields
 *     and clearly labelled; they are never used to look up or link a customer record.
 *   - Only the customer logged in to Nexora Net Banking (ChatIdentityService: the session's authenticated
 *     portal user, never typed text or a hand-linked contact) is linked as Case.ContactId / AccountId.
 *   - Long numbers (Aadhaar, card numbers) and PAN numbers in free text are masked before saving.
 *   - One case per chat: if the chat already has a case, that case is updated instead.
 *   - Record type BD360_Chat_Handover: EmailService sends no "request received" email for it.
 */
public without sharing class AgentHandoverCaseAction {

    // Queue that receives escalated chats; it also owns the hand-over cases.
    private static final String CHAT_QUEUE = 'BD360_Chat_Support';

    public class Request {
        @InvocableVariable(label='Messaging session Id' description='The chat (MessagingSession) Id from the conversation context.')
        public String sessionId;
        @InvocableVariable(label='Verified customer Id' description='Contact Id of the logged-in customer from the session context. Empty for visitors.')
        public String verifiedCustomerId;
        @InvocableVariable(label='Customer name' description='Name the customer gave in the chat (unverified).')
        public String customerName;
        @InvocableVariable(label='Email or mobile' description='Email address or mobile number the customer gave in the chat (unverified).')
        public String contactDetail;
        @InvocableVariable(label='Reason' description='One line: why the customer wants a person.' required=true)
        public String reason;
        @InvocableVariable(label='Conversation summary' description='2-3 sentences summarising the chat so far.')
        public String summary;
    }

    public class Result {
        @InvocableVariable(label='Success')
        public Boolean success;
        @InvocableVariable(label='Case number')
        public String caseNumber;
        @InvocableVariable(label='Message')
        public String message;
    }

    @InvocableMethod(label='BD360: Save Chat Hand-over Details' description='Opens (or updates) a Live chat hand-over case linked to this chat so the team member sees who the customer is and why they need help.')
    public static List<Result> saveHandover(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            results.add(saveOne(request));
        }
        return results;
    }

    private static Result saveOne(Request request) {
        Result result = new Result();
        result.success = false;
        try {
            MessagingSession session = findSession(request.sessionId);
            // Who is the customer? In a real chat ONLY the verified Net Banking login counts
            // (ChatIdentityService); any Id passed in is ignored. Without a chat (tests) the passed Id is used.
            Contact customer;
            if (session != null) {
                User loggedIn = ChatIdentityService.loggedInCustomer(session.Id);
                customer = loggedIn == null ? null : findCustomer(loggedIn.ContactId);
            } else {
                customer = findCustomer(request.verifiedCustomerId);
            }

            // Reuse the case already linked to this chat, otherwise start a new one.
            Case handover = new Case();
            if (session != null && session.CaseId != null) {
                handover.Id = session.CaseId;
            } else {
                handover.RecordTypeId = Schema.SObjectType.Case.getRecordTypeInfosByDeveloperName().get('BD360_Chat_Handover').getRecordTypeId();
                handover.Origin = 'Agentforce';
                handover.Status = 'New';
                handover.Priority = 'Medium';
                Id queueId = chatQueueId();
                if (queueId != null) {
                    handover.OwnerId = queueId;
                }
            }

            String reason = maskSensitive(request.reason);
            handover.Subject = ('Live chat hand-over: ' + (String.isBlank(reason) ? 'customer asked for a person' : reason)).left(255);
            handover.AI_Case_Summary__c = maskSensitive(request.summary);
            handover.Description = buildDescription(request, customer, reason);

            if (customer != null) {
                // Verified portal customer: link the real records.
                handover.ContactId = customer.Id;
                handover.AccountId = customer.AccountId;
            } else {
                // Visitor: keep what they typed, labelled as unverified (see Description).
                handover.SuppliedName = String.isBlank(request.customerName) ? null : request.customerName.trim().left(80);
                setSuppliedContact(handover, request.contactDetail);
            }
            upsert handover;

            // Link the case to the chat so it shows on the Messaging Session page.
            if (session != null && session.CaseId == null) {
                update new MessagingSession(Id = session.Id, CaseId = handover.Id);
            }

            result.success = true;
            result.caseNumber = [SELECT CaseNumber FROM Case WHERE Id = :handover.Id].CaseNumber;
            result.message = 'Saved as reference ' + result.caseNumber + '.';
        } catch (Exception error) {
            result.message = 'Could not save the hand-over details: ' + error.getMessage();
        }
        return result;
    }

    /** Returns the chat, or null when the Id is empty or not a MessagingSession Id. */
    private static MessagingSession findSession(String sessionId) {
        if (String.isBlank(sessionId) || !sessionId.startsWith('0Mw')) {
            return null;
        }
        List<MessagingSession> sessions = [SELECT Id, CaseId FROM MessagingSession WHERE Id = :sessionId LIMIT 1];
        return sessions.isEmpty() ? null : sessions[0];
    }

    /** Returns the verified customer's Contact, or null for visitors. Only accepts a Contact Id. */
    private static Contact findCustomer(String contactId) {
        if (String.isBlank(contactId) || !contactId.startsWith('003')) {
            return null;
        }
        List<Contact> contacts = [SELECT Id, Name, AccountId FROM Contact WHERE Id = :contactId LIMIT 1];
        return contacts.isEmpty() ? null : contacts[0];
    }

    /** Puts the typed contact detail into SuppliedEmail (if it looks like an email) or SuppliedPhone. */
    private static void setSuppliedContact(Case handover, String contactDetail) {
        if (String.isBlank(contactDetail)) {
            return;
        }
        String value = contactDetail.trim();
        if (Pattern.matches('[^@\\s]+@[^@\\s]+\\.[^@\\s]+', value)) {
            handover.SuppliedEmail = value.left(80);
        } else {
            handover.SuppliedPhone = value.replaceAll('[^0-9+]', '').left(40);
        }
    }

    /** Text the team member reads first: who, why, and whether the identity is verified. */
    private static String buildDescription(Request request, Contact customer, String reason) {
        String text = 'Hand-over from the Nexora Bank Assistant (portal chat).\n';
        if (customer != null) {
            text += 'Customer: ' + customer.Name + ' (VERIFIED portal login).\n';
        } else {
            text += 'Customer: ' + (String.isBlank(request.customerName) ? 'not given' : request.customerName.trim())
                + ' (UNVERIFIED visitor - confirm identity before discussing any account).\n';
            text += 'Email / mobile given: ' + (String.isBlank(request.contactDetail) ? 'not given' : request.contactDetail.trim()) + '\n';
        }
        text += 'Reason: ' + (String.isBlank(reason) ? 'not given' : reason) + '\n';
        if (String.isNotBlank(request.summary)) {
            text += 'Summary: ' + maskSensitive(request.summary);
        }
        return text.left(32000);
    }

    /** Masks Aadhaar / card numbers (12+ digits) and PAN numbers in free text. */
    @TestVisible
    private static String maskSensitive(String text) {
        if (String.isBlank(text)) {
            return text;
        }
        String masked = text.replaceAll('\\b\\d[\\d ]{10,}\\d\\b', '[number removed]');
        masked = masked.replaceAll('(?i)\\b[A-Z]{5}\\d{4}[A-Z]\\b', '[PAN removed]');
        return masked.trim();
    }

    private static Id chatQueueId() {
        List<Group> queues = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = :CHAT_QUEUE LIMIT 1];
        return queues.isEmpty() ? null : queues[0].Id;
    }
}