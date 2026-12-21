/**
 * AddressChangeService
 * Jira: BBB-46 (on approval - by the agent queue, or the team lead for Enhanced checks - the address updates)
 *
 * Flow "BD360 Case After Approval" calls this when an Address Change case is approved.
 * It updates the customer's mailing address, adds a primary Contact Point Address and closes the case.
 * The state is copied too (issue #101, 11 Dec): this org has no State/Country picklists, so the state is plain text.
 */
public with sharing class AddressChangeService {

    public class Request {
        @InvocableVariable(label='Case Id' required=true)
        public Id caseId;
    }

    @InvocableMethod(label='BD360: Apply Address Change' description='Updates the customer address for approved Address Change cases.')
    public static void applyAddressChanges(List<Request> requests) {
        Set<Id> caseIds = new Set<Id>();
        for (Request request : requests) {
            caseIds.add(request.caseId);
        }

        List<Case> approved = [
            SELECT Id, AccountId, New_Street__c, New_City__c, New_State__c, New_Postal_Code__c
            FROM Case
            WHERE Id IN :caseIds AND RecordType.DeveloperName = 'BD360_Address_Change'
            AND Approval_Status__c = 'Approved' AND IsClosed = false
        ];

        List<Account> customers = new List<Account>();
        List<ContactPointAddress> addresses = new List<ContactPointAddress>();
        List<Case> toClose = new List<Case>();
        for (Case request : approved) {
            customers.add(new Account(
                Id = request.AccountId,
                PersonMailingStreet = request.New_Street__c,
                PersonMailingCity = request.New_City__c,
                PersonMailingState = request.New_State__c,
                PersonMailingPostalCode = request.New_Postal_Code__c
            ));
            addresses.add(new ContactPointAddress(
                ParentId = request.AccountId,
                Name = 'Mailing address',
                Street = request.New_Street__c,
                City = request.New_City__c,
                State = request.New_State__c,
                PostalCode = request.New_Postal_Code__c,
                IsPrimary = true
            ));
            toClose.add(new Case(Id = request.Id, Status = 'Closed'));
        }
        update customers;
        insert addresses;
        update toClose;
    }
}
