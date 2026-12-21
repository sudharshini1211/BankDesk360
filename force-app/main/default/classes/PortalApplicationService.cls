/**
 * PortalApplicationService
 * Phase 3A: the public "Interested? Open an Account" form and "Track your application" on the Nexora Bank website.
 * Called by the LWCs openAccountForm, trackApplication and nexoraHome while the visitor is NOT logged in (site guest user).
 * Since 8 Dec 2026 also used by the Nexora Bank LWR site: the guest screen flow BD360_Open_Account_Guest calls
 * startDraft / submitWithDeclaration through PortalApplicationStartAction / PortalApplicationSubmitAction, and the
 * flow screen LWC nxDocumentUpload calls uploadDocument. The website asks the same details as the officer flow
 * (BD360_New_Application): personal details incl. gender, address, PAN + Aadhaar numbers, both documents.
 *
 * SECURITY - why "without sharing" and how it stays safe:
 *  - A guest user cannot see any ApplicationForm (no sharing to guests), so this one small class runs without sharing.
 *  - It only INSERTS records and never returns other people's data.
 *  - Every input is checked here on the server (required fields, formats, 18+ rule, terms, file type and size).
 *  - startApplication returns a one-time random token. Only its SHA-256 hash is stored on the Draft application.
 *    uploadDocument and submitApplication work only with that token, only on a Draft from the last 2 hours.
 *  - Submitting does not change the status here: it publishes BD360_Portal_Submission__e. The subscribed flow runs as a
 *    system user and sets Status = Submitted, so KYC, risk rating, approval and the T01 email run with normal access.
 *  - trackApplication needs the reference number AND the email or date of birth, and only returns a status sentence.
 *  - The full Aadhaar number is checked for format, then only the last 4 digits are kept (never stored, never logged).
 */
