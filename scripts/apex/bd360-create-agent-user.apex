// BankDesk360 - agent user for the Agentforce agent "Nexora Bank Assistant" (BBB-50, BBB-51, BBB-53, runbook R10).
// The agent runs its actions as this user, so it only gets: the standard Agentforce Service Agent user access
// (permission set group AgentforceServiceAgentUserPsg, same as the org's sample agents) + BD360_Agent_Actions.
// Safe to run again: an existing user is reused and duplicate assignments are skipped.
String username = 'nexora.assistant@nexorabank-bd360.demo';
List<User> existing = [SELECT Id FROM User WHERE Username = :username];
User agentUser;
if (existing.isEmpty()) {
    agentUser = new User(FirstName = 'Nexora', LastName = 'Bank Assistant', Username = username,
        Email = UserInfo.getUserEmail(), Alias = 'nxasst', CommunityNickname = 'nexora.assistant.bd360',
        ProfileId = [SELECT Id FROM Profile WHERE Name = 'Einstein Agent User' LIMIT 1].Id,
        TimeZoneSidKey = 'Asia/Kolkata', LocaleSidKey = 'en_IN', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US');
    insert agentUser;
} else {
    agentUser = existing[0];
}

List<PermissionSetLicenseAssign> licences = new List<PermissionSetLicenseAssign>();
for (PermissionSetLicense licence : [SELECT Id FROM PermissionSetLicense
                                     WHERE MasterLabel IN ('Agentforce Service Agent User', 'Einstein Prompt Templates')]) {
    licences.add(new PermissionSetLicenseAssign(AssigneeId = agentUser.Id, PermissionSetLicenseId = licence.Id));
}
for (Database.SaveResult r : Database.insert(licences, false)) if (!r.isSuccess()) System.debug('BD360 licence (may already exist): ' + r.getErrors());

List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>{
    new PermissionSetAssignment(AssigneeId = agentUser.Id,
        PermissionSetGroupId = [SELECT Id FROM PermissionSetGroup WHERE DeveloperName = 'AgentforceServiceAgentUserPsg' LIMIT 1].Id),
    new PermissionSetAssignment(AssigneeId = agentUser.Id,
        PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'BD360_Agent_Actions' LIMIT 1].Id)
};
for (Database.SaveResult r : Database.insert(assignments, false)) if (!r.isSuccess()) System.debug('BD360 permission (may already exist): ' + r.getErrors());
System.debug('BD360 agent user ready: ' + username);
