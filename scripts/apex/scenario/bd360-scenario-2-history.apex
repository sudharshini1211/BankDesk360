// Scenario load step 2 (user request, 14 Dec): 24 months of everyday banking history (Dec 2024 - Nov 2026).
// Every month adds up to zero (money in = money out), so balances and customer levels do NOT change.
// Savings / Salary accounts: salary in; rent, EMI, card bill, UPI, bills, ATM, SIP out.
// Current accounts: client payments in; vendors, GST, office rent, payroll out.
// Low-balance accounts get a "Minimum balance charge" (Is_Fee__c) in some months, so fee disputes have real fees.
// Runs ACCOUNTS_PER_RUN accounts each time (governor limits); run it again until it prints "remaining: 0".
// All names below (employers, shops, landlords) are fictional.

Integer ACCOUNTS_PER_RUN = 4;
Date firstMonth = Date.newInstance(2024, 12, 1);
Integer MONTHS = 24;

// accounts that do not have history yet (only an opening deposit, or payments made this month)
List<FinancialAccount> todo = new List<FinancialAccount>();
Integer remaining = 0;
for (FinancialAccount bankAccount : [
    SELECT Id, Name, Current_Balance__c, Product.Account_Type__c,
        (SELECT Id FROM FinancialAccountTransactions WHERE Description != 'Opening deposit' AND TransactionDate < 2026-12-01T00:00:00Z LIMIT 1)
    FROM FinancialAccount
    WHERE Id IN (SELECT FinancialAccountId FROM FinancialAccountParty WHERE Account.IsPersonAccount = true)
    ORDER BY Name
]) {
    if (!bankAccount.FinancialAccountTransactions.isEmpty()) {
        continue;
    }
    if (todo.size() < ACCOUNTS_PER_RUN) {
        todo.add(bankAccount);
    } else {
        remaining++;
    }
}

List<String> employers = new List<String>{ 'Coral Grid Technologies Pvt Ltd', 'Sahyadri Logistics Ltd', 'Indus Care Hospitals',
    'Bluepeak Software Services', 'State Treasury - Salary', 'Kaveri Textiles Pvt Ltd' };
List<String> shops = new List<String>{ 'Fresh Basket Groceries', 'Annapoorna Mess', 'City Care Pharmacy', 'Metro Fuel Station',
    'Green Leaf Supermarket', 'Sri Ganesh Stores' };
List<String> clients = new List<String>{ 'Orbit Retail LLP', 'Vistara Exports', 'Lotus Builders', 'Sunrise Traders' };

List<FinancialAccountTransaction> rows = new List<FinancialAccountTransaction>();
Integer accountNo = 0;
for (FinancialAccount bankAccount : todo) {
    accountNo++;
    Decimal balance = bankAccount.Current_Balance__c == null ? 0 : bankAccount.Current_Balance__c;
    Boolean isCurrent = bankAccount.Product.Account_Type__c == 'Current';
    // monthly money-in: about 6% of the balance, between Rs 25,000 and Rs 12,00,000, rounded to Rs 1,000
    Decimal income = (balance * 0.06 / 1000).round(System.RoundingMode.HALF_UP) * 1000;
    income = Math.max(25000, Math.min(1200000, income));
    String employer = employers[Math.mod(accountNo + todo.size(), employers.size())];
    Decimal fee = isCurrent ? 1180 : 590; // incl. GST; Current above the agent limit of Rs 1,000 (approval needed)
    Boolean lowBalance = balance < (isCurrent ? 500000 : 50000);

    for (Integer m = 0; m < MONTHS; m++) {
        Date month = firstMonth.addMonths(m);
        Integer wobble = Math.mod(m * 7 + accountNo * 3, 9); // 0..8, makes each month a little different
        Decimal moneyIn = income + wobble * 500;
        List<Object[]> outs = new List<Object[]>(); // { day, description, share of money-in }

        if (isCurrent) {
            rows.add(tx(bankAccount.Id, month, 3, 'NEFT from ' + clients[Math.mod(m, clients.size())], (moneyIn * 0.6).round(), 'Credit', false));
            rows.add(tx(bankAccount.Id, month, 15, 'RTGS from ' + clients[Math.mod(m + 1, clients.size())], moneyIn - (moneyIn * 0.6).round(), 'Credit', false));
            outs.add(new Object[]{ 5, 'Vendor payment - Sri Ganesh Stores', 0.30 });
            outs.add(new Object[]{ 7, 'Payroll - staff salaries', 0.35 });
            outs.add(new Object[]{ 10, 'Office rent - Mahalakshmi Properties', 0.10 });
            outs.add(new Object[]{ 20, 'GST payment - GSTN challan', 0.12 });
            outs.add(new Object[]{ 22, 'Electricity and internet bills', 0.03 });
        } else {
            rows.add(tx(bankAccount.Id, month, 1, 'Salary credit - ' + employer, moneyIn, 'Credit', false));
            outs.add(new Object[]{ 3, 'Rent - NEFT to landlord', 0.22 });
            outs.add(new Object[]{ 5, 'Home loan EMI', 0.15 });
            outs.add(new Object[]{ 8, 'Credit card bill payment', 0.14 });
            outs.add(new Object[]{ 11, 'UPI - ' + shops[Math.mod(m, shops.size())], 0.06 });
            outs.add(new Object[]{ 14, 'Electricity and mobile bills', 0.03 });
            outs.add(new Object[]{ 18, 'ATM cash withdrawal', 0.05 });
            outs.add(new Object[]{ 24, 'UPI - ' + shops[Math.mod(m + 3, shops.size())], 0.04 });
        }
        Decimal spent = 0;
        // minimum-balance charge every 5th month for low-balance accounts
        if (lowBalance && Math.mod(m + accountNo, 5) == 0) {
            rows.add(tx(bankAccount.Id, month, 26, 'Minimum balance charge', fee, 'Debit', true));
            spent += fee;
        }
        for (Object[] o : outs) {
            Decimal amount = (moneyIn * (Decimal) o[2]).round();
            rows.add(tx(bankAccount.Id, month, (Integer) o[0], (String) o[1], amount, 'Debit', false));
            spent += amount;
        }
        // the rest goes to a SIP / transfer, so the month adds up to zero
        rows.add(tx(bankAccount.Id, month, 28, isCurrent ? 'Transfer to fixed deposit' : 'SIP - mutual fund', moneyIn - spent, 'Debit', false));
    }
}
insert rows; // flow BD360_Transaction_Balance recalculates: totals per month are zero, so balances stay the same
System.debug('History rows: ' + rows.size() + ' for ' + todo.size() + ' accounts. Accounts remaining: ' + remaining);

/** One transaction row on a day of the month, at 10:00 India time. */
FinancialAccountTransaction tx(Id accountId, Date month, Integer day, String description, Decimal amount, String direction, Boolean isFee) {
    Date onDay = Date.newInstance(month.year(), month.month(), day);
    return new FinancialAccountTransaction(FinancialAccountId = accountId, TransactionDate = Datetime.newInstance(onDay, Time.newInstance(10, 0, 0, 0)),
        Description = description, Amount = amount, DebitCreditIndicator = direction, Is_Fee__c = isFee);
}
