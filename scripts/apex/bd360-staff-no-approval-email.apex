// 14 Dec (user decision): bank staff get no email; their alerts are the bell notification + Slack.
// Sets "Receive Approval Request Emails" = Never for every active BankDesk360 staff user (users with a BD360 role).
// Undo: run again with the value false.
List<User> staff = [SELECT Id, Name FROM User
                    WHERE IsActive = true AND UserType = 'Standard' AND UserRole.Name LIKE 'BD360%'];
for (User person : staff) {
    person.UserPreferencesReceiveNoNotificationsAsApprover = true;
}
update staff;
System.debug('Approval request emails switched off for ' + staff.size() + ' staff users');
