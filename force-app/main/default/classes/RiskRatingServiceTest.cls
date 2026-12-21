/**
 * Tests for RiskRatingService (BBB-20, changed 10 Dec). The rule values come from the deployed
 * Risk_Rule__mdt records (custom metadata is visible in tests). The level now comes from the opening deposit;
 * the points are kept for information; Review_Level__c picks L1 or L2.
 */
@isTest
private class RiskRatingServiceTest {

    /** An application with a KYC result and the given opening deposit. */
    private static ApplicationForm ratedApplication(String lastName, String pan, String employment, String kycResult, Decimal deposit) {
        Product2 savings = BD360TestData.createProduct('Nexora Savings ' + lastName);
        ApplicationForm application = BD360TestData.createApplication('Test', lastName, pan, employment, 10000, 'Draft', savings.Id);
        application.KYC_Status__c = 'Completed';
        application.KYC_Result__c = kycResult;
        update application;
        ApplicationFormProduct chosen = [SELECT Id FROM ApplicationFormProduct WHERE ApplicationFormId = :application.Id LIMIT 1];
        chosen.Opening_Deposit__c = deposit;
        update chosen;
        return application;
    }

    private static ApplicationForm reload(Id applicationId) {
        return [SELECT Risk_Points__c, Risk_Rating__c, Risk_Reason__c, Review_Level__c, PEP_Flag__c, Employment_Type__c, Status__c
                FROM ApplicationForm WHERE Id = :applicationId];
    }

    @isTest
    static void manualReviewIsPersonalButReviewedAtL2() {
        ApplicationForm application = ratedApplication('Nair', 'ABCPN3333M', null, 'Manual Review', 10000);

        Test.startTest();
        RiskRatingService.Request request = new RiskRatingService.Request();
        request.applicationId = application.Id;
        RiskRatingService.calculate(new List<RiskRatingService.Request>{ request });
        Test.stopTest();

        ApplicationForm result = reload(application.Id);
        Assert.areEqual(3, result.Risk_Points__c, 'Manual Review +2, blank employment counts as Unknown +1');
        Assert.areEqual('Personal', result.Risk_Rating__c, 'Rs 10,000 opening deposit is Personal');
        Assert.areEqual('L2', result.Review_Level__c, 'a KYC result other than Match always goes to L2');
        Assert.areEqual('Under Review', result.Status__c);
        Assert.isTrue(result.Risk_Reason__c.contains('KYC Manual Review'), result.Risk_Reason__c);
    }

    @isTest
    static void matchWithPriorityDepositIsReviewedAtL1() {
        ApplicationForm application = ratedApplication('Rao', 'ABCPR1111A', 'Salaried', 'Match', 600000);

        Test.startTest();
        RiskRatingService.rateApplications(new Set<Id>{ application.Id });
        Test.stopTest();

        ApplicationForm result = reload(application.Id);
        Assert.areEqual('Priority', result.Risk_Rating__c);
        Assert.areEqual('L1', result.Review_Level__c);
    }

    @isTest
    static void premiumDepositIsReviewedAtL2() {
        ApplicationForm application = ratedApplication('Bose', 'ABCPB2222A', 'Salaried', 'Match', 15000000);

        Test.startTest();
        RiskRatingService.rateApplications(new Set<Id>{ application.Id });
        Test.stopTest();

        ApplicationForm result = reload(application.Id);
        Assert.areEqual('Premium', result.Risk_Rating__c);
        Assert.areEqual('L2', result.Review_Level__c);
        Assert.isFalse(result.PEP_Flag__c, 'below 5 crore is not a PEP by deposit');
    }

    @isTest
    static void fiveCroreDepositMakesThePoliticianAPep() {
        ApplicationForm application = ratedApplication('Kapoor', 'ABCPK7777A', null, 'Match', 50000000);
        application.Occupation__c = 'Politician';
        application.Deposit_Band__c = '5 Cr+';
        update application;

        Test.startTest();
        RiskRatingService.rateApplications(new Set<Id>{ application.Id });
        Test.stopTest();

        ApplicationForm result = reload(application.Id);
        Assert.isTrue(result.PEP_Flag__c, '5 crore or more sets PEP automatically');
        Assert.areEqual('Self-Employed', result.Employment_Type__c, 'employment worked out from the occupation');
        Assert.areEqual('Premium', result.Risk_Rating__c);
        Assert.areEqual('L2', result.Review_Level__c);
        Assert.isTrue(result.Risk_Reason__c.contains('PEP set automatically'), result.Risk_Reason__c);
    }

    @isTest
    static void mediaPersonIsAPepEvenInTheLowestBand() {
        // user decision 10 Dec: Politician / Media Person -> PEP whatever the band
        ApplicationForm application = ratedApplication('Menon', 'ABCPM8888A', null, 'Match', 10000000);
        application.Occupation__c = 'Media Person';
        application.Deposit_Band__c = '1 Cr to 3 Cr';
        update application;

        Test.startTest();
        RiskRatingService.rateApplications(new Set<Id>{ application.Id });
        Test.stopTest();

        ApplicationForm result = reload(application.Id);
        Assert.isTrue(result.PEP_Flag__c, 'Media Person is always a PEP');
        Assert.areEqual('L2', result.Review_Level__c, 'a PEP is always reviewed at L2');
        Assert.isTrue(result.Risk_Reason__c.contains('occupation Media Person'), result.Risk_Reason__c);
    }

    @isTest
    static void sameInputsGiveTheSameRating() {
        ApplicationForm first = ratedApplication('One', 'ABCPS0001A', 'Salaried', 'Match', 10000);
        ApplicationForm second = ratedApplication('Two', 'ABCPS0002A', 'Salaried', 'Match', 10000);

        Test.startTest();
        RiskRatingService.rateApplications(new Set<Id>{ first.Id, second.Id });
        Test.stopTest();

        List<ApplicationForm> results = [SELECT Risk_Rating__c, Risk_Points__c, Review_Level__c FROM ApplicationForm WHERE Id IN (:first.Id, :second.Id)];
        Assert.areEqual(results[0].Risk_Rating__c, results[1].Risk_Rating__c);
        Assert.areEqual(results[0].Risk_Points__c, results[1].Risk_Points__c);
        Assert.areEqual(results[0].Review_Level__c, results[1].Review_Level__c);
    }

    @isTest
    static void applicationWithoutKycResultIsNotRated() {
        ApplicationForm application = BD360TestData.createApplication('No', 'Kyc', 'ABCPN4444A', 'Salaried', 10000, 'Draft', null);

        Test.startTest();
        RiskRatingService.rateApplications(new Set<Id>{ application.Id });
        Test.stopTest();

        Assert.isNull([SELECT Risk_Rating__c FROM ApplicationForm WHERE Id = :application.Id].Risk_Rating__c);
    }
}
