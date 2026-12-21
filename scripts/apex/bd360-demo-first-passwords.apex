// BankDesk360 - demo Net Banking login (user decision, 2 Dec).
// Sets the FIRST password of existing synthetic portal users by the agreed rule
//   first name (lower case) + date of birth DDMMYYYY + last 4 digits of the mobile number
// and switches on Must_Change_Password__c, so Net Banking asks them for their own password at the next login.
// Only users with an @nexorabank.example email are changed (PortalPasswordService checks this). This OVERWRITES
// their current password. The passwords are never printed.
List<String> usernames = new List<String>{
    'priya.customer@nexorabank.example.bd360',
    'neha.validation@nexorabank.example.bd360'
};
List<Id> userIds = new List<Id>(new Map<Id, User>([SELECT Id FROM User WHERE Username IN :usernames AND IsActive = true]).keySet());
PortalPasswordService.setFirstPasswords(userIds);
for (User person : [SELECT Username, Must_Change_Password__c FROM User WHERE Id IN :userIds]) {
    System.debug('FIRSTPW ' + person.Username + ' must change = ' + person.Must_Change_Password__c);
}
