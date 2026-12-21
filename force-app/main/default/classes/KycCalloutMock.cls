/**
 * KycCalloutMock
 * Fake HTTP response for tests. Apex tests are not allowed to make real callouts,
 * so Test.setMock(HttpCalloutMock.class, new KycCalloutMock(...)) makes Salesforce
 * return this response instead.
 */
@isTest
public class KycCalloutMock implements HttpCalloutMock {
    private Integer statusCode;
    private String body;

    public KycCalloutMock(Integer statusCode, String body) {
        this.statusCode = statusCode;
        this.body = body;
    }

    public HttpResponse respond(HttpRequest request) {
        HttpResponse response = new HttpResponse();
        response.setStatusCode(statusCode);
        response.setHeader('Content-Type', 'application/json');
        response.setBody(body);
        return response;
    }
}
