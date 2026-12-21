// Scenario load step 4a (user request, 14 Dec): new account applications for every KYC / approval path.
// Synthetic people only (@nexorabank.example, fake PAN numbers). The LAST letter of the PAN drives the KYC simulator:
//   X = No Match, M = Manual Review, P = PEP, F = service outage (retry), anything else = Match.
// Submitting runs the real chain: KYC (async) -> risk rating -> approval queue (+ Slack alert, paused now).
// Wait ~1 minute, then run bd360-scenario-4b-decisions.apex (approve / reject / request documents).
// Safe to run twice: applicants whose PAN already exists are skipped.
Map<String, Product2> productByType = new Map<String, Product2>();
for (Product2 p : [SELECT Id, Account_Type__c FROM Product2 WHERE Name LIKE 'Nexora %' AND IsActive = true]) {
    productByType.put(p.Account_Type__c, p);
}

// first, last, PAN, product, deposit, monthly, employment, occupation, gender, DOB, city, state, pin, phone, channel, plan
List<List<Object>> people = new List<List<Object>>{
    new List<Object>{ 'Arnav', 'Kulkarni', 'ARKPK4821A', 'Savings', 25000, 40000, 'Salaried', 'Private Sector Employee', 'Male', Date.newInstance(1995, 2, 17), 'Pune', 'Maharashtra', '411001', '9000000201', 'Portal', 'stays in Onboarding queue' },
    new List<Object>{ 'Divya', 'Rao', 'DVRPR5532B', 'Salary', 15000, 85000, 'Salaried', 'Professional', 'Female', Date.newInstance(1992, 8, 4), 'Mysuru', 'Karnataka', '570001', '9000000202', 'Officer', 'approve -> new customer' },
    new List<Object>{ 'Farhan', 'Qureshi', 'FQHPQ6643M', 'Savings', 60000, 70000, 'Self-Employed', 'Business Owner', 'Male', Date.newInstance(1987, 12, 9), 'Hyderabad', 'Telangana', '500001', '9000000203', 'Portal', 'manual review' },
    new List<Object>{ 'Gauri', 'Deshpande', 'GDSPD7754X', 'Savings', 10000, 30000, 'Salaried', 'Government Employee', 'Female', Date.newInstance(1998, 5, 21), 'Nagpur', 'Maharashtra', '440001', '9000000204', 'Portal', 'KYC no match -> reject' },
    new List<Object>{ 'Harish', 'Iyer', 'HIYPI8865P', 'Current', 900000, 600000, 'Self-Employed', 'Politician', 'Male', Date.newInstance(1971, 10, 30), 'Coimbatore', 'Tamil Nadu', '641001', '9000000205', 'Officer', 'PEP -> Compliance' },
    new List<Object>{ 'Ishita', 'Bose', 'ISBPB9976F', 'Savings', 20000, 45000, 'Salaried', 'Private Sector Employee', 'Female', Date.newInstance(1999, 1, 12), 'Kolkata', 'West Bengal', '700001', '9000000206', 'Portal', 'KYC outage -> retry' },
    new List<Object>{ 'Jayant', 'Pillai', 'JPLPP1087K', 'Savings', 15000000, 900000, 'Self-Employed', 'Business Owner', 'Male', Date.newInstance(1976, 7, 3), 'Kochi', 'Kerala', '682001', '9000000207', 'Officer', 'Premium -> Team Lead pending' },
    new List<Object>{ 'Lakshmi', 'Narayanan', 'LNRPN2198D', 'Savings', 50000, 55000, 'Salaried', 'Private Sector Employee', 'Female', Date.newInstance(1990, 3, 28), 'Madurai', 'Tamil Nadu', '625001', '9000000208', 'Portal', 'documents requested' },
    new List<Object>{ 'Mohan', 'Reddy', 'MRDPR3209E', 'Current', 300000, 250000, 'Self-Employed', 'Business Owner', 'Male', Date.newInstance(1983, 11, 15), 'Visakhapatnam', 'Andhra Pradesh', '530001', '9000000209', 'Officer', 'rejected' },
    new List<Object>{ 'Nandini', 'Joshi', 'NJSPJ4310G', 'Current', 700000, 350000, 'Self-Employed', 'Professional', 'Female', Date.newInstance(1985, 4, 6), 'Jaipur', 'Rajasthan', '302001', '9000000210', 'Officer', 'approve -> new Priority customer' },
    new List<Object>{ 'Pooja', 'Verma', 'PVRPV5421H', 'Savings', 5000, 20000, 'Salaried', 'Student', 'Female', Date.newInstance(2003, 9, 19), 'Lucknow', 'Uttar Pradesh', '226001', '9000000211', 'Portal', 'left as Draft (not submitted)' }
};

Set<String> pans = new Set<String>();
for (List<Object> p : people) {
    pans.add((String) p[2]);
}
Set<String> existing = new Set<String>();
for (ApplicationForm f : [SELECT Identity_Number__c FROM ApplicationForm WHERE Identity_Number__c IN :pans]) {
    existing.add(f.Identity_Number__c);
}

List<ApplicationForm> apps = new List<ApplicationForm>();
List<List<Object>> created = new List<List<Object>>();
for (List<Object> p : people) {
    if (existing.contains((String) p[2])) {
        continue;
    }
    apps.add(new ApplicationForm(UsageType = 'DepositOrigination', Status__c = 'Draft', Identity_Type__c = 'PAN',
        Identity_Number__c = (String) p[2], Employment_Type__c = (String) p[6], Occupation__c = (String) p[7],
        Gender__c = (String) p[8], Expected_Monthly_Deposit__c = (Integer) p[5], KYC_Consent_Given__c = true,
        Address_Street__c = (10 + created.size()) + ' Main Road', Address_City__c = (String) p[10],
        Address_State__c = (String) p[11], Address_Postal_Code__c = (String) p[12], Channel__c = (String) p[14]));
    created.add(p);
}
insert apps;

List<Applicant> applicants = new List<Applicant>();
List<ApplicationFormProduct> products = new List<ApplicationFormProduct>();
for (Integer i = 0; i < apps.size(); i++) {
    List<Object> p = created[i];
    String first = (String) p[0];
    String last = (String) p[1];
    applicants.add(new Applicant(ApplicationFormId = apps[i].Id, FirstName = first, LastName = last,
        Email = first.toLowerCase() + '.' + last.toLowerCase() + '@nexorabank.example', Phone = (String) p[13], BirthDate = (Date) p[9]));
    products.add(new ApplicationFormProduct(ApplicationFormId = apps[i].Id, ProductId = productByType.get((String) p[3]).Id,
        Opening_Deposit__c = (Integer) p[4]));
}
insert applicants;
insert products;

List<ApplicationForm> toSubmit = new List<ApplicationForm>();
for (Integer i = 0; i < apps.size(); i++) {
    if (((String) created[i][15]).startsWith('left as Draft')) {
        continue; // Pooja: saved but not submitted yet
    }
    TermsService.recordAcceptance(apps[i]); // Phase 5B: terms accepted before submit
    apps[i].Status__c = 'Submitted';
    toSubmit.add(apps[i]);
}
update toSubmit;
for (ApplicationForm f : [SELECT Name, Identity_Number__c, Status__c FROM ApplicationForm WHERE Id IN :apps ORDER BY Name]) {
    System.debug('APP ' + f.Name + ' ' + f.Identity_Number__c + ' ' + f.Status__c);
}
