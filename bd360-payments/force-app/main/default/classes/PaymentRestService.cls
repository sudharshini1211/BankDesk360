/**
 * PaymentRestService
 * Mobile / React app entry point.
 *
 *   GET  /services/apexrest/bd360/payments   -> my accounts + balances
 *   POST /services/apexrest/bd360/payments   -> make a payment
 *        body: { "financialAccountId": "...", "amount": 500,
 *                "payee": "BESCOM", "note": "Dec bill" }
 *
 * The app logs in as the customer's portal user (OAuth), so
 * PaymentService knows who the customer is.
 * Every POST writes one Integration_Log__c row.
 */
@RestResource(urlMapping='/bd360/payments/*')
global with sharing class PaymentRestService {

    private static final String ENDPOINT = '/services/apexrest/bd360/payments';

    // Shape of the JSON the app sends
    public class PaymentRequest {
        public Id financialAccountId;
        public Decimal amount;
        public String payee;
        public String note;
    }

    @HttpGet
    global static void getAccounts() {
        try {
            sendJson(200, new Map<String, Object>{ 'accounts' => PaymentService.getMyAccounts() });
        } catch (PaymentService.PaymentException e) {
            sendJson(403, new Map<String, Object>{ 'error' => e.getMessage() });
        }
    }

    @HttpPost
    global static void makePayment() {
        String requestBody = RestContext.request.requestBody == null
            ? '' : RestContext.request.requestBody.toString();
        Integer statusCode;
        Map<String, Object> responseMap;
        Savepoint sp = Database.setSavepoint();

        try {
            PaymentRequest req = (PaymentRequest) JSON.deserialize(requestBody, PaymentRequest.class);
            PaymentService.PaymentResult result = PaymentService.makePayment(
                req.financialAccountId, req.amount, req.payee, req.note,
                PaymentService.CHANNEL_MOBILE);

            statusCode = 201;
            responseMap = new Map<String, Object>{
                'status'        => 'SUCCESS',
                'transactionId' => result.transactionId,
                'amount'        => result.amount,
                'newBalance'    => result.newBalance,
                'message'       => result.message
            };
        } catch (PaymentService.PaymentException e) {
            Database.rollback(sp);
            statusCode = 400;
            responseMap = new Map<String, Object>{ 'status' => 'FAILED', 'error' => e.getMessage() };
        } catch (JSONException e) {
            Database.rollback(sp);
            statusCode = 400;
            responseMap = new Map<String, Object>{ 'status' => 'FAILED', 'error' => 'Request body is not valid JSON.' };
        } catch (Exception e) {
            Database.rollback(sp);
            statusCode = 500;
            responseMap = new Map<String, Object>{
                'status' => 'FAILED',
                'error'  => 'Something went wrong. Your account was not charged.'
            };
            System.debug(LoggingLevel.ERROR, 'Payment REST failed: ' + e.getMessage());
        }

        String responseBody = JSON.serialize(responseMap);
        PaymentService.writeLog(ENDPOINT, requestBody, responseBody, statusCode, statusCode == 201);
        sendJson(statusCode, responseMap);
    }

    private static void sendJson(Integer statusCode, Object body) {
        RestResponse res = RestContext.response;
        res.statusCode = statusCode;
        res.addHeader('Content-Type', 'application/json');
        res.responseBody = Blob.valueOf(JSON.serialize(body));
    }
}
