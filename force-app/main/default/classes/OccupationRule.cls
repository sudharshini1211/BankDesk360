/**
 * OccupationRule
 * User decision (10 Dec):
 *   - The application asks for an Occupation (picklist ApplicationForm.Occupation__c).
 *   - Politicians and Media Persons choose the opening deposit as a band: 1 Cr to 3 Cr, 3 Cr to 5 Cr, 5 Cr+.
 *     The opening deposit saved is the lower end of the band.
 *   - An opening deposit of 5 crore or more makes the applicant a PEP automatically (PEP_Flag__c = true).
 *   - User decision (10 Dec, later): every Politician and Media Person is a PEP automatically, whatever the band.
 *   - Employment Type (used by the risk points) is worked out from the occupation.
 * Small helpers only, used by PortalApplicationService (website), the officer flow (through RiskRatingService)
 * and RiskRatingService.
 */
public with sharing class OccupationRule {

    /** Occupations that enter the opening deposit as a band. */
    public static final Set<String> BAND_OCCUPATIONS = new Set<String>{ 'Politician', 'Media Person' };

    /** 5 crore rupees: from this opening deposit the applicant is a PEP. */
    public static final Decimal PEP_DEPOSIT = 50000000;

    /** Lower end of each deposit band, in rupees. */
    public static final Map<String, Decimal> DEPOSIT_BY_BAND = new Map<String, Decimal>{
        '1 Cr to 3 Cr' => 10000000,
        '3 Cr to 5 Cr' => 30000000,
        '5 Cr+' => 50000000
    };

    /** True when this occupation must choose a deposit band instead of typing an amount. */
    public static Boolean needsDepositBand(String occupation) {
        return occupation != null && BAND_OCCUPATIONS.contains(occupation);
    }

    /** Opening deposit for a band (lower end); null for an unknown band. */
    public static Decimal depositForBand(String band) {
        return band == null ? null : DEPOSIT_BY_BAND.get(band);
    }

    /** True when the opening deposit is 5 crore or more. */
    public static Boolean isPepByDeposit(Decimal openingDeposit) {
        return openingDeposit != null && openingDeposit >= PEP_DEPOSIT;
    }

    /** True for occupations that always make the applicant a PEP (Politician, Media Person). */
    public static Boolean isPepByOccupation(String occupation) {
        return needsDepositBand(occupation);
    }

    /** Employment Type for the risk points: Salaried, Self-Employed or Unknown. */
    public static String employmentFor(String occupation) {
        if (occupation == 'Private Sector Employee' || occupation == 'Government Employee') {
            return 'Salaried';
        }
        if (occupation == 'Business Owner' || occupation == 'Professional' || occupation == 'Farmer'
            || occupation == 'Politician' || occupation == 'Media Person') {
            return 'Self-Employed';
        }
        return 'Unknown'; // Student, Homemaker, Retired, Other or empty
    }
}
