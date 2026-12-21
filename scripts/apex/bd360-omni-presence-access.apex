// WARNING (issue #109): every deploy of BD360_Service_Agent or BD360_Admin removes this access again, and the
// Omni-Channel widget then shows only Offline. Run this script again after deploying either permission set.
// (Adding <servicePresenceStatusAccesses> to the permission set XML does not work in bd360: deploy says Changed but the org ignores it.)
// Phase 5C: give staff access to the Omni-Channel presence statuses so they can go Online
// and receive portal chats. Safe to run again: it only adds access that is missing.
// Statuses: BD360_Available_Chat ("Available - Chat"), BD360_Busy ("Busy").
// Permission sets: BD360_Admin (admin) and BD360_Service_Agent (Rahul and other agents).
List<ServicePresenceStatus> statuses = [
    SELECT Id, DeveloperName FROM ServicePresenceStatus
    WHERE DeveloperName IN ('BD360_Available_Chat', 'BD360_Busy')
];
List<PermissionSet> permSets = [
    SELECT Id, Name FROM PermissionSet
    WHERE Name IN ('BD360_Admin', 'BD360_Service_Agent')
];

// Find the access rows that already exist, so we do not insert duplicates.
Set<String> existing = new Set<String>();
for (SetupEntityAccess sea : [
    SELECT ParentId, SetupEntityId FROM SetupEntityAccess
    WHERE ParentId IN :permSets AND SetupEntityId IN :statuses
]) {
    existing.add(String.valueOf(sea.ParentId) + String.valueOf(sea.SetupEntityId));
}

List<SetupEntityAccess> toInsert = new List<SetupEntityAccess>();
for (PermissionSet ps : permSets) {
    for (ServicePresenceStatus st : statuses) {
        if (!existing.contains(String.valueOf(ps.Id) + String.valueOf(st.Id))) {
            toInsert.add(new SetupEntityAccess(ParentId = ps.Id, SetupEntityId = st.Id));
        }
    }
}
insert toInsert;
System.debug('Presence status access rows added: ' + toInsert.size());
