/**
 * NexoraPayRestService
 * Nexora Pay mobile app entry point (plan story PAY-QR). The app logs in as the customer's
 * portal user (OAuth), so NexoraPayService knows who the customer is.
 *
 *   GET  /services/apexrest/bd360/nexorapay                -> my accounts, QR texts, transfer limit
 *   GET  /services/apexrest/bd360/nexorapay?payId=NXPAY-.. -> masked receiver for a scanned QR
 *   POST /services/apexrest/bd360/nexorapay                -> send money
 *        body: { "fromAccountId": "...", "payId": "NXPAY-7F3K9Q2M", "amount": 500, "note": "Lunch" }
 *
 * Every POST writes one Integration_Log__c row (Service "Nexora Pay").
 */
@RestResource(urlMapping='/bd360/nexorapay/*')
global with sharing class NexoraPayRestService {

    private static final String ENDPOINT = '/services/apexrest/bd360/nexorapay';

    // Shape of the JSON the app sends
    public class TransferRequest {
        public Id fromAccountId;
        public String payId;
        public Decimal amount;
        public String note;
    }

    @HttpGet
    global static void getInfo() {
        String payId = RestContext.request.params.get('payId');
        try {
            if (String.isNotBlank(payId)) {
                sendJson(200, new Map<String, Object>{ 'payee' => NexoraPayService.findPayee(payId) });
            } else {
                sendJson(200, NexoraPayService.getMyPayInfo());
            }
        } catch (NexoraPayService.NexoraPayException e) {
            sendJson(404, new Map<String, Object>{ 'error' => e.getMessage() });
        } catch (PaymentService.PaymentException e) {
            sendJson(403, new Map<String, Object>{ 'error' => e.getMessage() });
        }
    }

    @HttpPost
    global static void sendMoney() {
        String requestBody = RestContext.request.requestBody == null
            ? '' : RestContext.request.requestBody.toString();
        Integer statusCode;
        Map<String, Object> responseMap;

        try {
            TransferRequest req = (TransferRequest) JSON.deserialize(requestBody, TransferRequest.class);
            NexoraPayService.TransferResult result = NexoraPayService.transfer(
                req.fromAccountId, req.payId, req.amount, req.note, PaymentService.CHANNEL_MOBILE);
            statusCode = 201;
            responseMap = new Map<String, Object>{
                'status'             => 'SUCCESS',
                'reference'          => result.reference,
                'transactionId'      => result.debitTransactionId,
                'amount'             => result.amount,
                'newBalance'         => result.newBalance,
                'payeeName'          => result.payeeName,
                'payeeMaskedNumber'  => result.payeeMaskedNumber,
                'message'            => result.message
            };
        } catch (NexoraPayService.NexoraPayException e) {
            statusCode = 400;
            responseMap = new Map<String, Object>{ 'status' => 'FAILED', 'error' => e.getMessage() };
        } catch (PaymentService.PaymentException e) {
            statusCode = 403;
            responseMap = new Map<String, Object>{ 'status' => 'FAILED', 'error' => e.getMessage() };
        } catch (JSONException e) {
            statusCode = 400;
            responseMap = new Map<String, Object>{ 'status' => 'FAILED', 'error' => 'Request body is not valid JSON.' };
        } catch (Exception e) {
            // NexoraPayService has already rolled back both transactions
            statusCode = 500;
            responseMap = new Map<String, Object>{
                'status' => 'FAILED',
                'error'  => 'Something went wrong. No money was sent.'
            };
            System.debug(LoggingLevel.ERROR, 'Nexora Pay REST failed: ' + e.getMessage());
        }

        String responseBody = JSON.serialize(responseMap);
        NexoraPayService.writeLog(ENDPOINT, requestBody, responseBody, statusCode, statusCode == 201);
        sendJson(statusCode, responseMap);
    }

    private static void sendJson(Integer statusCode, Object body) {
        RestResponse res = RestContext.response;
        res.statusCode = statusCode;
        res.addHeader('Content-Type', 'application/json');
        res.responseBody = Blob.valueOf(JSON.serialize(body));
    }
}
