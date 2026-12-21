// Scenario load step 5 (user request, 14 Dec): service requests of every type, created the real way
// (ServiceRequestService.createRequest = same code as the portal / flow BD360_Create_Service_Case), so queues,
// entitlements (SLA in hours), approvals, card blocks and auto-issued cards all run as in production.
// Step 6 (bd360-scenario-6-states.apex) then moves them to their scenario state (Working, Escalated, approved ...).
// Notifications are paused (step 0), so no customer email, WhatsApp or Slack goes out.
// OTP: card block and address change need a verified code. A script cannot receive the code, so it creates the
// "Verified" OTP record directly (the same record the portal creates after the customer types the code).
// Creates PER_RUN requests each run (SOQL limit); run again until it prints "remaining: 0".
// Customers who already have a case of the same type (created today) are skipped.
Integer PER_RUN = 4;
Integer remaining = 0;

Map<String, Account> customerByName = new Map<String, Account>();
for (Account a : [SELECT Id, Name FROM Account WHERE IsPersonAccount = true]) {
    customerByName.put(a.Name, a);
}
Map<Id, Id> bankAccountByCustomer = new Map<Id, Id>();
for (FinancialAccountParty p : [SELECT AccountId, FinancialAccountId FROM FinancialAccountParty WHERE Role = 'Owner']) {
    bankAccountByCustomer.put(p.AccountId, p.FinancialAccountId);
}
Set<String> alreadyHas = new Set<String>(); // customer + record type
for (Case c : [SELECT AccountId, RecordType.DeveloperName FROM Case WHERE AccountId != null AND CreatedDate = TODAY]) {
    alreadyHas.add(c.AccountId + c.RecordType.DeveloperName);
}

Map<String, Case> made = new Map<String, Case>(); // label -> case
List<String> log = new List<String>();

// ---------------------------------------------------------------- the scenarios
// label, customer, request type, extra
List<List<String>> plan = new List<List<String>>{
    new List<String>{ 'avenger-statement-3m', 'avenger kumar', 'Statement_Request', '3' },
    new List<String>{ 'billa-card-block', 'Billa pandi', 'Card_Block', 'Lost card at Chennai Central station' },
    new List<String>{ 'john-address', 'John Smith', 'Address_Change', 'Karnataka|Mysuru|88 Palace Road, Chamarajapuram|570005' },
    new List<String>{ 'kavya-long-statement', 'Kavya Menon', 'Statement_Request', '24' },
    new List<String>{ 'keerthana-debit-card', 'Keerthana Ananthanarayanan', 'Debit_Card_Request', 'First debit card for my savings account' },
    new List<String>{ 'koti-statement-6m', 'Koti Naga Manohar Ganji', 'Statement_Request', '6' },
    new List<String>{ 'kumara-fee', 'Kumara Swamy', 'Fee_Dispute', 'Charged minimum balance fee although my average balance was above the limit' },
    new List<String>{ 'meiyazhagan-statement-12m', 'Meiyazhagan B', 'Statement_Request', '12' },
    new List<String>{ 'nigel-fee', 'Nigel Adams', 'Fee_Dispute', 'Current account minimum balance charge - balance was maintained' },
    new List<String>{ 'priya-statement-1m', 'Priya Sharma', 'Statement_Request', '1' },
    new List<String>{ 'rachel-address', 'Rachel Adams', 'Address_Change', 'Tamil Nadu|Coimbatore|5 Race Course Road|641018' },
    new List<String>{ 'rukmini-debit-card', 'rukmini vasanth', 'Debit_Card_Request', 'Second debit card for travel' },
    new List<String>{ 'sababathy-card-block', 'Sababathy N', 'Card_Block', 'Card stolen - wallet lost' },
    new List<String>{ 'sudharshini-statement-2m', 'Sudharshini M', 'Statement_Request', '2' },
    new List<String>{ 'thiru-address', 'THIRU MURUGAN', 'Address_Change', 'Tamil Nadu|Madurai|41 North Veli Street|625001' },
    new List<String>{ 'uma-fee', 'UMA RANI', 'Fee_Dispute', 'Please explain this minimum balance charge' }
};
Map<String, String> recordTypeOf = new Map<String, String>{ 'Statement_Request' => 'BD360_Statement_Request',
    'Card_Block' => 'BD360_Card_Block', 'Address_Change' => 'BD360_Address_Change',
    'Debit_Card_Request' => 'BD360_Debit_Card_Request', 'Fee_Dispute' => 'BD360_Fee_Dispute' };
Integer i = 0;
for (List<String> step : plan) {
    i++;
    Account customer = customerByName.get(step[1]);
    if (customer == null || alreadyHas.contains(customer.Id + recordTypeOf.get(step[2]))) {
        continue;
    }
    if (made.size() >= PER_RUN) {
        remaining++;
        continue;
    }
    ServiceRequestService.RequestInput input = new ServiceRequestService.RequestInput();
    input.requestType = step[2];
    input.origin = Math.mod(i, 3) == 0 ? 'Phone' : 'Portal';
    Id bankAccountId = bankAccountByCustomer.get(customer.Id);

    if (step[2] == 'Statement_Request') {
        Integer months = Integer.valueOf(step[3]);
        input.financialAccountId = bankAccountId;
        input.statementTo = Date.newInstance(2026, 11, 30);
        input.statementFrom = input.statementTo.addMonths(-months).addDays(1);
        input.description = 'Account statement for ' + months + ' month(s)';
    } else if (step[2] == 'Card_Block') {
        input.cardId = [SELECT Id FROM IssuedCard WHERE AccountId = :customer.Id AND Card_Status__c = 'Issued' ORDER BY CreatedDate LIMIT 1].Id;
        input.description = step[3];
        input.otpId = verifiedCode(customer.Id, 'Card Block');
    } else if (step[2] == 'Address_Change') {
        List<String> parts = step[3].split('\\|');
        input.state = parts[0];
        input.city = parts[1];
        input.street = parts[2];
        input.postalCode = parts[3];
        input.description = 'Moved to a new house';
        input.otpId = verifiedCode(customer.Id, 'Address Change');
    } else if (step[2] == 'Debit_Card_Request') {
        input.financialAccountId = bankAccountId;
        input.description = step[3];
    } else if (step[2] == 'Fee_Dispute') {
        input.transactionId = [SELECT Id FROM FinancialAccountTransaction WHERE FinancialAccountId = :bankAccountId
                               AND Is_Fee__c = true ORDER BY TransactionDate DESC LIMIT 1].Id;
        input.description = step[3];
    }
    made.put(step[0], ServiceRequestService.createRequest(input, customer.Id));
}

System.debug('Created: ' + made.keySet() + ' remaining: ' + remaining);

/** A "Verified" one-time code, as if the customer had just typed it in the portal (hash of a random value). */
Id verifiedCode(Id customerId, String purpose) {
    OTP_Verification__c otp = new OTP_Verification__c(Account__c = customerId, Purpose__c = purpose, Status__c = 'Verified',
        Verified_At__c = System.now(), Expires_At__c = System.now().addMinutes(5), Attempts__c = 1,
        OTP_hash__c = EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Crypto.generateAesKey(128))));
    insert otp;
    return otp.Id;
}

