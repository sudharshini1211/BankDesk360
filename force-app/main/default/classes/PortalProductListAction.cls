/**
 * PortalProductListAction
 * Flow action "Nexora: Account products for the website form" used by the guest screen flow
 * BD360_Open_Account_Guest (Open an Account page, issue #69).
 *
 * Why it exists: a guest visitor cannot see Product2 records (secure guest record access), so the
 * flow's own product lookup came back empty and nobody could choose an account type.
 * PortalApplicationService.getProducts (the one small "without sharing" class) reads the active
 * Nexora account products; this action only hands them to the flow as a list for the dropdown.
 * Only Id and Name go back - nothing else about the products.
 */
public with sharing class PortalProductListAction {

    /** What the flow gets back: the products to show in the "Account type" dropdown. */
    public class Result {
        @InvocableVariable(label='Account products') public List<Product2> products;
    }

    /** Called once by the flow (no inputs needed). */
    @InvocableMethod(label='Nexora: Account products for the website form'
                     description='Active Nexora account products (Id and Name) for the guest application form.')
    public static List<Result> getAccountProducts() {
        Result result = new Result();
        result.products = new List<Product2>();
        for (PortalApplicationService.Product product : PortalApplicationService.getProducts()) {
            // a new in-memory record with only the two fields the dropdown needs
            result.products.add(new Product2(Id = product.id, Name = product.name));
        }
        return new List<Result>{ result };
    }
}
