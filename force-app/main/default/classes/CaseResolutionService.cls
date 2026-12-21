/**
 * CaseResolutionService
 * User request (10 Dec): "for each request, how to solve the issue needs clarity".
 * Backs the LWC nexoraCaseResolution on the Case record page (staff only):
 *   1. getGuide(caseId)  - the numbered steps for this request type (Request_Type_Config__mdt.Resolution_Steps__c)
 *                          and the one final action the agent can press, or why it is not available yet.
 *   2. resolve(caseId, notes) - does that final action:
 *        Fee Dispute         : credits the Reversal Amount back to the account (a "Fee reversal" transaction) and
 *                              closes the case. Above the agent limit only after the manager approved it.
 *                              No reversal amount = the fee was correct: closes with the agent's explanation.
 *   3. requestReversal(caseId, amount, notes) - (16 Dec, user report "case 00001100, disputed Rs 3,500, no reverse
 *        button for Tara or Meena") a fee dispute with no Reversal Amount yet offers "Reverse Rs X" next to
 *        "Close - the fee was correct", pre-filled with the Disputed Amount. Within the agent limit it reverses and
 *        closes at once; above the limit it saves the amount, and flow BD360 Fee Reversal Check sends it to the
 *        Service Managers for approval (BBB-49). After approval the guide shows "Reverse the fee and close".
 *        Debit Card Request  : approves it - flow "BD360 Case After Approval" issues the card and closes the case.
 *        Address Change      : cannot be skipped - it is approved through its approval process (BBB-46).
 *        Card Block / Statement Request / Chat Hand-over : closes the case with the agent's notes.
 * "with sharing": staff only work on cases they can see.
 */
