/**
 * Tests for CaseMilestoneService: closing a case stops its SLA clock.
 */
@IsTest
private class CaseMilestoneServiceTest {

    /** Creates a case under a BD360 entitlement so Salesforce adds a resolution milestone. */
    private static Case newCaseWithSla() {
        SlaProcess process = [SELECT Id FROM SlaProcess WHERE Name = 'BD360 Card Block' AND IsActive = true AND IsVersionDefault = true LIMIT 1];
        Account customer = new Account(Name = 'Milestone Test Customer');
        insert customer;
        Entitlement sla = new Entitlement(Name = 'Milestone Test SLA', AccountId = customer.Id,
            SlaProcessId = process.Id, StartDate = Date.today().addDays(-1));
        insert sla;
        Case request = new Case(Subject = 'Card block test', Status = 'New', Priority = 'Medium',
            AccountId = customer.Id, EntitlementId = sla.Id);
        insert request;
        return request;
    }

    private static List<CaseMilestone> milestonesOf(Id caseId) {
        return [SELECT Id, IsCompleted, CompletionDate FROM CaseMilestone WHERE CaseId = :caseId];
    }

    @IsTest
    static void closedCaseMilestonesAreCompleted() {
        Case request = newCaseWithSla();
        System.assert(!milestonesOf(request.Id).isEmpty(), 'The entitlement should add a milestone');

        request.Status = 'Closed';
        update request;

        CaseMilestoneService.Request input = new CaseMilestoneService.Request();
        input.caseId = request.Id;
        Test.startTest();
        CaseMilestoneService.completeFromFlow(new List<CaseMilestoneService.Request>{ input, new CaseMilestoneService.Request() });
        Test.stopTest();

        for (CaseMilestone milestone : milestonesOf(request.Id)) {
            System.assert(milestone.IsCompleted, 'SLA clock must stop once the case is closed');
            System.assertNotEquals(null, milestone.CompletionDate, 'Completion date is set');
        }
    }

    @IsTest
    static void openCaseIsNotTouched() {
        Case request = newCaseWithSla();
        Test.startTest();
        CaseMilestoneService.completeOpenMilestones(new Set<Id>{ request.Id });
        CaseMilestoneService.completeOpenMilestones(null);
        Test.stopTest();

        for (CaseMilestone milestone : milestonesOf(request.Id)) {
            System.assert(!milestone.IsCompleted, 'An open case keeps its SLA clock running');
        }
    }
}
