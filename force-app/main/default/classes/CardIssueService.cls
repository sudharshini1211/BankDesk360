/**
 * CardIssueService
 * Jira: BBB-36 (debit card created only when the request is approved), BBB-44 (replacement card)
 *
 * Flow "BD360 Case After Approval" calls this when an agent sets Approval Status = Approved on a
 * Debit Card Request. It creates the IssuedCard (status Issued, masked number only, 5-year expiry),
 * marks a blocked card it replaces as Replaced, links the new card to the case and closes the case.
 *
 * 10 Dec: a request from a customer with an active account and no active card is approved automatically
 * (ServiceRequestService), so this now also runs while the PORTAL CUSTOMER is the running user. A portal user
 * cannot see the queue-owned case or create cards, so the class runs "without sharing". It is safe because it
 * only touches the cases passed in, and only when they are approved Debit Card Requests.
 */
public without sharing class CardIssueService {

    public class Request {
        @InvocableVariable(label='Case Id' required=true)
        public Id caseId;
    }

    @InvocableMethod(label='BD360: Issue Debit Card' description='Creates the card for approved Debit Card Requests.')
    public static void issueCards(List<Request> requests) {
        Set<Id> caseIds = new Set<Id>();
        for (Request request : requests) {
            caseIds.add(request.caseId);
        }

        List<Case> approved = [
            SELECT Id, AccountId, Account.Name, Financial_Account__c, Issued_Card__c, Issued_Card__r.Card_Status__c
            FROM Case
            WHERE Id IN :caseIds AND RecordType.DeveloperName = 'BD360_Debit_Card_Request'
            AND Approval_Status__c = 'Approved' AND IsClosed = false
        ];

        Map<Id, IssuedCard> newCardByCase = new Map<Id, IssuedCard>();
        List<IssuedCard> replacedCards = new List<IssuedCard>();
        for (Case request : approved) {
            IssuedCard card = new IssuedCard();
            card.AccountId = request.AccountId;
            card.FinancialAccountId = request.Financial_Account__c;
            card.Card_Status__c = 'Issued';
            card.Masked_Card_Number__c = 'XXXX XXXX XXXX ' + randomFourDigits();
            card.NameOnCard = request.Account.Name == null ? null : request.Account.Name.left(80);
            card.IssueDate = Date.today();
            card.ExpiryDate = Date.today().addYears(5);
            // A request that points at a blocked card is a replacement (BBB-44)
            if (request.Issued_Card__c != null && request.Issued_Card__r.Card_Status__c == 'Blocked') {
                card.Replacement_Of__c = request.Issued_Card__c;
                replacedCards.add(new IssuedCard(Id = request.Issued_Card__c, Card_Status__c = 'Replaced'));
            }
            newCardByCase.put(request.Id, card);
        }
        insert newCardByCase.values();
        update replacedCards;

        List<Case> toClose = new List<Case>();
        for (Id caseId : newCardByCase.keySet()) {
            toClose.add(new Case(Id = caseId, Issued_Card__c = newCardByCase.get(caseId).Id, Status = 'Closed'));
        }
        update toClose;
    }

    private static String randomFourDigits() {
        return String.valueOf(Math.mod(Math.abs(Crypto.getRandomInteger()), 10000)).leftPad(4, '0');
    }
}
