// BankDesk360 - persona users for the demo and the login-as security tests (plan 1.2, BBB-64).
// Creates Anil, Rahul, Tara, Meena and Kabir with role, FSC licence, BD360 permission set and queues.
// Their welcome emails (set-password links) go to YOUR email, so you can log in as each of them.
// Usernames end in @nexorabank-bd360.demo because usernames must be unique across all Salesforce orgs.
// Also adds you (the admin) to the case queues so you can work and approve cases.
String adminEmail = UserInfo.getUserEmail();
Profile staffProfile = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];

// persona -> [last name, role, permission set, queues]
Map<String, List<String>> personas = new Map<String, List<String>>{
    'Anil'  => new List<String>{ 'Officer',    'BD360_Onboarding_Officer', 'BD360_Onboarding_Officer', 'BD360_Onboarding_Officers' },
    'Rahul' => new List<String>{ 'Agent',      'BD360_Service_Agent',      'BD360_Service_Agent',      'BD360_Card_Services,BD360_Account_Services' },
    'Tara'  => new List<String>{ 'Lead',       'BD360_Team_Lead',          'BD360_Team_Lead_Manager',  'BD360_Team_Leads' },
    'Meena' => new List<String>{ 'Manager',    'BD360_Service_Manager',    'BD360_Team_Lead_Manager',  'BD360_Service_Managers' },
    'Kabir' => new List<String>{ 'Compliance', 'BD360_Compliance',         'BD360_Compliance',         'BD360_Compliance' }
};

Map<String, Id> roleIds = new Map<String, Id>();
for (UserRole role : [SELECT Id, DeveloperName FROM UserRole WHERE DeveloperName LIKE 'BD360_%']) roleIds.put(role.DeveloperName, role.Id);
Map<String, Id> permSetIds = new Map<String, Id>();
for (PermissionSet ps : [SELECT Id, Name FROM PermissionSet WHERE Name LIKE 'BD360_%']) permSetIds.put(ps.Name, ps.Id);
Map<String, Id> queueIds = new Map<String, Id>();
for (Group q : [SELECT Id, DeveloperName FROM Group WHERE Type = 'Queue' AND DeveloperName LIKE 'BD360_%']) queueIds.put(q.DeveloperName, q.Id);
List<PermissionSetLicense> fscLicence = [SELECT Id FROM PermissionSetLicense WHERE MasterLabel = 'Financial Services Cloud Standard' LIMIT 1];

