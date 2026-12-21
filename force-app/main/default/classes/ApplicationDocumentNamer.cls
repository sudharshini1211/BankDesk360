/**
 * ApplicationDocumentNamer
 * Flow action "Nexora: Name uploaded KYC documents" used by the officer screen flow BD360_New_Application.
 * Plan story SITE-REBUILD (8 Dec 2026): the officer flow now asks for the PAN card and the Aadhaar card in two
 * separate upload boxes, the same as the website form.
 *
 * Why: the KYC check (TruIdDocumentFinder) finds documents by the word PAN / Aadhaar in the file title
 * (assumption A17). A file uploaded by an officer keeps its own name (for example "IMG_2041.jpg"), so this
 * action puts "PAN card - " or "Aadhaar card - " in front of the title. A title that already starts with the
 * right word is left alone.
 */
public with sharing class ApplicationDocumentNamer {

    public class Request {
        @InvocableVariable(label='Document type (PAN or Aadhaar)' required=true) public String documentType;
        @InvocableVariable(label='Uploaded file Ids (contentDocIds)') public List<String> contentDocumentIds;
    }

    @InvocableMethod(label='Nexora: Name uploaded KYC documents'
        description='Puts "PAN card - " or "Aadhaar card - " in front of uploaded file titles so the KYC check can find them.'
        category='BankDesk360')
    public static void nameDocuments(List<Request> requests) {
        // 1. Which prefix each file gets
        Map<Id, String> prefixByDocument = new Map<Id, String>();
        for (Request request : requests) {
            String prefix = prefixFor(request.documentType);
            if (prefix == null || request.contentDocumentIds == null) {
                continue;
            }
            for (String documentId : request.contentDocumentIds) {
                if (String.isNotBlank(documentId)) {
                    prefixByDocument.put(Id.valueOf(documentId), prefix);
                }
            }
        }
        if (prefixByDocument.isEmpty()) {
            return;
        }

        // 2. Rename the files that do not have the word yet
        List<ContentDocument> changed = new List<ContentDocument>();
        for (ContentDocument document : [SELECT Id, Title FROM ContentDocument WHERE Id IN :prefixByDocument.keySet()]) {
            String newTitle = titleWithPrefix(document.Title, prefixByDocument.get(document.Id));
            if (newTitle != document.Title) {
                document.Title = newTitle;
                changed.add(document);
            }
        }
        update changed;
    }

    /** "PAN" → "PAN card", "Aadhaar" → "Aadhaar card", anything else → null (ignored). */
    @TestVisible
    private static String prefixFor(String documentType) {
        if (documentType == 'PAN') {
            return 'PAN card';
        }
        if (documentType == 'Aadhaar') {
            return 'Aadhaar card';
        }
        return null;
    }

    /** "IMG_2041" → "PAN card - IMG_2041"; "PAN card - x" stays the same. Titles are at most 255 characters. */
    @TestVisible
    private static String titleWithPrefix(String title, String prefix) {
        String current = title == null ? '' : title;
        if (current.toUpperCase().startsWith(prefix.substringBefore(' ').toUpperCase())) {
            return current;
        }
        return (prefix + ' - ' + current).left(255);
    }
}
