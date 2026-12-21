/**
 * Tests for OccupationRule (10 Dec) and IndiaPlaces (generated State -> City lists).
 */
@isTest
private class OccupationRuleTest {

    @isTest
    static void politiciansAndMediaChooseABand() {
        Assert.isTrue(OccupationRule.needsDepositBand('Politician'));
        Assert.isTrue(OccupationRule.needsDepositBand('Media Person'));
        Assert.isFalse(OccupationRule.needsDepositBand('Student'));
        Assert.isFalse(OccupationRule.needsDepositBand(null));
    }

    @isTest
    static void bandGivesTheLowerEnd() {
        Assert.areEqual(10000000, OccupationRule.depositForBand('1 Cr to 3 Cr'));
        Assert.areEqual(30000000, OccupationRule.depositForBand('3 Cr to 5 Cr'));
        Assert.areEqual(50000000, OccupationRule.depositForBand('5 Cr+'));
        Assert.isNull(OccupationRule.depositForBand('10 Cr'));
        Assert.isNull(OccupationRule.depositForBand(null));
    }

    @isTest
    static void fiveCroreOrMoreIsAPep() {
        Assert.isTrue(OccupationRule.isPepByDeposit(50000000));
        Assert.isTrue(OccupationRule.isPepByDeposit(70000000));
        Assert.isFalse(OccupationRule.isPepByDeposit(49999999.99));
        Assert.isFalse(OccupationRule.isPepByDeposit(null));
    }

    @isTest
    static void politiciansAndMediaPersonsAreAlwaysPeps() {
        Assert.isTrue(OccupationRule.isPepByOccupation('Politician'));
        Assert.isTrue(OccupationRule.isPepByOccupation('Media Person'));
        Assert.isFalse(OccupationRule.isPepByOccupation('Professional'));
        Assert.isFalse(OccupationRule.isPepByOccupation(null));
    }

    @isTest
    static void employmentFromOccupation() {
        Assert.areEqual('Salaried', OccupationRule.employmentFor('Private Sector Employee'));
        Assert.areEqual('Salaried', OccupationRule.employmentFor('Government Employee'));
        Assert.areEqual('Self-Employed', OccupationRule.employmentFor('Business Owner'));
        Assert.areEqual('Self-Employed', OccupationRule.employmentFor('Politician'));
        Assert.areEqual('Unknown', OccupationRule.employmentFor('Student'));
        Assert.areEqual('Unknown', OccupationRule.employmentFor(null));
    }

    @isTest
    static void cityMustBelongToTheState() {
        Assert.isTrue(IndiaPlaces.isValid('Karnataka', 'Bengaluru'));
        Assert.isTrue(IndiaPlaces.isValid('Tamil Nadu', 'Chennai'));
        Assert.isFalse(IndiaPlaces.isValid('Karnataka', 'Chennai'), 'city of another state');
        Assert.isFalse(IndiaPlaces.isValid('Atlantis', 'Bengaluru'), 'unknown state');
        Assert.isFalse(IndiaPlaces.isValid(null, 'Bengaluru'));
        Assert.isFalse(IndiaPlaces.isValid('Karnataka', null));
        Assert.areEqual(36, IndiaPlaces.CITIES_BY_STATE.size(), '28 states + 8 union territories');
    }
}
