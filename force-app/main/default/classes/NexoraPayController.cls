/**
 * NexoraPayController
 * Experience site entry point for the LWC nexoraPayQr (Nexora Pay, plan story PAY-QR).
 * All the real work and every check is in NexoraPayService.
 * Methods are not cacheable: getMyPayInfo can save a new Pay ID, and the others move money.
 */
public with sharing class NexoraPayController {

    /** The customer's own accounts with their QR codes, and their transfer limit. */
    @AuraEnabled
    public static NexoraPayService.MyPayInfo getMyPayInfo() {
        try {
            return NexoraPayService.getMyPayInfo();
        } catch (Exception e) {
            throw friendlyError(e);
        }
    }

    /** Masked receiver details for a scanned or typed Pay ID. */
    @AuraEnabled
    public static NexoraPayService.Payee findPayee(String payId) {
        try {
            return NexoraPayService.findPayee(payId);
        } catch (Exception e) {
            throw friendlyError(e);
        }
    }

    /** Sends money: Debit on my account, Credit on the receiver's account. */
    @AuraEnabled
    public static NexoraPayService.TransferResult sendMoney(Id fromAccountId, String payId,
                                                           Decimal amount, String note) {
        try {
            return NexoraPayService.transfer(fromAccountId, payId, amount, note, PaymentService.CHANNEL_PORTAL);
        } catch (Exception e) {
            throw friendlyError(e);
        }
    }

    /**
     * Our own messages (NexoraPayException, PaymentException) are shown as they are.
     * Anything unexpected gets a safe message; the details go to the debug log only.
     */
    private static AuraHandledException friendlyError(Exception e) {
        String message;
        if (e instanceof NexoraPayService.NexoraPayException || e instanceof PaymentService.PaymentException) {
            message = e.getMessage();
        } else {
            System.debug(LoggingLevel.ERROR, 'Nexora Pay failed: ' + e.getMessage());
            message = 'Something went wrong. No money was sent. Please try again.';
        }
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message); // so tests and the LWC see the text
        return ex;
    }
}
