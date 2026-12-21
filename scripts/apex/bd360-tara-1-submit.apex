// Tara (Team Lead) approval test, step 1 of 3 (user request, 11 Dec). Synthetic data only.
// A Premium customer (opening deposit Rs 1.5 crore, KYC Match) through the normal process:
// Draft -> children -> terms accepted -> Submitted (KYC simulator, risk rating, approval routing).
// Wait ~30 seconds, then run bd360-tara-2-approve.apex.
Product2 savings = [SELECT Id FROM Product2 WHERE Name = 'Nexora Savings Account' AND IsActive = true LIMIT 1];

ApplicationForm application = new ApplicationForm(UsageType = 'DepositOrigination', Status__c = 'Draft',
    Identity_Type__c = 'PAN', Identity_Number__c = 'AKVPM4321K', Employment_Type__c = 'Salaried',
    Expected_Monthly_Deposit__c = 200000, KYC_Consent_Given__c = true);
insert application;

insert new Applicant(ApplicationFormId = application.Id, FirstName = 'Kavya', LastName = 'Menon',
    Email = 'kavya.premium@nexorabank.example', Phone = '9000000077', BirthDate = Date.newInstance(1988, 9, 21));
insert new ApplicationFormProduct(ApplicationFormId = application.Id, ProductId = savings.Id, Opening_Deposit__c = 15000000);

TermsService.recordAcceptance(application);
application.Status__c = 'Submitted';
update application;
System.debug('BD360 Kavya submitted: ' + [SELECT Name FROM ApplicationForm WHERE Id = :application.Id].Name);
