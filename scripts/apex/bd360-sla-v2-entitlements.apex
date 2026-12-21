// 14 Dec (user decision): SLA in hours. Points the 5 BD360 entitlements at version 2 of their entitlement
// process (deployed from .sfdx/tmp/ep2). New cases then get the hour-based milestones; existing cases keep v1.
// Undo: run again with targetVersion = 1.
Integer targetVersion = 2;
Map<String, Id> processIdByName = new Map<String, Id>();
for (SlaProcess process : [SELECT Id, Name FROM SlaProcess WHERE Name LIKE 'BD360%' AND VersionNumber = :targetVersion]) {
    processIdByName.put(process.Name, process.Id);
}
List<Entitlement> entitlements = [SELECT Id, Name, SlaProcessId FROM Entitlement WHERE Name LIKE 'BD360%'];
for (Entitlement entitlement : entitlements) {
    if (processIdByName.containsKey(entitlement.Name)) {
        entitlement.SlaProcessId = processIdByName.get(entitlement.Name);
    }
}
update entitlements;
System.debug('Entitlements now on version ' + targetVersion + ': ' + entitlements.size());
