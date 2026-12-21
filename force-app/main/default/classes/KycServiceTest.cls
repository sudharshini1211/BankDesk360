/**
 * Tests for KycService (BBB-19, BBB-21, BBB-22) and the hand-over to RiskRatingService (BBB-20).
 *
 * Test.startTest() / Test.stopTest(): code between them gets a fresh set of governor limits,
 * and any asynchronous work started inside finishes at stopTest(), so we can assert the result.
 */
@isTest
private class KycServiceTest {

    @isTest
    static void lowRiskApplicantIsMatchedAndRatedFromTheDeposit() {
        // Priya: synthetic PAN ending in "A" = Match, salaried, small deposit -> 0 points
        ApplicationForm application = BD360TestData.createApplication('Priya', 'Sharma', 'ABCPK1234A', 'Salaried', 20000, 'Draft', null);

        Test.startTest();
        KycService.Request request = new KycService.Request();
        request.applicationId = application.Id;
        KycService.runKycCheck(new List<KycService.Request>{ request });
        Test.stopTest();

        ApplicationForm result = [SELECT KYC_Status__c, KYC_Result__c, PEP_Flag__c, Risk_Rating__c, Risk_Points__c, Risk_Reason__c, Status__c
                                  FROM ApplicationForm WHERE Id = :application.Id];
        System.assertEquals('Completed', result.KYC_Status__c);
        System.assertEquals('Match', result.KYC_Result__c);
        System.assertEquals(false, result.PEP_Flag__c);
        System.assertEquals(0, result.Risk_Points__c);
        System.assertEquals('Personal', result.Risk_Rating__c, '10 Dec: the level comes from the opening deposit (Rs 5,000)');
        System.assertEquals('Under Review', result.Status__c);
        System.assert(result.Risk_Reason__c.contains('Risk points: 0'), 'Reason must be stored with the rating');

        Integration_Log__c log = [SELECT Success__c, Status_Code__c, Request_Body__c, Retry_Count__c FROM Integration_Log__c WHERE Application_Form__c = :application.Id];
        System.assertEquals(true, log.Success__c);
        System.assertEquals(200, log.Status_Code__c);
        System.assert(log.Request_Body__c.contains('ABCPK1234A'));
        System.assertEquals(0, log.Retry_Count__c);
    }

    @isTest
    static void pepApplicantGetsHigherRating() {
        // Arjun: PAN ending in "P" = PEP (+2), self-employed (+1), deposit above 5,00,000 (+1) = 4 points.
        // 10 Dec: the level comes from the opening deposit (Rs 5,000 -> Personal); PEP always goes to L2 review.
        ApplicationForm application = BD360TestData.createApplication('Arjun', 'Mehta', 'ABCPA5678P', 'Self-Employed', 600000, 'Draft', null);

        Test.startTest();
        KycService.checkApplications(new Set<Id>{ application.Id });
        Test.stopTest();

        ApplicationForm result = [SELECT PEP_Flag__c, Risk_Points__c, Risk_Rating__c, Review_Level__c FROM ApplicationForm WHERE Id = :application.Id];
        System.assertEquals(true, result.PEP_Flag__c);
        System.assertEquals(4, result.Risk_Points__c);
        System.assertEquals('Personal', result.Risk_Rating__c);
        System.assertEquals('L2', result.Review_Level__c, 'PEP is always reviewed at L2');
    }

    @isTest
    static void failedCallKeepsTheApplicationAndCanBeRetried() {
        // PAN ending in "F" simulates the KYC service being down
        ApplicationForm application = BD360TestData.createApplication('Ravi', 'Kumar', 'ABCPR9999F', 'Salaried', 10000, 'Draft', null);

        Test.startTest();
        KycService.checkApplications(new Set<Id>{ application.Id });
        KycService.checkApplications(new Set<Id>{ application.Id }); // officer presses Retry KYC
        Test.stopTest();

        ApplicationForm result = [SELECT KYC_Status__c, Status__c, Risk_Rating__c FROM ApplicationForm WHERE Id = :application.Id];
        System.assertEquals('Failed', result.KYC_Status__c, 'Failure is recorded on the application');
        System.assertEquals('Draft', result.Status__c, 'The application is kept as it was, not lost or moved on');
        System.assertEquals(null, result.Risk_Rating__c, 'No rating without a KYC result');

        List<Integration_Log__c> logs = [SELECT Success__c, Error_Message__c, Retry_Count__c FROM Integration_Log__c
                                         WHERE Application_Form__c = :application.Id ORDER BY Retry_Count__c];
        System.assertEquals(2, logs.size(), 'Every call is logged, including failures');
        System.assertEquals(false, logs[0].Success__c);
        System.assertNotEquals(null, logs[0].Error_Message__c);
        System.assertEquals(1, logs[1].Retry_Count__c, 'Second call is counted as a retry');
    }

