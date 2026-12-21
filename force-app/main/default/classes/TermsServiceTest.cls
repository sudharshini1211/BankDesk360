/**
 * Tests for the Terms and Conditions (Phase 5B): TermsService and the ApplicationForm validation rule
 * BD360_Terms_Required_To_Submit. Required cases: cannot submit without acceptance; version and timestamp saved.
 */
@isTest
private class TermsServiceTest {

    private static ApplicationForm draft() {
        ApplicationForm application = new ApplicationForm(UsageType = 'DepositOrigination', Status__c = 'Draft',
            Identity_Type__c = 'PAN', Identity_Number__c = 'ABCPT5678A', KYC_Consent_Given__c = true);
        insert application;
        return application;
    }

    @isTest
    static void currentTermsAreReadFromCustomMetadata() {
        TermsService.Terms terms = TermsService.getCurrentTerms();
        Assert.isTrue(String.isNotBlank(terms.version), 'a current version exists');
        Assert.isNotNull(terms.effectiveDate, 'effective date is set');
        Assert.isTrue(terms.text.contains('Nexora Bank'), 'text is the Nexora Bank terms');
        Assert.isTrue(terms.text.contains('not legal advice'), 'text is labelled as demo terms');
    }

    @isTest
    static void missingCurrentVersionGivesAClearError() {
        try {
            TermsService.fromRows(new List<Terms_Version__mdt>());
            Assert.fail('an error was expected');
        } catch (AuraHandledException error) {
            Assert.isTrue(error.getMessage().contains('No current Terms'), 'clear message: ' + error.getMessage());
        }
    }

    @isTest
    static void cannotSubmitWithoutAcceptance() {
        ApplicationForm application = draft();
        application.Status__c = 'Submitted';
        Database.SaveResult result = Database.update(application, false);
        Assert.isFalse(result.isSuccess(), 'submitting without accepting the terms must be blocked');
        Assert.isTrue(result.getErrors()[0].getMessage().contains('Terms and Conditions'), 'clear message');
    }

    @isTest
    static void cannotCreateAsSubmittedWithoutAcceptance() {
        ApplicationForm application = new ApplicationForm(UsageType = 'DepositOrigination', Status__c = 'Submitted',
            Identity_Type__c = 'PAN', Identity_Number__c = 'ABCPT5679A');
        Database.SaveResult result = Database.insert(application, false);
        Assert.isFalse(result.isSuccess(), 'a new Submitted application without acceptance must be blocked');
    }

    @isTest
    static void tickedBoxWithoutVersionIsNotEnough() {
        ApplicationForm application = draft();
        application.Terms_Accepted__c = true;
        application.Status__c = 'Submitted';
        Assert.isFalse(Database.update(application, false).isSuccess(), 'version and time are required too');
    }

    @isTest
    static void acceptanceSavesVersionAndTimestamp() {
        ApplicationForm application = draft();
        Datetime before = System.now().addSeconds(-1);
        TermsService.recordAcceptance(application);
        application.Status__c = 'Submitted';
        update application;

        ApplicationForm saved = [SELECT Status__c, Terms_Accepted__c, Terms_Version__c, Terms_Accepted_On__c
                                 FROM ApplicationForm WHERE Id = :application.Id];
        Assert.areEqual('Submitted', saved.Status__c, 'submitted after acceptance');
        Assert.isTrue(saved.Terms_Accepted__c, 'acceptance saved');
        Assert.areEqual(TermsService.currentTerms().version, saved.Terms_Version__c, 'current version saved');
        Assert.isTrue(saved.Terms_Accepted_On__c >= before, 'acceptance time saved');
    }

    @isTest
    static void draftCanBeEditedBeforeAcceptance() {
        ApplicationForm application = draft();
        application.Expected_Monthly_Deposit__c = 25000;
        update application; // the rule only checks the move to Submitted
        Assert.areEqual(25000, [SELECT Expected_Monthly_Deposit__c FROM ApplicationForm WHERE Id = :application.Id].Expected_Monthly_Deposit__c,
            'a draft is not blocked');
    }
}
