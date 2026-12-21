/**
 * Tests for the MockKycService REST endpoint.
 */
@isTest
private class MockKycServiceTest {

    private static void callVerify(String identityNumber) {
        RestRequest request = new RestRequest();
        request.requestURI = '/services/apexrest/bd360/kyc/verify';
        request.httpMethod = 'POST';
        request.requestBody = Blob.valueOf('{"identityNumber":"' + identityNumber + '"}');
        RestContext.request = request;
        RestContext.response = new RestResponse();
        MockKycService.verify();
    }

    @isTest
    static void returnsPepMatch() {
        callVerify('ABCPA5678P');
        System.assertEquals(200, RestContext.response.statusCode);
        KycService.KycResponse answer = (KycService.KycResponse) JSON.deserialize(RestContext.response.responseBody.toString(), KycService.KycResponse.class);
        System.assertEquals('Match', answer.result);
        System.assertEquals(true, answer.pepFlag);
    }

    @isTest
    static void returnsServiceUnavailableForOutage() {
        callVerify('ABCPA5678F');
        System.assertEquals(503, RestContext.response.statusCode);
    }

    @isTest
    static void returnsBadRequestForInvalidJson() {
        RestRequest request = new RestRequest();
        request.requestBody = Blob.valueOf('not json');
        RestContext.request = request;
        RestContext.response = new RestResponse();
        MockKycService.verify();
        System.assertEquals(400, RestContext.response.statusCode);
    }
}
