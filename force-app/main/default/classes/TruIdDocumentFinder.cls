/**
 * TruIdDocumentFinder
 * Story: KYC via TruID OCR (plan story, not in Jira)
 *
 * What it does:
 *   Finds the PAN card file and the Aadhaar card file uploaded on one ApplicationForm.
 *   Files are linked to a record through ContentDocumentLink; each file can have several
 *   versions (ContentVersion) and we always take the latest one.
 *
 * How a file is recognised (documented assumption):
 *   By its title. A title containing the word "PAN" (or "PANCARD") is the PAN card;
 *   a title containing "Aadhaar" / "Aadhar" is the Aadhaar card. Example titles:
 *   "PAN card", "Aadhaar front", "priya_pan.jpg". If two files match, the newest wins.
 *
 * Note: the file body (VersionData) is NOT read here - TruIdOcrClient reads it just before
 * the callout, one file at a time, to keep memory (heap) use low.
 */
public inherited sharing class TruIdDocumentFinder {

    public static final String PAN = 'PAN';
    public static final String AADHAAR = 'Aadhaar';

    /**
     * Returns document type ('PAN' / 'Aadhaar') -> latest ContentVersion (without the file body).
     * A type is missing from the map when no matching file was uploaded.
     */
    public static Map<String, ContentVersion> findDocuments(Id applicationId) {
        Map<String, ContentVersion> documents = new Map<String, ContentVersion>();
        if (applicationId == null) {
            return documents;
        }

        // 1. Which files are attached to this application?
        Set<Id> documentIds = new Set<Id>();
        for (ContentDocumentLink link : [
            SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :applicationId
        ]) {
            documentIds.add(link.ContentDocumentId);
        }
        if (documentIds.isEmpty()) {
            return documents;
        }

        // 2. Latest version of each file, newest first (so the first match per type wins)
        for (ContentVersion version : [
            SELECT Id, Title, FileExtension, ContentSize, ContentDocumentId, CreatedDate
            FROM ContentVersion
            WHERE ContentDocumentId IN :documentIds AND IsLatest = true
            ORDER BY CreatedDate DESC
        ]) {
            String documentType = documentTypeOf(version.Title);
            if (documentType != null && !documents.containsKey(documentType)) {
                documents.put(documentType, version);
            }
        }
        return documents;
    }

    /**
     * Works out the document type from a file title. Returns null when the title is neither.
     * The title is split into words so that e.g. "Company letter" is NOT taken as a PAN card.
     */
    public static String documentTypeOf(String title) {
        if (String.isBlank(title)) {
            return null;
        }
        for (String word : title.toUpperCase().split('[^A-Z0-9]+')) {
            if (word.startsWith('AADHA')) {          // AADHAAR, AADHAR, AADHAARCARD
                return AADHAAR;
            }
            if (word == 'PAN' || word == 'PANCARD') {
                return PAN;
            }
        }
        return null;
    }
}
