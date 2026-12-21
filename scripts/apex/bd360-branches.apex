// BD360 branches (user decision, 10 Dec). Safe to run again: existing codes are updated, not duplicated.
// IFSC rule: NXRB (bank) + 000 (fixed) + first letter of the city + 3-digit number in order for that letter.
//   Kolkata = K001 and Kochi = K002 (same first letter -> next number).
// Bengaluru is the MAIN branch: every new account is opened there (BD360_Setting__mdt.Main_Branch_Code__c).
// The other nine are shown for the demo only. Addresses are fictional.
List<List<String>> rows = new List<List<String>>{
    // name, IFSC (BranchCode)
    new List<String>{ 'Nexora Bank - Bengaluru Main Branch', 'NXRB000B001' },
    new List<String>{ 'Nexora Bank - Mumbai Branch',         'NXRB000M001' },
    new List<String>{ 'Nexora Bank - New Delhi Branch',      'NXRB000N001' },
    new List<String>{ 'Nexora Bank - Chennai Branch',        'NXRB000C001' },
    new List<String>{ 'Nexora Bank - Hyderabad Branch',      'NXRB000H001' },
    new List<String>{ 'Nexora Bank - Kolkata Branch',        'NXRB000K001' },
    new List<String>{ 'Nexora Bank - Pune Branch',           'NXRB000P001' },
    new List<String>{ 'Nexora Bank - Ahmedabad Branch',      'NXRB000A001' },
    new List<String>{ 'Nexora Bank - Jaipur Branch',         'NXRB000J001' },
    new List<String>{ 'Nexora Bank - Kochi Branch',          'NXRB000K002' }
};
Map<String, BranchUnit> existing = new Map<String, BranchUnit>();
for (BranchUnit b : [SELECT Id, BranchCode FROM BranchUnit WHERE BranchCode LIKE 'NXRB%']) {
    existing.put(b.BranchCode, b);
}
BranchUnit main;
List<BranchUnit> toSave = new List<BranchUnit>();
for (List<String> row : rows) {
    BranchUnit b = existing.containsKey(row[1]) ? existing.get(row[1]) : new BranchUnit(BranchCode = row[1]);
    b.Name = row[0];
    b.IsActive = true;
    b.Type = 'PhysicalAndVirtual';
    toSave.add(b);
}
upsert toSave;
// the nine demo branches report to the main branch
Id mainId = toSave[0].Id;
for (Integer i = 1; i < toSave.size(); i++) {
    toSave[i].ParentBranchUnitId = mainId;
}
update toSave;
System.debug('Branches saved: ' + toSave.size());
