/**
 * MockKycService
 * Jira: BBB-19 (the "mock KYC service" from the plan)
 *
 * A tiny Apex REST endpoint that pretends to be a KYC provider.
 * Deploy it to a SECOND org (or any org you can reach with a Named Credential),
 * point the "BD360_KYC" Named Credential at that org, and switch off the simulator
 * setting. It uses exactly the same rules as KycService.simulate().
 *
 * URL: /services/apexrest/bd360/kyc/verify   (POST, JSON body with identityNumber)
 */
@RestResource(urlMapping='/bd360/kyc/verify')
global with sharing class MockKycService {

    @HttpPost
    global static void verify() {
        RestResponse response = RestContext.response;
        response.addHeader('Content-Type', 'application/json');
        try {
            Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(RestContext.request.requestBody.toString());
            String identityNumber = (String) body.get('identityNumber');
            KycService.KycResponse answer = KycService.simulate(identityNumber);
            response.statusCode = 200;
            response.responseBody = Blob.valueOf(JSON.serialize(answer));
        } catch (CalloutException outage) {
            // Identity numbers ending in F simulate the provider being down
            response.statusCode = 503;
            response.responseBody = Blob.valueOf('{"error":"KYC service unavailable"}');
        } catch (Exception badRequest) {
            response.statusCode = 400;
            response.responseBody = Blob.valueOf('{"error":"Invalid request"}');
        }
    }
}
