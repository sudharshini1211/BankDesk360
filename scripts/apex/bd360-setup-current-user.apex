// BankDesk360 - run ONCE after Batch 1 is deployed, as the admin who will run the demo.
// Gives you a role (portal users can only be created for customers whose owner has a role)
// and makes you a member of the three approval queues so you can approve in the demo.
// Kept separate from the data script because User / GroupMember are "setup" objects
// and cannot be saved in the same transaction as normal records (mixed DML).
UserRole managerRole = [SELECT Id FROM UserRole WHERE DeveloperName = 'BD360_Service_Manager' LIMIT 1];
User me = new User(Id = UserInfo.getUserId(), UserRoleId = managerRole.Id);
update me;

List<GroupMember> memberships = new List<GroupMember>();
for (Group queue : [SELECT Id FROM Group WHERE Type = 'Queue'
                    AND DeveloperName IN ('BD360_Onboarding_Officers', 'BD360_Service_Managers', 'BD360_Compliance')]) {
    memberships.add(new GroupMember(GroupId = queue.Id, UserOrGroupId = UserInfo.getUserId()));
}
Database.insert(memberships, false);
System.debug('BD360 setup done: role set, queue memberships = ' + memberships.size());