Map<String, User> users = new Map<String, User>();
for (String firstName : personas.keySet()) {
    List<String> info = personas.get(firstName);
    String username = firstName.toLowerCase() + '.' + info[0].toLowerCase() + '@nexorabank-bd360.demo';
    List<User> existing = [SELECT Id FROM User WHERE Username = :username];
    if (!existing.isEmpty()) { users.put(firstName, existing[0]); continue; }
    users.put(firstName, new User(FirstName = firstName, LastName = info[0], Username = username, Email = adminEmail,
        Alias = firstName.left(5).toLowerCase(), CommunityNickname = firstName.toLowerCase() + '.bd360',
        ProfileId = staffProfile.Id, UserRoleId = roleIds.get(info[1]),
        TimeZoneSidKey = 'Asia/Kolkata', LocaleSidKey = 'en_IN', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US'));
}
Database.DMLOptions options = new Database.DMLOptions();
options.EmailHeader.triggerUserEmail = true;
options.optAllOrNone = false;
List<User> toInsert = new List<User>();
for (User u : users.values()) if (u.Id == null) toInsert.add(u);
Database.SaveResult[] results = Database.insert(toInsert, options);
for (Integer i = 0; i < results.size(); i++) {
    System.debug('BD360 user ' + toInsert[i].Username + ': ' + (results[i].isSuccess() ? 'created' : String.valueOf(results[i].getErrors())));
}

List<PermissionSetLicenseAssign> licences = new List<PermissionSetLicenseAssign>();
List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
List<GroupMember> members = new List<GroupMember>();
for (String firstName : users.keySet()) {
    User u = users.get(firstName);
    if (u.Id == null) continue;
    List<String> info = personas.get(firstName);
    if (!fscLicence.isEmpty()) licences.add(new PermissionSetLicenseAssign(AssigneeId = u.Id, PermissionSetLicenseId = fscLicence[0].Id));
    assignments.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = permSetIds.get(info[2])));
    for (String queueName : info[3].split(',')) members.add(new GroupMember(GroupId = queueIds.get(queueName), UserOrGroupId = u.Id));
}
// the admin works and approves cases in the demo too
for (String queueName : new List<String>{ 'BD360_Card_Services', 'BD360_Account_Services', 'BD360_Team_Leads', 'BD360_Service_Managers' }) {
    members.add(new GroupMember(GroupId = queueIds.get(queueName), UserOrGroupId = UserInfo.getUserId()));
}
for (Database.SaveResult r : Database.insert(licences, false)) if (!r.isSuccess()) System.debug('BD360 licence: ' + r.getErrors());
for (Database.SaveResult r : Database.insert(assignments, false)) if (!r.isSuccess()) System.debug('BD360 permission set: ' + r.getErrors());
for (Database.SaveResult r : Database.insert(members, false)) if (!r.isSuccess()) System.debug('BD360 queue (may already be a member): ' + r.getErrors());
// Issue #107: the Applications tab needs the FSC user permission "Access Application Form Objects", which only the
// FSC Sales licence + FSCSales permission set give. Anil (creates and approves L1), Kabir (approves L2) and
// Meena (oversight) work with applications, so they get it.
List<PermissionSetLicense> fscSalesLicence = [SELECT Id FROM PermissionSetLicense WHERE MasterLabel = 'FSC Sales' LIMIT 1];
List<PermissionSet> fscSalesPermSet = [SELECT Id FROM PermissionSet WHERE Name = 'FSCSales' LIMIT 1];
for (String firstName : new List<String>{ 'Anil', 'Kabir', 'Meena' }) {
    if (users.get(firstName).Id == null || fscSalesLicence.isEmpty() || fscSalesPermSet.isEmpty()) continue;
    Database.insert(new PermissionSetLicenseAssign(AssigneeId = users.get(firstName).Id, PermissionSetLicenseId = fscSalesLicence[0].Id), false);
    Database.insert(new PermissionSetAssignment(AssigneeId = users.get(firstName).Id, PermissionSetId = fscSalesPermSet[0].Id), false);
}
// Issue #119 (A111): the BD360 dashboards are dynamic, so the manager needs View All (read only) on the objects behind
// the reports to see the whole bank's numbers. Only Meena gets this.
List<PermissionSet> managerReporting = [SELECT Id FROM PermissionSet WHERE Name = 'BD360_Manager_Reporting' LIMIT 1];
if (users.get('Meena').Id != null && !managerReporting.isEmpty()) {
    Database.insert(new PermissionSetAssignment(AssigneeId = users.get('Meena').Id, PermissionSetId = managerReporting[0].Id), false);
}
// Manager chain for escalation and the role hierarchy (BBB-64): Rahul -> Tara -> Meena; Anil -> Meena
List<User> managerUpdates = new List<User>();
if (users.get('Tara').Id != null && users.get('Meena').Id != null) {
    managerUpdates.add(new User(Id = users.get('Tara').Id, ManagerId = users.get('Meena').Id));
    if (users.get('Rahul').Id != null) managerUpdates.add(new User(Id = users.get('Rahul').Id, ManagerId = users.get('Tara').Id));
    if (users.get('Anil').Id != null) managerUpdates.add(new User(Id = users.get('Anil').Id, ManagerId = users.get('Meena').Id));
}
for (Database.SaveResult r : Database.update(managerUpdates, false)) if (!r.isSuccess()) System.debug('BD360 manager: ' + r.getErrors());
System.debug('BD360 personas done. Welcome emails go to ' + adminEmail);
