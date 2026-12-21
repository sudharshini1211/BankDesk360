// Scenario load step 1 (user request, 14 Dec): make every customer a complete bank customer.
// Run bd360-scenario-0-pause.apex first, so no email / WhatsApp / Slack goes out.
//  a) The 3 Salesforce sample Person Accounts (John Smith, Nigel Adams, Rachel Adams) get synthetic details
//     (@nexorabank.example email, Indian address, phone, DOB) and one bank account each, like CustomerSetupService does.
//  b) Every bank account is backdated to 1 Dec 2024, so the next scripts can add 24 months of history
//     (long statements of more than 12 months then have real rows to show).
// Safe to run twice: it skips customers that already have a bank account.

Date opened = Date.newInstance(2024, 12, 1);
Datetime openedAt = Datetime.newInstance(2024, 12, 1, 10, 0, 0);

// ---- a) the 3 sample customers: synthetic details + product + opening deposit (sets balance and level)
Map<String, Map<String, Object>> details = new Map<String, Map<String, Object>>{
    'John Smith' => new Map<String, Object>{ 'email' => 'john.smith@nexorabank.example', 'phone' => '9000000101',
        'dob' => Date.newInstance(1982, 3, 14), 'street' => '14 Lake View Road, Indiranagar', 'city' => 'Bengaluru',
        'state' => 'Karnataka', 'pin' => '560038', 'product' => 'Nexora Savings Account', 'deposit' => 5200000 },
    'Nigel Adams' => new Map<String, Object>{ 'email' => 'nigel.adams@nexorabank.example', 'phone' => '9000000102',
        'dob' => Date.newInstance(1979, 11, 2), 'street' => '7 Harbour Lane, Fort', 'city' => 'Mumbai',
        'state' => 'Maharashtra', 'pin' => '400001', 'product' => 'Nexora Current Account', 'deposit' => 450000 },
    'Rachel Adams' => new Map<String, Object>{ 'email' => 'rachel.adams@nexorabank.example', 'phone' => '9000000103',
        'dob' => Date.newInstance(1993, 6, 25), 'street' => '22 Temple Street, Mylapore', 'city' => 'Chennai',
        'state' => 'Tamil Nadu', 'pin' => '600004', 'product' => 'Nexora Salary Account', 'deposit' => 240000 }
};
Map<String, Product2> productByName = new Map<String, Product2>();
for (Product2 p : [SELECT Id, Name, Account_Type__c FROM Product2 WHERE Name LIKE 'Nexora %' AND IsActive = true]) {
    productByName.put(p.Name, p);
}
BD360_Setting__mdt setting = BD360_Setting__mdt.getInstance('Default');
List<BranchUnit> branches = [SELECT Id FROM BranchUnit WHERE BranchCode = :setting.Main_Branch_Code__c LIMIT 1];
Id branchId = branches.isEmpty() ? null : branches[0].Id;

List<Account> samples = [SELECT Id, Name, LastName FROM Account WHERE IsPersonAccount = true AND Name IN :details.keySet()];
Set<Id> haveAccount = new Set<Id>();
for (FinancialAccountParty p : [SELECT AccountId FROM FinancialAccountParty WHERE AccountId IN :samples]) {
    haveAccount.add(p.AccountId);
}
Map<Id, FinancialAccount> newAccountByCustomer = new Map<Id, FinancialAccount>();
List<Account> changes = new List<Account>(); // fresh rows: a queried Person Account Name cannot be saved back
for (Account sample : samples) {
    Map<String, Object> d = details.get(sample.Name);
    Account customer = new Account(Id = sample.Id);
    changes.add(customer);
    customer.PersonEmail = (String) d.get('email');
    customer.Phone = (String) d.get('phone');
    customer.PersonMobilePhone = (String) d.get('phone');
    customer.PersonBirthdate = (Date) d.get('dob');
    customer.PersonMailingStreet = (String) d.get('street');
    customer.PersonMailingCity = (String) d.get('city');
    customer.PersonMailingState = (String) d.get('state');
    customer.PersonMailingPostalCode = (String) d.get('pin');
    customer.PersonMailingCountry = 'India';
    customer.BillingStreet = customer.PersonMailingStreet;
    customer.BillingCity = customer.PersonMailingCity;
    customer.BillingState = customer.PersonMailingState;
    customer.BillingPostalCode = customer.PersonMailingPostalCode;
    customer.BillingCountry = 'India';
    if (!haveAccount.contains(customer.Id)) {
        Product2 product = productByName.get((String) d.get('product'));
        String type = product.Account_Type__c == 'Current' ? 'Checking' : 'Savings'; // same mapping as CustomerSetupService
        newAccountByCustomer.put(customer.Id, new FinancialAccount(Name = product.Name + ' - ' + sample.LastName,
            FinancialAccountNumber = 'NXB-SC-' + ((String) d.get('phone')).right(3), ProductId = product.Id,
            Type = type, OpeningDate = opened, BranchUnitId = branchId));
    }
}
update changes;
insert newAccountByCustomer.values();

List<FinancialAccountParty> owners = new List<FinancialAccountParty>();
List<FinancialAccountTransaction> deposits = new List<FinancialAccountTransaction>();
for (Account customer : samples) {
    FinancialAccount bankAccount = newAccountByCustomer.get(customer.Id);
    if (bankAccount == null) {
        continue;
    }
    owners.add(new FinancialAccountParty(FinancialAccountId = bankAccount.Id, AccountId = customer.Id, Role = 'Owner'));
    deposits.add(new FinancialAccountTransaction(FinancialAccountId = bankAccount.Id,
        Amount = (Integer) details.get(customer.Name).get('deposit'), TransactionDate = openedAt,
        Description = 'Opening deposit', DebitCreditIndicator = 'Credit', Is_Fee__c = false));
}
insert owners;
insert deposits; // flow BD360_Transaction_Balance sets the balance and the customer level

// ---- b) backdate every bank account and its opening deposit to 1 Dec 2024
List<FinancialAccount> all = [SELECT Id, OpeningDate FROM FinancialAccount WHERE Id IN (SELECT FinancialAccountId FROM FinancialAccountParty WHERE Account.IsPersonAccount = true)];
for (FinancialAccount bankAccount : all) {
    bankAccount.OpeningDate = opened;
}
update all;
List<FinancialAccountTransaction> openings = [SELECT Id FROM FinancialAccountTransaction WHERE FinancialAccountId IN :all AND Description = 'Opening deposit'];
for (FinancialAccountTransaction row : openings) {
    row.TransactionDate = openedAt;
}
update openings;
System.debug('Sample customers completed: ' + samples.size() + ', new accounts: ' + newAccountByCustomer.size()
    + ', accounts backdated: ' + all.size() + ', opening deposits moved: ' + openings.size());
