/**
 * Tests for PortalProductListAction (issue #69): the guest form gets the active Nexora account
 * products, and only those (inactive products and products without an account type are left out).
 */
@isTest
private class PortalProductListActionTest {

    @TestSetup
    static void makeData() {
        insert new List<Product2>{
            new Product2(Name = 'Test Savings', IsActive = true, Account_Type__c = 'Savings'),
            new Product2(Name = 'Test Old Account', IsActive = false, Account_Type__c = 'Current'),
            new Product2(Name = 'Test Loan', IsActive = true)
        };
    }

    @isTest
    static void returnsOnlyActiveAccountProducts() {
        Test.startTest();
        List<PortalProductListAction.Result> results = PortalProductListAction.getAccountProducts();
        Test.stopTest();

        Assert.areEqual(1, results.size(), 'The flow always gets exactly one result');
        Set<String> names = new Set<String>();
        for (Product2 product : results[0].products) {
            names.add(product.Name);
            Assert.isNotNull(product.Id, 'Each product needs its Id as the dropdown value');
        }
        Assert.isTrue(names.contains('Test Savings'), 'Active account product is listed');
        Assert.isFalse(names.contains('Test Old Account'), 'Inactive product is not listed');
        Assert.isFalse(names.contains('Test Loan'), 'Product without an account type is not listed');
    }

    @isTest
    static void guestVisitorAlsoGetsTheProducts() {
        // The real reason for this action: a site guest user cannot query Product2 itself
        List<User> guests = [SELECT Id FROM User WHERE UserType = 'Guest' AND IsActive = true
                             AND Profile.Name = 'Nexora Bank Profile' LIMIT 1];
        if (guests.isEmpty()) {
            return; // the site's guest user only exists in the org where the site is set up
        }
        List<PortalProductListAction.Result> results;
        System.runAs(guests[0]) {
            results = PortalProductListAction.getAccountProducts();
        }
        Set<String> names = new Set<String>();
        for (Product2 product : results[0].products) {
            names.add(product.Name);
        }
        Assert.isTrue(names.contains('Test Savings'), 'Guest gets the active account product');
    }
}
