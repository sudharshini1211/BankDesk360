// Recreate Priya after the 10 Dec data wipe, step 1 of 3 (user decision, 10 Dec).
// Synthetic data only (same values as bd360-seed.apex). Goes through the normal process:
// Draft -> children -> terms accepted -> Submitted (flow runs KYC simulator, risk rating, approval routing).
// Then wait ~30 seconds and run bd360-priya-2-approve.apex.
Product2 savings = [SELECT Id FROM Product2 WHERE Name = 'Nexora Savings Account' AND IsActive = true LIMIT 1];

ApplicationForm application = new ApplicationForm(UsageType = 'DepositOrigination', Status__c = 'Draft',
    Identity_Type__c = 'PAN', Identity_Number__c = 'ABCPK1234A', Employment_Type__c = 'Salaried',
    Expected_Monthly_Deposit__c = 25000, KYC_Consent_Given__c = true);
insert application;

insert new Applicant(ApplicationFormId = application.Id, FirstName = 'Priya', LastName = 'Sharma',
    Email = 'priya.customer@nexorabank.example', Phone = '9000000001', BirthDate = Date.newInstance(1996, 4, 12));
insert new ApplicationFormProduct(ApplicationFormId = application.Id, ProductId = savings.Id, Opening_Deposit__c = 10000);

TermsService.recordAcceptance(application);   // Phase 5B: terms accepted before submit
application.Status__c = 'Submitted';
update application;
System.debug('BD360 Priya submitted: ' + [SELECT Name FROM ApplicationForm WHERE Id = :application.Id].Name);