public without sharing class PortalApplicationService {

    @TestVisible
    private static Integer maxFileBytes = 3 * 1024 * 1024;   // 3 MB (Aura request limit, assumption A45)
    public static final Integer TOKEN_VALID_HOURS = 2;
    private static final Set<String> FILE_TYPES = new Set<String>{ 'pdf', 'jpg', 'jpeg', 'png' };
    private static final Set<String> DOCUMENT_TYPES = new Set<String>{ 'PAN', 'Aadhaar' };
    private static final Set<String> EMPLOYMENT_TYPES = new Set<String>{ 'Salaried', 'Self-Employed', 'Unknown' };
    /** 10 Dec: values of ApplicationForm.Occupation__c (Employment Type is worked out from it). */
    @TestVisible
    private static final Set<String> OCCUPATIONS = new Set<String>{ 'Private Sector Employee', 'Government Employee', 'Business Owner',
        'Professional', 'Student', 'Homemaker', 'Retired', 'Farmer', 'Politician', 'Media Person', 'Other' };
    /** Same values as ApplicationForm.Gender__c and the Person Account Gender picklist. */
    public static final Set<String> GENDERS = new Set<String>{ 'Female', 'Male', 'Other', 'Prefer not to say' };

    // ------------------------------------------------------------------ data the LWCs send / get

    /** Everything the form collects. */
    public class ApplicationInput {
        @AuraEnabled public Id productId { get; set; }
        @AuraEnabled public String firstName { get; set; }
        @AuraEnabled public String lastName { get; set; }
        @AuraEnabled public Date birthDate { get; set; }
        @AuraEnabled public String gender { get; set; }
        @AuraEnabled public String email { get; set; }
        @AuraEnabled public String phone { get; set; }
        @AuraEnabled public String street { get; set; }
        @AuraEnabled public String city { get; set; }
        @AuraEnabled public String state { get; set; }
        @AuraEnabled public String postalCode { get; set; }
        @AuraEnabled public String employmentType { get; set; }
        @AuraEnabled public String occupation { get; set; }    // 10 Dec
        @AuraEnabled public String depositBand { get; set; }   // 10 Dec: Politician / Media Person only
        @AuraEnabled public Decimal expectedMonthlyDeposit { get; set; }
        @AuraEnabled public Decimal openingDeposit { get; set; }
        @AuraEnabled public String panNumber { get; set; }
        @AuraEnabled public String aadhaarNumber { get; set; }
        @AuraEnabled public Boolean kycConsent { get; set; }
        @AuraEnabled public Boolean termsAccepted { get; set; }
        @AuraEnabled public Boolean declarationAccepted { get; set; }
    }

    public class StartResult {
        @AuraEnabled public Id applicationId;
        @AuraEnabled public String reference;
        @AuraEnabled public String uploadToken;
    }

    public class Product {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String accountType;
        @AuraEnabled public Decimal minimumBalance;
        @AuraEnabled public String description;
    }

    // ------------------------------------------------------------------ 1. products (home page + form)

    /** Active Nexora account products (Savings, Current, Salary) with their minimum balance. */
    @AuraEnabled(cacheable=true)
    public static List<Product> getProducts() {
        List<Product> products = new List<Product>();
        for (Product2 row : [SELECT Id, Name, Account_Type__c, Minimum_Balance__c, Description FROM Product2
                             WHERE IsActive = true AND Account_Type__c != null ORDER BY Minimum_Balance__c, Name]) {
            Product product = new Product();
            product.id = row.Id;
            product.name = row.Name;
            product.accountType = row.Account_Type__c;
            product.minimumBalance = row.Minimum_Balance__c;
            product.description = row.Description;
            products.add(product);
        }
        return products;
    }

    // ------------------------------------------------------------------ 2. start (creates the Draft)

    /** Checks the form, creates a Draft application + applicant + product line and returns the reference and token. */
    @AuraEnabled
    public static StartResult startApplication(ApplicationInput input) {
        try {
            validate(input, true);
            return createDraft(input);
        } catch (Exception error) {
            throw friendly(error);
        }
    }

    /**
     * Website screen flow (BD360_Open_Account_Guest): same checks as startApplication, except the declaration,
     * which the visitor confirms on the last step ("Review & submit") - see submitWithDeclaration.
     * Terms and KYC consent ARE required here: the visitor accepts them on step 1 of the form.
     */
    public static StartResult startDraft(ApplicationInput input) {
        try {
            validate(input, false);
            return createDraft(input);
        } catch (Exception error) {
            throw flowError(error);   // flow context: an AuraHandledException cannot be thrown here (issue #93)
        }
    }

    /** Creates the Draft application, applicant and product line (input is already checked). */
    private static StartResult createDraft(ApplicationInput input) {
        checkDuplicate(input);

        String token = EncodingUtil.convertToHex(Crypto.generateAesKey(128));
        String pan = input.panNumber.trim().toUpperCase();
        String aadhaar = digitsOnly(input.aadhaarNumber);

        ApplicationForm application = new ApplicationForm(
            UsageType = 'DepositOrigination',
            Status__c = 'Draft',
            Channel__c = 'Portal',
            Identity_Type__c = 'PAN',
            Identity_Number__c = pan,
            Aadhaar_Last4__c = aadhaar.right(4),          // only the last 4 digits are kept
            Employment_Type__c = input.employmentType,
            Occupation__c = String.isBlank(input.occupation) ? null : input.occupation,
            Deposit_Band__c = OccupationRule.needsDepositBand(input.occupation) ? input.depositBand : null,
            Gender__c = input.gender,
            Expected_Monthly_Deposit__c = input.expectedMonthlyDeposit,
            KYC_Consent_Given__c = true,
            Address_Street__c = input.street.trim(),
            Address_City__c = input.city.trim(),
            Address_State__c = input.state.trim(),
            Address_Postal_Code__c = input.postalCode.trim(),
            Portal_Token_Hash__c = hash(token)
        );
        TermsService.recordAcceptance(application);       // version + time of the accepted terms (Phase 5B)
        insert application;

        insert new Applicant(
            ApplicationFormId = application.Id,
            FirstName = input.firstName.trim(),
            LastName = input.lastName.trim(),
            BirthDate = input.birthDate,
            Email = input.email.trim().toLowerCase(),
            Phone = mobileDigits(input.phone)
        );
        insert new ApplicationFormProduct(ApplicationFormId = application.Id, ProductId = input.productId,
            Opening_Deposit__c = input.openingDeposit);

        StartResult result = new StartResult();
        result.applicationId = application.Id;
        result.reference = [SELECT Name FROM ApplicationForm WHERE Id = :application.Id].Name;
        result.uploadToken = token;
        return result;
    }

    // ------------------------------------------------------------------ 3. upload one document

    /** Saves one PAN or Aadhaar file on the visitor's own Draft application. */
    @AuraEnabled
    public static void uploadDocument(Id applicationId, String uploadToken, String documentType, String fileName, String base64Data) {
        try {
            ApplicationForm application = ownDraft(applicationId, uploadToken);
            if (!DOCUMENT_TYPES.contains(documentType)) {
                throw new PortalException('Please choose PAN or Aadhaar as the document type.');
            }
            String extension = String.isBlank(fileName) || !fileName.contains('.') ? '' : fileName.substringAfterLast('.').toLowerCase();
            if (!FILE_TYPES.contains(extension)) {
                throw new PortalException('Only PDF, JPG or PNG files can be uploaded.');
            }
            if (String.isBlank(base64Data)) {
                throw new PortalException('The file is empty.');
            }
            Blob data = EncodingUtil.base64Decode(base64Data);
            if (data.size() > maxFileBytes) {
                throw new PortalException('Each file must be 3 MB or smaller.');
            }
            Integer existing = [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :application.Id];
            if (existing >= 4) {
                throw new PortalException('You can upload at most 4 files.');
            }
            // The title starts with PAN / Aadhaar, which is how the KYC check finds the documents (assumption A17)
            String title = (documentType == 'PAN' ? 'PAN card' : 'Aadhaar card') + ' - ' + fileName.substringBeforeLast('.').left(60);
            insert new ContentVersion(Title = title, PathOnClient = fileName, VersionData = data, FirstPublishLocationId = application.Id);
        } catch (Exception error) {
            throw friendly(error);
        }
    }

    // ------------------------------------------------------------------ 4. submit

    /** Needs a PAN and an Aadhaar file; ends the token and hands over to the system flow (platform event). */
    @AuraEnabled
    public static String submitApplication(Id applicationId, String uploadToken) {
        try {
            return submitDraft(applicationId, uploadToken);
        } catch (Exception error) {
            throw friendly(error);
        }
    }

    /** The submit itself, shared by the LWC (submitApplication) and the website flow (submitWithDeclaration). */
    private static String submitDraft(Id applicationId, String uploadToken) {
        ApplicationForm application = ownDraft(applicationId, uploadToken);
        Boolean hasPan = false;
        Boolean hasAadhaar = false;
        for (ContentDocumentLink link : [SELECT ContentDocument.Title FROM ContentDocumentLink WHERE LinkedEntityId = :application.Id]) {
            hasPan = hasPan || link.ContentDocument.Title.startsWith('PAN');
            hasAadhaar = hasAadhaar || link.ContentDocument.Title.startsWith('Aadhaar');
        }
        if (!hasPan || !hasAadhaar) {
            throw new PortalException('Please upload both your PAN card and your Aadhaar card before submitting.');
        }
        application.Portal_Token_Hash__c = null;   // the token cannot be used again
        update application;
        EventBus.publish(new BD360_Portal_Submission__e(Application_Id__c = application.Id));
        return application.Name;
    }

    /** Website screen flow: the declaration on the "Review & submit" step must be ticked, then the normal submit runs. */
    public static String submitWithDeclaration(Id applicationId, String uploadToken, Boolean declarationAccepted) {
        try {
            if (declarationAccepted != true) {
                throw new PortalException('Please confirm that the details you gave are true and complete.');
            }
            return submitDraft(applicationId, uploadToken);
        } catch (Exception error) {
            throw flowError(error);   // flow context (issue #93)
        }
    }

    // ------------------------------------------------------------------ 5. track

    /** Reference + (email or date of birth) -> one status sentence. Nothing else is returned. */
    @AuraEnabled
    public static String trackApplication(String reference, String email, Date birthDate) {
        String notFound = 'We could not find an application with these details. Check the reference number and the email or date of birth.';
        if (String.isBlank(reference) || (String.isBlank(email) && birthDate == null)) {
            throw auraError('Enter your reference number and your email or date of birth.');
        }
        List<Applicant> people = [
            SELECT Email, BirthDate, ApplicationForm.Status__c
            FROM Applicant
            WHERE ApplicationForm.Name = :reference.trim().toUpperCase()
            LIMIT 1
        ];
        if (people.isEmpty()) {
            throw auraError(notFound);
        }
        Boolean emailMatches = String.isNotBlank(email) && email.trim().equalsIgnoreCase(people[0].Email);
        Boolean dobMatches = birthDate != null && birthDate == people[0].BirthDate;
        if (!emailMatches && !dobMatches) {
            throw auraError(notFound);
        }
        return statusSentence(people[0].ApplicationForm.Status__c);
    }

    @TestVisible
    private static String statusSentence(String status) {
        switch on status {
            when 'Draft' { return 'Your application is not submitted yet. Please complete the online form.'; }
            when 'Submitted', 'Under Review' { return 'Your application is under review. We will email you when there is an update.'; }
            when 'Documents Requested' { return 'We need more documents from you. Please check your email for details.'; }
            when 'Approved' { return 'Your application is approved. Check your email to set up Nexora Net Banking.'; }
            when 'Rejected' { return 'We could not approve your application. Please check your email for details.'; }
            when else { return 'Your application is being processed.'; }
        }
    }

    // ------------------------------------------------------------------ checks

    /** needsDeclaration = false only for the website flow, which asks for the declaration on its last step. */
    @TestVisible
    private static void validate(ApplicationInput input, Boolean needsDeclaration) {
        List<String> missing = new List<String>();
        if (input == null) {
            throw new PortalException('Please fill in the form.');
        }
        if (input.productId == null) { missing.add('account type'); }
        if (String.isBlank(input.firstName)) { missing.add('first name'); }
        if (String.isBlank(input.lastName)) { missing.add('last name'); }
        if (input.birthDate == null) { missing.add('date of birth'); }
        if (String.isBlank(input.gender)) { missing.add('gender'); }
        if (String.isBlank(input.email)) { missing.add('email'); }
        if (String.isBlank(input.phone)) { missing.add('mobile number'); }
        if (String.isBlank(input.street) || String.isBlank(input.city) || String.isBlank(input.state) || String.isBlank(input.postalCode)) { missing.add('address'); }
        if (String.isBlank(input.panNumber)) { missing.add('PAN'); }
        if (String.isBlank(input.aadhaarNumber)) { missing.add('Aadhaar number'); }
        if (!missing.isEmpty()) {
            throw new PortalException('Please fill in: ' + String.join(missing, ', ') + '.');
        }
        if (input.kycConsent != true) {
            throw new PortalException('Please agree to the identity (KYC) check.');
        }
        if (input.termsAccepted != true || (needsDeclaration && input.declarationAccepted != true)) {
            throw new PortalException('Please accept the Terms and Conditions and the declaration.');
        }
        if (!GENDERS.contains(input.gender)) {
            throw new PortalException('Please choose your gender from the list.');
        }
        if (!AgeRule.isOldEnough(input.birthDate, Date.today())) {
            throw new PortalException(AgeRule.errorMessage());
        }
        if (!Pattern.matches('[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}', input.email.trim())) {
            throw new PortalException('Please enter a valid email address.');
        }
        if (!Pattern.matches('[6-9][0-9]{9}', mobileDigits(input.phone))) {
            throw new PortalException('Please enter a 10-digit Indian mobile number.');
        }
        if (!Pattern.matches('[1-9][0-9]{5}', input.postalCode.trim())) {
            throw new PortalException('Please enter a 6-digit PIN code.');
        }
        if (!Pattern.matches('[A-Z]{5}[0-9]{4}[A-Z]', input.panNumber.trim().toUpperCase())) {
            throw new PortalException('Please enter a valid PAN (for example ABCDE1234F).');
        }
        if (!Pattern.matches('[2-9][0-9]{11}', digitsOnly(input.aadhaarNumber))) {
            throw new PortalException('Please enter your 12-digit Aadhaar number.');
        }
        if (String.isNotBlank(input.occupation)) {
            // 10 Dec: occupation picklist; Employment Type (risk points) is worked out from it
            if (!OCCUPATIONS.contains(input.occupation)) {
                throw new PortalException('Please choose your occupation from the list.');
            }
            input.employmentType = OccupationRule.employmentFor(input.occupation);
            if (OccupationRule.needsDepositBand(input.occupation)) {
                // Politicians and Media Persons choose a band; the opening deposit is its lower end
                if (OccupationRule.depositForBand(input.depositBand) == null) {
                    throw new PortalException('Please choose your opening deposit band.');
                }
                input.openingDeposit = OccupationRule.depositForBand(input.depositBand);
            }
        }
        if (!EMPLOYMENT_TYPES.contains(input.employmentType)) {
            throw new PortalException('Please choose your occupation.');
        }
        if (!IndiaPlaces.isValid(input.state == null ? null : input.state.trim(), input.city == null ? null : input.city.trim())) {
            throw new PortalException('Please choose your state and then your city from the lists.');
        }
        if (input.expectedMonthlyDeposit == null || input.expectedMonthlyDeposit < 0
            || input.openingDeposit == null || input.openingDeposit < 0) {
            throw new PortalException('Please enter the deposit amounts (0 or more).');
        }
        if ([SELECT COUNT() FROM Product2 WHERE Id = :input.productId AND IsActive = true AND Account_Type__c != null] == 0) {
            throw new PortalException('Please choose one of the Nexora accounts.');
        }
    }

    /** Same idea as the officer screen (BBB-18): one open application per PAN / email. Never says which record. */
    private static void checkDuplicate(ApplicationInput input) {
        String pan = input.panNumber.trim().toUpperCase();
        String email = input.email.trim().toLowerCase();
        Integer samePan = [SELECT COUNT() FROM ApplicationForm WHERE Identity_Number__c = :pan AND Status__c != 'Rejected'];
        Integer sameEmail = [SELECT COUNT() FROM Applicant WHERE Email = :email AND ApplicationForm.Status__c != 'Rejected'];
        if (samePan > 0 || sameEmail > 0) {
            throw new PortalException('We already have an application with this PAN or email. Use "Track your application" or contact us.');
        }
    }

    /** The Draft that belongs to this token (only for 2 hours, only while it is a Draft). */
    private static ApplicationForm ownDraft(Id applicationId, String uploadToken) {
        if (applicationId == null || String.isBlank(uploadToken)) {
            throw new PortalException('Your session has ended. Please start the application again.');
        }
        Datetime oldest = System.now().addHours(-TOKEN_VALID_HOURS);
        String tokenHash = hash(uploadToken);
        List<ApplicationForm> rows = [
            SELECT Id, Name FROM ApplicationForm
            WHERE Id = :applicationId AND Status__c = 'Draft' AND Channel__c = 'Portal'
            AND Portal_Token_Hash__c = :tokenHash AND CreatedDate >= :oldest
        ];
        if (rows.isEmpty()) {
            throw new PortalException('Your session has ended. Please start the application again.');
        }
        return rows[0];
    }

    private static String hash(String value) {
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(value)));
    }

    private static String digitsOnly(String value) {
        return value == null ? '' : value.replaceAll('[^0-9]', '');
    }

    /** Mobile number as 10 digits: accepts "+91 98450 12345", "098450 12345" or "9845012345". */
    @TestVisible
    private static String mobileDigits(String value) {
        String digits = digitsOnly(value);
        if (digits.length() == 12 && digits.startsWith('91')) { return digits.substring(2); }
        if (digits.length() == 11 && digits.startsWith('0')) { return digits.substring(1); }
        return digits;
    }

    /** Our own messages are shown as they are; anything unexpected gets a general message (no internal details). */
    private static AuraHandledException friendly(Exception error) {
        if (error instanceof PortalException || error instanceof AuraHandledException) {
            return auraError(error.getMessage());
        }
        System.debug(LoggingLevel.ERROR, 'Portal application error: ' + error.getMessage());
        return auraError('Sorry, something went wrong. Please try again later.');
    }

    /**
     * Same messages as friendly(), but as a PortalException for the website screen flow.
     * Issue #93: outside an Aura/LWC call Salesforce refuses to throw an AuraHandledException
     * ("Can only throw this exception type from VisualForce or Aura context") and the flow action
     * cannot catch that, so every check message ended on the general error screen.
     */
    @TestVisible
    private static PortalException flowError(Exception error) {
        if (error instanceof PortalException || error instanceof AuraHandledException) {
            return new PortalException(error.getMessage());
        }
        System.debug(LoggingLevel.ERROR, 'Portal application error: ' + error.getMessage());
        return new PortalException('Sorry, something went wrong. Please try again later.');
    }

    private static AuraHandledException auraError(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }

    public class PortalException extends Exception {}
}