    @isTest
    static void retriesStopAfterThree() {
        // Service down: first call + 3 retries are logged, the 5th attempt is refused (no call, no log)
        ApplicationForm application = BD360TestData.createApplication('Ravi', 'Kumar', 'ABCPR9998F', 'Salaried', 10000, 'Draft', null);

        Test.startTest();
        for (Integer i = 0; i < 5; i++) {
            KycService.checkApplications(new Set<Id>{ application.Id });
        }
        Test.stopTest();

        List<Integration_Log__c> logs = [SELECT Retry_Count__c FROM Integration_Log__c
                                         WHERE Application_Form__c = :application.Id ORDER BY Retry_Count__c];
        System.assertEquals(4, logs.size(), 'calls 0, 1, 2, 3 - never more than 3 retries');
        System.assertEquals(3, logs[3].Retry_Count__c);
    }

    @isTest
    static void realHttpCalloutPathUsesTheResponse() {
        ApplicationForm application = BD360TestData.createApplication('Meera', 'Iyer', 'ABCPM1111A', 'Salaried', 10000, 'Draft', null);
        KycService.forceHttpCallout = true;
        Test.setMock(HttpCalloutMock.class, new KycCalloutMock(200, '{"result":"No Match","pepFlag":false,"score":12}'));

        Test.startTest();
        KycService.checkApplications(new Set<Id>{ application.Id });
        Test.stopTest();

        ApplicationForm result = [SELECT KYC_Result__c, KYC_Score__c, Risk_Points__c, Risk_Rating__c FROM ApplicationForm WHERE Id = :application.Id];
        System.assertEquals('No Match', result.KYC_Result__c);
        System.assertEquals(12, result.KYC_Score__c);
        System.assertEquals(3, result.Risk_Points__c);
        System.assertEquals('Personal', result.Risk_Rating__c);
        Integration_Log__c log = [SELECT Endpoint__c FROM Integration_Log__c WHERE Application_Form__c = :application.Id];
        System.assert(log.Endpoint__c.startsWith('callout:'), 'Named Credential is used, no hard-coded URL');
    }

    @isTest
    static void httpErrorIsLoggedAsFailure() {
        ApplicationForm application = BD360TestData.createApplication('Kiran', 'Rao', 'ABCPK2222A', 'Salaried', 10000, 'Draft', null);
        KycService.forceHttpCallout = true;
        Test.setMock(HttpCalloutMock.class, new KycCalloutMock(500, '{"error":"down"}'));

        Test.startTest();
        KycService.checkApplications(new Set<Id>{ application.Id });
        Test.stopTest();

        System.assertEquals('Failed', [SELECT KYC_Status__c FROM ApplicationForm WHERE Id = :application.Id].KYC_Status__c);
        Integration_Log__c log = [SELECT Success__c, Status_Code__c FROM Integration_Log__c WHERE Application_Form__c = :application.Id];
        System.assertEquals(false, log.Success__c);
        System.assertEquals(500, log.Status_Code__c);
    }

    @isTest
    static void bulkApplicationsAreAllChecked() {
        // 50 applications in one call: proves there is no query or DML inside the loop
        List<ApplicationForm> applications = new List<ApplicationForm>();
        for (Integer i = 0; i < 50; i++) {
            applications.add(new ApplicationForm(UsageType = 'DepositOrigination', Status__c = 'Draft', Identity_Type__c = 'PAN',
                Identity_Number__c = 'BULKP' + String.valueOf(1000 + i) + 'A', Employment_Type__c = 'Salaried', Expected_Monthly_Deposit__c = 1000));
        }
        insert applications;
        Set<Id> ids = new Map<Id, ApplicationForm>(applications).keySet();

        Test.startTest();
        KycService.checkApplications(ids);
        Test.stopTest();

        System.assertEquals(50, [SELECT COUNT() FROM ApplicationForm WHERE Id IN :ids AND KYC_Status__c = 'Completed' AND Risk_Rating__c = 'Personal' AND Review_Level__c = 'L1'], '10 Dec: no deposit -> Personal, KYC Match -> L1');
        System.assertEquals(50, [SELECT COUNT() FROM Integration_Log__c WHERE Application_Form__c IN :ids]);
    }

    @isTest
    static void simulatorRules() {
        System.assertEquals('No Match', KycService.simulate('ABCDE1234X').result);
        System.assertEquals('Manual Review', KycService.simulate('ABCDE1234M').result);
        System.assertEquals('Manual Review', KycService.simulate('').result);
        System.assertEquals(true, KycService.simulate('ABCDE1234P').pepFlag);
        System.assertEquals('Match', KycService.simulate('ABCDE1234A').result);
    }
}
