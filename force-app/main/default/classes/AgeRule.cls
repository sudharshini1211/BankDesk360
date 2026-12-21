/**
 * AgeRule
 * Phase 5A (18+ rule): an applicant must be at least the minimum age on the application date.
 * The minimum age lives in BD360_Setting__mdt.Default.Minimum_Age__c (today 18), so it can change without code.
 *
 * The same rule is enforced in three places:
 *   1. Validation rule BD360_Minimum_Age on Applicant (cannot be bypassed, any channel)
 *   2. The officer screen flow BD360_New_Application (friendly message on the date-of-birth field)
 *   3. The portal "Open an Account" form (PortalApplicationService calls this class)
 * All three use the same maths: birth date + (12 x minimum age) months must be on or before the application date.
 */
public with sharing class AgeRule {

    /** Used only when the setting is missing or empty. */
    public static final Integer DEFAULT_MINIMUM_AGE = 18;

    /** Reads the minimum age from the Default BD360 setting. */
    public static Integer minimumAge() {
        BD360_Setting__mdt setting = BD360_Setting__mdt.getInstance('Default');
        if (setting == null || setting.Minimum_Age__c == null) {
            return DEFAULT_MINIMUM_AGE;
        }
        return setting.Minimum_Age__c.intValue();
    }

    /**
     * True when someone born on birthDate is at least the minimum age on onDate.
     * A missing date of birth is never old enough.
     * Example (minimum 18): born 2008-12-02 -> allowed on 2026-12-02, blocked on 2026-12-01.
     */
    public static Boolean isOldEnough(Date birthDate, Date onDate) {
        if (birthDate == null || onDate == null) {
            return false;
        }
        // addMonths (not addYears) matches ADDMONTHS in the validation rule and the flow,
        // so a 29 February birthday is handled the same way everywhere.
        return birthDate.addMonths(12 * minimumAge()) <= onDate;
    }

    /** The message shown to the customer or officer when the check fails. */
    public static String errorMessage() {
        return 'The applicant must be at least ' + minimumAge() + ' years old on the application date, and the date of birth is required.';
    }
}