public with sharing class CaseResolutionService {

    @TestVisible static final String FEE_DISPUTE = 'BD360_Fee_Dispute';
    @TestVisible static final String DEBIT_CARD = 'BD360_Debit_Card_Request';
    @TestVisible static final String ADDRESS_CHANGE = 'BD360_Address_Change';
    @TestVisible static final String CARD_BLOCK = 'BD360_Card_Block';

    /** Steps for request types that are not in Request_Type_Config__mdt (chat hand-over, anything else). */
    @TestVisible
    static final String DEFAULT_STEPS = 'Read the description and the chat or email history.\n'
        + 'Check who the customer is: the case must be linked to a verified customer before you share account details.\n'
        + 'Do what was asked, or open the right request type (card block, fee dispute, address change, debit card).\n'
        + 'Write what you did in the resolution notes.\n'
        + 'Close the case.';

    public class Guide {
        @AuraEnabled public String requestType;      // label, e.g. "Fee Dispute"
        @AuraEnabled public List<String> steps = new List<String>();
        @AuraEnabled public String actionLabel;      // text of the final button
        @AuraEnabled public Boolean canResolve = false;
        @AuraEnabled public String waitingFor;       // why the button is not available yet
        @AuraEnabled public Boolean notesRequired = true;
        @AuraEnabled public Boolean isClosed = false;
        // fee dispute with no reversal amount yet: the agent may also reverse the fee (requestReversal)
        @AuraEnabled public Boolean canReverse = false;
        @AuraEnabled public Decimal suggestedAmount;  // the Disputed Amount the customer asked for
        @AuraEnabled public Decimal agentLimit;       // above this a Service Manager must approve
    }

    /** The guide for one case: steps + the final action (or why it is not possible yet). */
    @AuraEnabled(cacheable=true)
    public static Guide getGuide(Id caseId) {
        Case request = loadCase(caseId);
        Guide guide = new Guide();
        guide.requestType = request.RecordType.Name;
        guide.isClosed = request.IsClosed;
        String steps = DEFAULT_STEPS;
        // SOQL, not getAll(): getAll() cuts long text fields to 255 characters
        for (Request_Type_Config__mdt config : [SELECT Resolution_Steps__c FROM Request_Type_Config__mdt
                                                WHERE Record_Type__c = :request.RecordType.DeveloperName]) {
            if (String.isNotBlank(config.Resolution_Steps__c)) {
                steps = config.Resolution_Steps__c;
            }
        }
        for (String line : steps.split('\n')) {
            if (String.isNotBlank(line)) {
                guide.steps.add(line.trim());
            }
        }

        String type = request.RecordType.DeveloperName;
        if (request.IsClosed) {
            guide.waitingFor = 'This case is closed.';
        } else if (type == ADDRESS_CHANGE) {
            guide.actionLabel = 'Approve the address change';
            guide.waitingFor = 'The address changes only through its approval (Approval History on this page). Once it is approved the address is updated and the case closes by itself.';
        } else if (type == DEBIT_CARD) {
            guide.actionLabel = 'Approve and issue the card';
            guide.notesRequired = false;
            guide.canResolve = request.Approval_Status__c != 'Approved';
        } else if (type == FEE_DISPUTE) {
            Boolean hasAmount = request.Reversal_Amount__c != null && request.Reversal_Amount__c > 0;
            guide.actionLabel = hasAmount ? 'Reverse the fee and close' : 'Close - the fee was correct';
            if (hasAmount && request.Above_Agent_Limit__c == true && request.Approval_Status__c != 'Approved') {
                guide.waitingFor = 'The reversal amount is above your limit. A Service Manager must approve it first.';
            } else {
                guide.canResolve = true;
                guide.notesRequired = !hasAmount;
            }
            if (!hasAmount) {
                // nothing decided yet: offer the reversal as well as "the fee was correct"
                guide.canReverse = true;
                guide.suggestedAmount = request.Disputed_Amount__c > 0 ? request.Disputed_Amount__c : null;
                guide.agentLimit = agentLimit();
            }
        } else {
            guide.actionLabel = type == CARD_BLOCK ? 'Close - card blocked' : 'Close the case';
            guide.canResolve = true;
        }
        return guide;
    }

    /** Does the final action for this case. Returns a short message for the toast. */
    @AuraEnabled
    public static String resolve(Id caseId, String notes) {
        try {
            Case request = loadCase(caseId);
            Guide guide = getGuide(caseId);
            if (!guide.canResolve) {
                throw new ResolutionException(guide.waitingFor == null ? 'This case cannot be resolved here.' : guide.waitingFor);
            }
            if (guide.notesRequired && String.isBlank(notes)) {
                throw new ResolutionException('Please write what you did in the notes.');
            }
            String type = request.RecordType.DeveloperName;
            String cleanNotes = String.isBlank(notes) ? null : notes.trim().left(32000);

            if (type == DEBIT_CARD) {
                // the flow issues the card and closes the case
                update new Case(Id = request.Id, Approval_Status__c = 'Approved',
                    Resolution_Notes__c = cleanNotes == null ? 'Approved by ' + UserInfo.getName() + '.' : cleanNotes);
                return 'Approved. The card is issued and the customer gets an email with the last 4 digits.';
            }
            String message = 'Case closed.';
            if (type == FEE_DISPUTE && request.Reversal_Amount__c != null && request.Reversal_Amount__c > 0) {
                reverseFee(request);
                message = 'Rs ' + request.Reversal_Amount__c.format() + ' credited back and the case is closed.';
                if (cleanNotes == null) {
                    cleanNotes = 'Fee of Rs ' + request.Reversal_Amount__c.format() + ' reversed.';
                }
            }
            update new Case(Id = request.Id, Status = 'Closed', Resolution_Notes__c = cleanNotes);
            return message;
        } catch (Exception error) {
            AuraHandledException friendly = new AuraHandledException(error.getMessage());
            friendly.setMessage(error.getMessage());
            throw friendly;
        }
    }

    /**
     * Fee dispute only: saves the amount to give back. Within the agent limit the fee is reversed and the case
     * closed straight away; above it the flow BD360 Fee Reversal Check sends it to a Service Manager for approval.
     * Returns a short message for the toast.
     */
    @AuraEnabled
    public static String requestReversal(Id caseId, Decimal amount, String notes) {
        try {
            Case request = loadCase(caseId);
            if (request.RecordType.DeveloperName != FEE_DISPUTE) {
                throw new ResolutionException('Only a fee dispute can reverse a fee.');
            }
            if (request.IsClosed) {
                throw new ResolutionException('This case is closed.');
            }
            if (request.Reversal_Amount__c != null && request.Reversal_Amount__c > 0) {
                throw new ResolutionException('A reversal amount is already on this case.');
            }
            if (amount == null || amount <= 0) {
                throw new ResolutionException('Enter the amount to give back (more than Rs 0).');
            }
            // Disputed Amount is a formula (amount of the disputed transaction, 0 when there is none)
            if (request.Disputed_Amount__c > 0 && amount > request.Disputed_Amount__c) {
                throw new ResolutionException('The amount cannot be more than the disputed amount (Rs '
                    + request.Disputed_Amount__c.format() + ').');
            }
            if (request.Financial_Account__c == null) {
                throw new ResolutionException('This dispute has no account. Add the Financial Account first.');
            }
            amount = amount.setScale(2);
            // the save starts flow BD360 Fee Reversal Check (approval when above the agent limit)
            update new Case(Id = request.Id, Reversal_Amount__c = amount);
            if (amount > agentLimit()) {
                return 'Rs ' + amount.format() + ' is above the agent limit of Rs ' + agentLimit().format()
                    + '. Sent to a Service Manager for approval.';
            }
            return resolve(caseId, notes);
        } catch (AuraHandledException error) {
            throw error;
        } catch (Exception error) {
            AuraHandledException friendly = new AuraHandledException(error.getMessage());
            friendly.setMessage(error.getMessage());
            throw friendly;
        }
    }

    /** The agent limit for fee reversals (Fee_Reversal_Limit__mdt Default, same value the Above Agent Limit formula uses). */
    private static Decimal agentLimit() {
        Fee_Reversal_Limit__mdt setting = Fee_Reversal_Limit__mdt.getInstance('Default');
        return setting == null || setting.Agent_Limit__c == null ? 0 : setting.Agent_Limit__c;
    }

    /** Credits the reversal amount to the account of the disputed fee (flow BD360 Transaction Balance updates the balance). */
    private static void reverseFee(Case request) {
        if (request.Financial_Account__c == null) {
            throw new ResolutionException('This dispute has no account. Add the Financial Account first.');
        }
        insert new FinancialAccountTransaction(
            FinancialAccountId = request.Financial_Account__c,
            Amount = request.Reversal_Amount__c,
            DebitCreditIndicator = 'Credit',
            TransactionDate = System.now(),
            Is_Fee__c = false,
            Description = 'Fee reversal - case ' + request.CaseNumber
        );
    }

    private static Case loadCase(Id caseId) {
        List<Case> cases = [
            SELECT Id, CaseNumber, IsClosed, RecordType.Name, RecordType.DeveloperName, Approval_Status__c,
                Reversal_Amount__c, Above_Agent_Limit__c, Financial_Account__c, Disputed_Amount__c
            FROM Case WHERE Id = :caseId
        ];
        if (cases.isEmpty()) {
            throw new ResolutionException('Case not found.');
        }
        return cases[0];
    }

    public class ResolutionException extends Exception {}
}
