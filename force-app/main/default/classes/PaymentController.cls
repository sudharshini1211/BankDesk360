/**
 * PaymentController
 * Experience site entry point for the bd360MakePayment LWC.
 * All the real work is in PaymentService.
 */
public with sharing class PaymentController {

    @AuraEnabled(cacheable=true)
    public static List<PaymentService.AccountOption> getMyAccounts() {
        try {
            return PaymentService.getMyAccounts();
        } catch (PaymentService.PaymentException e) {
            throw friendlyError(e.getMessage());
        }
    }

    @AuraEnabled
    public static PaymentService.PaymentResult makePayment(Id financialAccountId, Decimal amount,
                                                          String payee, String note) {
        try {
            return PaymentService.makePayment(financialAccountId, amount, payee, note,
                                              PaymentService.CHANNEL_PORTAL);
        } catch (PaymentService.PaymentException e) {
            throw friendlyError(e.getMessage());
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Payment failed: ' + e.getMessage());
            throw friendlyError('Something went wrong. Your account was not charged. Please try again.');
        }
    }

    // AuraHandledException needs setMessage so tests (and the LWC) see the text
    private static AuraHandledException friendlyError(String message) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        return ex;
    }
}
