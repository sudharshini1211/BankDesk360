// BankDesk360 - re-submit applications that were submitted before the flows existed
// (Status = Submitted but KYC never ran). Moving them back to Draft and then to Submitted
// makes the "BD360 Application Submitted" flow fire again, so KYC -> rating -> approval runs.
// Phase 5B: an application without accepted terms (Terms_Accepted__c) cannot become Submitted again.
List<ApplicationForm> stuck = [SELECT Id FROM ApplicationForm WHERE Status__c = 'Submitted' AND KYC_Status__c = null];
for (ApplicationForm application : stuck) {
    application.Status__c = 'Draft';
}
update stuck;
for (ApplicationForm application : stuck) {
    application.Status__c = 'Submitted';
}
update stuck;
System.debug('BD360 re-submitted ' + stuck.size() + ' application(s). Wait ~30 seconds, then query ApplicationForm.');
