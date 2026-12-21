/**
 * Tests for the 18+ rule (Phase 5A): AgeRule (used by the portal form) and the Applicant
 * validation rule BD360_Minimum_Age (used by every channel, including the officer screen flow).
 * Required cases: 17 years 364 days -> blocked; exactly 18 today -> allowed; missing date of birth -> blocked.
 */
@isTest
private class AgeRuleTest {

    // ---------- AgeRule (Apex check) ----------

    @isTest
    static void seventeenYears364DaysIsBlocked() {
        Date today = Date.today();
        Date birthDate = today.addYears(-18).addDays(1); // turns 18 tomorrow
        Assert.isFalse(AgeRule.isOldEnough(birthDate, today), 'one day short of 18 must be blocked');
    }

    @isTest
    static void exactly18TodayIsAllowed() {
        Date today = Date.today();
        Assert.isTrue(AgeRule.isOldEnough(today.addYears(-18), today), '18th birthday today must be allowed');
        Assert.isTrue(AgeRule.isOldEnough(today.addYears(-40), today), 'an older applicant is allowed');
    }

    @isTest
    static void missingDateOfBirthIsBlocked() {
        Assert.isFalse(AgeRule.isOldEnough(null, Date.today()), 'missing date of birth must be blocked');
        Assert.isFalse(AgeRule.isOldEnough(Date.newInstance(1990, 1, 1), null), 'missing application date must be blocked');
    }

    @isTest
    static void minimumAgeComesFromTheSetting() {
        Assert.areEqual(18, AgeRule.minimumAge(), 'BD360_Setting Default holds Minimum_Age__c = 18');
        Assert.isTrue(AgeRule.errorMessage().contains('18 years'), 'message names the minimum age');
    }

    @isTest
    static void leapDayBirthdayUsesTheSameMathsAsTheValidationRule() {
        // Born 29 Feb 2008: ADDMONTHS gives 28 Feb 2026, so the applicant is 18 on 28 Feb 2026
        Assert.isTrue(AgeRule.isOldEnough(Date.newInstance(2008, 2, 29), Date.newInstance(2026, 2, 28)), 'leap day: 18 on 28 Feb');
        Assert.isFalse(AgeRule.isOldEnough(Date.newInstance(2008, 2, 29), Date.newInstance(2026, 2, 27)), 'leap day: not yet 18 on 27 Feb');
    }

    // ---------- Validation rule on Applicant (cannot be bypassed) ----------

    private static Id draftApplicationId() {
        ApplicationForm application = new ApplicationForm(UsageType = 'DepositOrigination', Status__c = 'Draft',
            Identity_Type__c = 'PAN', Identity_Number__c = 'ABCPA1234A');
        insert application;
        return application.Id;
    }

    /** Tries to insert an applicant and returns the error message, or null when it was saved. */
    private static String tryInsert(Date birthDate) {
        try {
            insert new Applicant(ApplicationFormId = draftApplicationId(), FirstName = 'Test', LastName = 'Applicant',
                Email = 'test.applicant@nexorabank.example', BirthDate = birthDate);
            return null;
        } catch (DmlException error) {
            return error.getMessage();
        }
    }

    @isTest
    static void validationRuleBlocks17Years364Days() {
        String error = tryInsert(Date.today().addYears(-18).addDays(1));
        Assert.isNotNull(error, 'under-18 applicant must not be saved');
        Assert.isTrue(error.contains('at least 18'), 'friendly message: ' + error);
    }

    @isTest
    static void validationRuleAllowsExactly18() {
        Assert.isNull(tryInsert(Date.today().addYears(-18)), 'applicant turning 18 today is saved');
    }

    @isTest
    static void validationRuleBlocksMissingDateOfBirth() {
        Assert.isNotNull(tryInsert(null), 'applicant without a date of birth must not be saved');
    }

    @isTest
    static void validationRuleBlocksChangingTheBirthDateToUnder18() {
        Applicant person = new Applicant(ApplicationFormId = draftApplicationId(), FirstName = 'Test', LastName = 'Adult',
            BirthDate = Date.newInstance(1990, 5, 1));
        insert person;
        person.BirthDate = Date.today().addYears(-10);
        Database.SaveResult result = Database.update(person, false);
        Assert.isFalse(result.isSuccess(), 'editing the date of birth to a child must be blocked');
    }
}
