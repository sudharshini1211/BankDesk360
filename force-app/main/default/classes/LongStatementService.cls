/**
 * LongStatementService
 * Plan story (user decision 14 Dec, A107): a customer can ask for a statement longer than 12 months (up to 5 years).
 *
 *   Portal / agent  -> Statement Request case with Long Statement = true (ServiceRequestService)
 *   Approval        -> approval process BD360_Long_Statement, BD360 Account Services queue decides
 *   Approved        -> flow "BD360 Case After Approval" calls this class
 *   This class      -> background job: builds the statement for the exact period asked (StatementService),
 *                      turns it into a PDF on the server (Blob.toPdf), saves the PDF as a File on the case,
 *                      emails it to the customer (EmailService.sendStatement) and closes the case.
 *
 * If the email cannot be sent (notifications paused, daily email limit, no email address) the case stays open,
 * the PDF stays on the case and Resolution Notes say why, so the team can send it by hand.
 * The server-made PDF cannot be password-protected (Salesforce limitation, see A107); it only goes to the
 * customer's own registered email and shows masked numbers only.
 * "without sharing": runs in the background as the approver, who may not see the customer's accounts.
 */
public without sharing class LongStatementService {

    public class Request {
        @InvocableVariable(label='Case Id' required=true)
        public Id caseId;
    }

    /** Called by the flow when a long statement request is approved: queues the background job. */
    @InvocableMethod(label='BD360: Send Approved Long Statement' description='Builds the PDF statement for the approved period, saves it on the case, emails it to the customer and closes the case.')
    public static void sendApprovedStatements(List<Request> requests) {
        List<Id> caseIds = new List<Id>();
        for (Request request : requests) {
            if (request.caseId != null) {
                caseIds.add(request.caseId);
            }
        }
        if (!caseIds.isEmpty()) {
            System.enqueueJob(new SendJob(caseIds)); // PDF + email in the background, after the approval is saved
        }
    }

    /** The background job: one statement per case. */
    public class SendJob implements Queueable {
        private List<Id> caseIds;
        public SendJob(List<Id> caseIds) {
            this.caseIds = caseIds;
        }
        public void execute(QueueableContext context) {
            for (Id caseId : caseIds) {
                sendOne(caseId);
            }
        }
    }

    /** Builds, saves and emails one approved long statement. Returns the text written to Resolution Notes. */
    public static String sendOne(Id caseId) {
        List<Case> cases = [
            SELECT Id, CaseNumber, AccountId, Financial_Account__c, Statement_From__c, Statement_To__c
            FROM Case
            WHERE Id = :caseId AND Long_Statement__c = true AND Approval_Status__c = 'Approved' AND IsClosed = false
        ];
        if (cases.isEmpty()) {
            return 'Not an open, approved long statement request.';
        }
        Case request = cases[0];
        Case changes = new Case(Id = request.Id);
        try {
            // 1. The statement for exactly the period the customer asked for
            StatementService.Statement statement = StatementService.buildStatement(request.AccountId,
                request.Financial_Account__c, request.Statement_From__c, request.Statement_To__c, StatementService.MAX_LONG_ROWS);

            // 2. PDF on the server, kept on the case (Files) so staff can see or resend it
            Blob pdf = Blob.toPdf(renderHtml(statement));
            insert new ContentVersion(Title = statement.fileName.removeEndIgnoreCase('.pdf'), PathOnClient = statement.fileName,
                VersionData = pdf, FirstPublishLocationId = request.Id);

            // 3. Email to the customer; close the case only when it was sent
            EmailService.Result sent = EmailService.sendStatement(request.Id, pdf, statement.fileName,
                request.Statement_From__c, request.Statement_To__c);
            if (sent.success) {
                changes.Status = 'Closed';
                changes.Resolution_Notes__c = 'Approved statement (' + statement.lines.size() + ' transactions'
                    + (statement.isTruncated ? ', first ' + StatementService.MAX_LONG_ROWS + ' only' : '')
                    + ') emailed to the customer as PDF. A copy is in Files.';
            } else {
                changes.Resolution_Notes__c = 'PDF ready in Files, but the email was not sent: ' + sent.message
                    + ' Please send it by hand, then close the case.';
            }
        } catch (Exception error) {
            changes.Resolution_Notes__c = 'Statement could not be made: ' + error.getMessage();
        }
        changes.Resolution_Notes__c = changes.Resolution_Notes__c.left(1000);
        update changes;
        return changes.Resolution_Notes__c;
    }

    // ---------------------------------------------------------------- the PDF page

    /** Simple HTML for Blob.toPdf (inline styles only; amounts in INR because the PDF font has no rupee sign). */
    @TestVisible
    private static String renderHtml(StatementService.Statement statement) {
        String html = '<html><body style="font-family: Arial, Helvetica, sans-serif; font-size: 10px; color: #1F2937;">'
            + '<div style="background-color: #0A2540; color: #FFFFFF; padding: 10px;">'
            + '<span style="font-size: 18px; font-weight: bold;">Nexora Bank</span><br/>Account statement</div>'
            + '<table style="width: 100%; margin-top: 10px;"><tr><td>'
            + '<b>' + esc(statement.customerName) + '</b><br/>' + esc(statement.address) + '<br/>Mobile: ' + esc(statement.maskedMobile)
            + '</td><td style="text-align: right;">'
            + esc(statement.accountName) + ' (' + esc(statement.accountType) + ')<br/>Account: ' + esc(statement.maskedAccountNumber)
            + '<br/>' + esc(statement.branch)
            + '<br/>Period: ' + statement.fromDate.format() + ' to ' + statement.toDate.format()
            + '</td></tr></table>'
            + '<p>Opening balance: INR ' + amount(statement.openingBalance)
            + ' &nbsp;|&nbsp; Credits: INR ' + amount(statement.totalCredits)
            + ' &nbsp;|&nbsp; Debits: INR ' + amount(statement.totalDebits)
            + ' &nbsp;|&nbsp; Closing balance: INR ' + amount(statement.closingBalance) + '</p>'
            + '<table style="width: 100%; border-collapse: collapse;">'
            + '<tr style="background-color: #F4F6F9;"><th style="text-align: left;">Date</th><th style="text-align: left;">Description</th>'
            + '<th style="text-align: left;">Reference</th><th style="text-align: right;">Debit</th>'
            + '<th style="text-align: right;">Credit</th><th style="text-align: right;">Balance</th></tr>';
        for (StatementService.Line line : statement.lines) {
            html += '<tr style="border-bottom: 1px solid #E5E7EB;"><td>' + (line.valueDate == null ? '' : line.valueDate.format()) + '</td>'
                + '<td>' + esc(line.description) + '</td><td>' + esc(line.reference) + '</td>'
                + '<td style="text-align: right;">' + (line.debit == null ? '' : amount(line.debit)) + '</td>'
                + '<td style="text-align: right;">' + (line.credit == null ? '' : amount(line.credit)) + '</td>'
                + '<td style="text-align: right;">' + amount(line.balance) + '</td></tr>';
        }
        if (statement.lines.isEmpty()) {
            html += '<tr><td colspan="6">No transactions in this period.</td></tr>';
        }
        html += '</table>';
        if (statement.isTruncated) {
            html += '<p>Only the first ' + StatementService.MAX_LONG_ROWS + ' transactions are shown. Please contact us for the rest.</p>';
        }
        html += '<p style="color: #6B7280;">' + esc(statement.bankName) + ' - helpline ' + statement.helpline + ' - ' + statement.supportEmail
            + '<br/>Nexora Bank is a fictional bank. This is a demo with synthetic data, not a real statement.</p>'
            + '</body></html>';
        return html;
    }

    /** Indian digit grouping with 2 decimals, e.g. 125000 -> 1,25,000.00 (Miller's law, Nexora design rules). */
    @TestVisible
    private static String amount(Decimal value) {
        Decimal rounded = (value == null ? 0 : value).setScale(2);
        String sign = rounded < 0 ? '-' : '';
        String text = String.valueOf(rounded.abs());
        String whole = text.substringBefore('.');
        String paise = text.substringAfter('.');
        String grouped = whole.right(3);
        whole = whole.length() > 3 ? whole.left(whole.length() - 3) : '';
        while (whole.length() > 0) {
            grouped = whole.right(2) + ',' + grouped;
            whole = whole.length() > 2 ? whole.left(whole.length() - 2) : '';
        }
        return sign + grouped + '.' + paise;
    }

    private static String esc(String value) {
        return value == null ? '' : value.escapeHtml4();
    }
}
