/** Tests for ApplicationDocumentNamer (officer flow: two upload boxes, files named for the KYC check). */
@IsTest
private class ApplicationDocumentNamerTest {

    private static Id uploadFile(String title) {
        ContentVersion version = new ContentVersion(Title = title, PathOnClient = title + '.jpg', VersionData = Blob.valueOf('synthetic'));
        insert version;
        return [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :version.Id].ContentDocumentId;
    }

    private static ApplicationDocumentNamer.Request request(String type, List<String> ids) {
        ApplicationDocumentNamer.Request request = new ApplicationDocumentNamer.Request();
        request.documentType = type;
        request.contentDocumentIds = ids;
        return request;
    }

    @IsTest
    static void filesGetThePanAndAadhaarPrefix() {
        Id panFile = uploadFile('IMG_2041');
        Id aadhaarFile = uploadFile('scan-front');
        Id alreadyNamed = uploadFile('pan card front');

        Test.startTest();
        ApplicationDocumentNamer.nameDocuments(new List<ApplicationDocumentNamer.Request>{
            request('PAN', new List<String>{ panFile, alreadyNamed }),
            request('Aadhaar', new List<String>{ aadhaarFile })
        });
        Test.stopTest();

        Map<Id, ContentDocument> documents = new Map<Id, ContentDocument>([SELECT Title FROM ContentDocument]);
        Assert.areEqual('PAN card - IMG_2041', documents.get(panFile).Title, 'PAN prefix added');
        Assert.areEqual('Aadhaar card - scan-front', documents.get(aadhaarFile).Title, 'Aadhaar prefix added');
        Assert.areEqual('pan card front', documents.get(alreadyNamed).Title, 'a title that already says PAN is kept');
    }

    @IsTest
    static void unknownTypesAndEmptyListsAreIgnored() {
        Id file = uploadFile('passport');
        ApplicationDocumentNamer.nameDocuments(new List<ApplicationDocumentNamer.Request>{
            request('Passport', new List<String>{ file }),
            request('PAN', null),
            request('Aadhaar', new List<String>{ '' })
        });
        Assert.areEqual('passport', [SELECT Title FROM ContentDocument WHERE Id = :file].Title, 'nothing renamed');
        Assert.isNull(ApplicationDocumentNamer.prefixFor(null), 'blank type ignored');
        Assert.areEqual('Aadhaar card - ', ApplicationDocumentNamer.titleWithPrefix(null, 'Aadhaar card'), 'blank title handled');
        Assert.areEqual(255, ApplicationDocumentNamer.titleWithPrefix('x'.repeat(300), 'PAN card').length(), 'title limit kept');
    }
}
