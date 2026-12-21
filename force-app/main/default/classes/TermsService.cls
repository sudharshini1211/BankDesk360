/**
 * TermsService
 * Phase 5B (Terms and Conditions): reads the current version of the Nexora Bank (fictional) demo terms from
 * Terms_Version__mdt and records which version an applicant accepted and when.
 *
 * Used by:
 *   - LWC bd360Terms (shows the text on the officer screen flow and, in Phase 3, on the public portal page)
 *   - PortalApplicationService (Phase 3) via recordAcceptance()
 * The officer screen flow BD360_New_Application stamps the same three fields itself.
 * Validation rule BD360_Terms_Required_To_Submit blocks Status = Submitted without acceptance.
 */
public with sharing class TermsService {

    /** What the screen needs to show: version, date and the full text. */
    public class Terms {
        @AuraEnabled public String version;
        @AuraEnabled public Date effectiveDate;
        @AuraEnabled public String text;
    }

    /** For the LWC: the current terms (cached in the browser because the text rarely changes). */
    @AuraEnabled(cacheable=true)
    public static Terms getCurrentTerms() {
        return currentTerms();
    }

    /** The newest version marked Is Current. */
    public static Terms currentTerms() {
        return fromRows([
            SELECT Version__c, Effective_Date__c, Terms_Text__c
            FROM Terms_Version__mdt
            WHERE Is_Current__c = true
            ORDER BY Effective_Date__c DESC
            LIMIT 1
        ]);
    }

    /**
     * Turns the query result into the Terms wrapper. No row -> a clear error.
     * AuraHandledException (with setMessage) so the LWC shows this exact text.
     */
    @TestVisible
    private static Terms fromRows(List<Terms_Version__mdt> rows) {
        if (rows.isEmpty()) {
            String message = 'No current Terms and Conditions version is set up (Terms_Version__mdt, Is Current = true).';
            AuraHandledException error = new AuraHandledException(message);
            error.setMessage(message);
            throw error;
        }
        Terms terms = new Terms();
        terms.version = rows[0].Version__c;
        terms.effectiveDate = rows[0].Effective_Date__c;
        terms.text = rows[0].Terms_Text__c;
        return terms;
    }

    /** Marks the application as accepted with the current version and the time now (the caller saves it). */
    public static void recordAcceptance(ApplicationForm application) {
        application.Terms_Accepted__c = true;
        application.Terms_Version__c = currentTerms().version;
        application.Terms_Accepted_On__c = System.now();
    }

}
