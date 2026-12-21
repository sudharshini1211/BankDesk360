/**
 * Tests for the two flow actions of the website application (BD360_Open_Account_Guest):
 * PortalApplicationStartAction and PortalApplicationSubmitAction. Runs as the Nexora Bank site guest user.
 * Synthetic data only.
 */
@IsTest
private class PortalApplicationActionsTest {

    private static User guest() {
        return [SELECT Id FROM User WHERE UserType = 'Guest' AND IsActive = true AND Profile.Name = 'Nexora Bank Profile' LIMIT 1];
    }

    private static PortalApplicationStartAction.Request form(Id productId) {
        PortalApplicationStartAction.Request request = new PortalApplicationStartAction.Request();
        request.productId = productId;
        request.firstName = 'Kiran';
        request.lastName = 'Website';
        request.birthDate = Date.newInstance(1992, 3, 14);
        request.gender = 'Male';
        request.email = 'kiran.website@nexorabank.example';
        request.phone = '+91 98450 12345';
        request.street = '7 Synthetic Road';
        request.city = 'Chennai';
        request.state = 'Tamil Nadu';
        request.postalCode = '600001';
        request.employmentType = 'Self-Employed';
        request.panNumber = 'ABCKW1234Q';
        request.aadhaarNumber = '3456 7890 1234';
        request.termsAndKycAccepted = true;
        return request;
    }

    private static String base64(String text) {
        return EncodingUtil.base64Encode(Blob.valueOf(text));
    }

    @IsTest
    static void guestStartsUploadsAndSubmits() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        PortalApplicationStartAction.Result started;
        PortalApplicationSubmitAction.Result submitted;
        Test.startTest();
        System.runAs(guest()) {
            started = PortalApplicationStartAction.start(new List<PortalApplicationStartAction.Request>{ form(savings.Id) })[0];
            Assert.isTrue(started.isSuccess, 'Start failed: ' + started.errorMessage);
            PortalApplicationService.uploadDocument(started.applicationId, started.uploadToken, 'PAN', 'pan.png', base64('pan'));
            PortalApplicationService.uploadDocument(started.applicationId, started.uploadToken, 'Aadhaar', 'aadhaar.jpg', base64('a'));

            PortalApplicationSubmitAction.Request request = new PortalApplicationSubmitAction.Request();
            request.applicationId = started.applicationId;
            request.uploadToken = started.uploadToken;
            request.declarationAccepted = true;
            submitted = PortalApplicationSubmitAction.submit(new List<PortalApplicationSubmitAction.Request>{ request })[0];
        }
        Test.stopTest();
        Assert.isTrue(submitted.isSuccess, 'Submit failed: ' + submitted.errorMessage);
        ApplicationForm saved = [SELECT Name, Gender__c, Expected_Monthly_Deposit__c, Address_State__c FROM ApplicationForm WHERE Id = :started.applicationId];
        Assert.areEqual(saved.Name, submitted.reference, 'reference returned to the flow');
        Assert.areEqual(saved.Name, started.reference, 'same reference at start');
        Assert.areEqual('Male', saved.Gender__c, 'gender saved');
        Assert.areEqual(0, saved.Expected_Monthly_Deposit__c, 'missing amount counts as 0');
        Assert.areEqual('Tamil Nadu', saved.Address_State__c, 'address saved');
    }

    @IsTest
    static void startErrorsComeBackAsText() {
        PortalApplicationStartAction.Request noProduct = form(null);
        noProduct.productId = 'not-an-id';
        PortalApplicationStartAction.Result result = PortalApplicationStartAction.start(
            new List<PortalApplicationStartAction.Request>{ noProduct })[0];
        Assert.isFalse(result.isSuccess, 'blank product must fail');
        Assert.isTrue(result.errorMessage.contains('account type'), result.errorMessage);
        Assert.isNull(result.applicationId, 'no application created');
        Assert.isNull(PortalApplicationStartAction.toId('  '), 'blank text is no Id');
    }

    @IsTest
    static void submitErrorsComeBackAsText() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        PortalApplicationStartAction.Result started = PortalApplicationStartAction.start(
            new List<PortalApplicationStartAction.Request>{ form(savings.Id) })[0];

        PortalApplicationSubmitAction.Request noDeclaration = new PortalApplicationSubmitAction.Request();
        noDeclaration.applicationId = started.applicationId;
        noDeclaration.uploadToken = started.uploadToken;
        noDeclaration.declarationAccepted = false;

        PortalApplicationSubmitAction.Request noFiles = new PortalApplicationSubmitAction.Request();
        noFiles.applicationId = started.applicationId;
        noFiles.uploadToken = started.uploadToken;
        noFiles.declarationAccepted = true;

        PortalApplicationSubmitAction.Request badId = new PortalApplicationSubmitAction.Request();
        badId.applicationId = 'garbage';
        badId.uploadToken = 'x';
        badId.declarationAccepted = true;

        List<PortalApplicationSubmitAction.Result> results = PortalApplicationSubmitAction.submit(
            new List<PortalApplicationSubmitAction.Request>{ noDeclaration, noFiles, badId });
        Assert.isTrue(results[0].errorMessage.contains('true and complete'), results[0].errorMessage);
        Assert.isTrue(results[1].errorMessage.contains('PAN card and your Aadhaar card'), results[1].errorMessage);
        Assert.isTrue(results[2].errorMessage.contains('session has ended'), results[2].errorMessage);
        Assert.isFalse(results[0].isSuccess || results[1].isSuccess || results[2].isSuccess, 'all failed');
    }
}
