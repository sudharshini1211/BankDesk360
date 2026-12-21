// BankDesk360 - demo data (synthetic only, @nexorabank.example emails, fake PAN numbers).
// Creates the three account-type products and two submitted applications.
// Submitting them starts the real chain: KYC (simulator) -> risk rating -> approval queue.
//   Priya Sharma  ABCPK1234A  salaried, small deposit      -> Match, 0 points  -> Priority -> Onboarding Officers
//   Arjun Mehta   ABCPA5678P  self-employed, big deposit   -> PEP,   4 points  -> Private  -> Compliance
Map<String, Product2> products = new Map<String, Product2>();
for (Product2 existing : [SELECT Id, Name FROM Product2 WHERE Name LIKE 'Nexora %']) {
    products.put(existing.Name, existing);
}
List<Product2> newProducts = new List<Product2>();
Map<String, Decimal> minimumBalance = new Map<String, Decimal>{ 'Savings' => 1000, 'Current' => 10000, 'Salary' => 0 };
for (String accountType : minimumBalance.keySet()) {
    String productName = 'Nexora ' + accountType + ' Account';
    if (!products.containsKey(productName)) {
        newProducts.add(new Product2(Name = productName, IsActive = true, Account_Type__c = accountType,
                                     Minimum_Balance__c = minimumBalance.get(accountType)));
    }
}
insert newProducts;
for (Product2 created : newProducts) {
    products.put(created.Name, created);
}

// --- applications (created as Draft with children first, then submitted)
List<ApplicationForm> applications = new List<ApplicationForm>{
    new ApplicationForm(UsageType = 'DepositOrigination', Status__c = 'Draft', Identity_Type__c = 'PAN', Identity_Number__c = 'ABCPK1234A',
        Employment_Type__c = 'Salaried', Expected_Monthly_Deposit__c = 25000, KYC_Consent_Given__c = true),
    new ApplicationForm(UsageType = 'DepositOrigination', Status__c = 'Draft', Identity_Type__c = 'PAN', Identity_Number__c = 'ABCPA5678P',
        Employment_Type__c = 'Self-Employed', Expected_Monthly_Deposit__c = 600000, KYC_Consent_Given__c = true)
};
insert applications;

insert new List<Applicant>{
    new Applicant(ApplicationFormId = applications[0].Id, FirstName = 'Priya', LastName = 'Sharma',
        Email = 'priya.customer@nexorabank.example', Phone = '9000000001', BirthDate = Date.newInstance(1996, 4, 12)),
    new Applicant(ApplicationFormId = applications[1].Id, FirstName = 'Arjun', LastName = 'Mehta',
        Email = 'arjun.customer@nexorabank.example', Phone = '9000000002', BirthDate = Date.newInstance(1984, 9, 3))
};
insert new List<ApplicationFormProduct>{
    new ApplicationFormProduct(ApplicationFormId = applications[0].Id, ProductId = products.get('Nexora Savings Account').Id, Opening_Deposit__c = 10000),
    new ApplicationFormProduct(ApplicationFormId = applications[1].Id, ProductId = products.get('Nexora Current Account').Id, Opening_Deposit__c = 250000)
};

for (ApplicationForm application : applications) {
    // Phase 5B: the customer accepts the current terms before submitting (validation rule)
    TermsService.recordAcceptance(application);
    application.Status__c = 'Submitted';
}
update applications;
System.debug('BD360 seed done. Wait ~30 seconds for the KYC async path, then query ApplicationForm.');
