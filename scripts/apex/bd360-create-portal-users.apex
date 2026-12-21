// BankDesk360 - create portal logins for customers that do not have one yet (BBB-37).
// Run this after the Experience Cloud site and the "BD360 Customer Portal User" profile exist
// (runbook R4). New customers get their login automatically when they are approved.
List<Id> customersWithoutLogin = new List<Id>();
Set<Id> contactsWithUser = new Set<Id>();
for (User existing : [SELECT ContactId FROM User WHERE ContactId != null]) {
    contactsWithUser.add(existing.ContactId);
}
for (Account customer : [SELECT Id, PersonContactId FROM Account WHERE Source_Application__c != null AND IsPersonAccount = true]) {
    if (!contactsWithUser.contains(customer.PersonContactId)) {
        customersWithoutLogin.add(customer.Id);
    }
}
if (!customersWithoutLogin.isEmpty()) {
    System.enqueueJob(new PortalUserSetupJob(customersWithoutLogin));
}
System.debug('BD360: portal login job started for ' + customersWithoutLogin.size() + ' customer(s). Check Integration Logs for any error.');
