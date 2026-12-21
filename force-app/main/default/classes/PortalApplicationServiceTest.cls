/**
 * Tests for PortalApplicationService (Phase 3A online application). The main path runs as the real
 * Nexora Bank Portal site guest user, so guest access is proven. Synthetic data only.
 */
@isTest
private class PortalApplicationServiceTest {

    /**
     * The site guest user of the Nexora Bank LWR site ("Nexora Bank Profile", 8 Dec 2026).
     * The old Aura site's guest ("Nexora Bank Portal Profile") is only a fallback: it is inactive while
     * that site is down for maintenance (issue logged in PROJECT_DOCUMENTATION.md section 11).
     */
    private static User guest() {
        List<User> guests = [
            SELECT Id, Profile.Name FROM User
            WHERE UserType = 'Guest' AND IsActive = true
            AND Profile.Name IN ('Nexora Bank Profile', 'Nexora Bank Portal Profile')
            ORDER BY Profile.Name ASC
        ];
        return guests[0]; // 'Nexora Bank Profile' sorts first
    }

    private static PortalApplicationService.ApplicationInput input(Id productId) {
        PortalApplicationService.ApplicationInput input = new PortalApplicationService.ApplicationInput();
        input.productId = productId;
        input.firstName = 'Neha';
        input.lastName = 'Portal';
        input.birthDate = Date.newInstance(1995, 8, 20);
        input.gender = 'Female';
        input.email = 'neha.portal@nexorabank.example';
        input.phone = '98765 43210';
        input.street = '12 Test Street';
        input.city = 'Pune';
        input.state = 'Maharashtra';
        input.postalCode = '411001';
        input.employmentType = 'Salaried';
        input.expectedMonthlyDeposit = 25000;
        input.openingDeposit = 5000;
        input.panNumber = 'abcpn1234a';
        input.aadhaarNumber = '2345 6789 0123';
        input.kycConsent = true;
        input.termsAccepted = true;
        input.declarationAccepted = true;
        return input;
    }

    private static String base64(String text) {
        return EncodingUtil.base64Encode(Blob.valueOf(text));
    }

    /** Runs startApplication and returns the error message, or null when it worked. */
    private static String startError(PortalApplicationService.ApplicationInput input) {
        try {
            PortalApplicationService.startApplication(input);
            return null;
        } catch (AuraHandledException error) {
            return error.getMessage();
        }
    }

    @isTest
    static void guestCanApplyUploadAndSubmit() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        PortalApplicationService.StartResult started;
        String reference;
        Test.startTest();
        System.runAs(guest()) {
            Assert.isFalse(PortalApplicationService.getProducts().isEmpty(), 'products are shown to guests');
            started = PortalApplicationService.startApplication(input(savings.Id));
            PortalApplicationService.uploadDocument(started.applicationId, started.uploadToken, 'PAN', 'my-pan.pdf', base64('pan'));
            PortalApplicationService.uploadDocument(started.applicationId, started.uploadToken, 'Aadhaar', 'aadhaar.png', base64('aadhaar'));
            reference = PortalApplicationService.submitApplication(started.applicationId, started.uploadToken);
        }
        ApplicationForm draft = [SELECT Name, Status__c, Channel__c, Aadhaar_Last4__c, Identity_Number__c, Portal_Token_Hash__c,
                                 Terms_Accepted__c, Terms_Version__c FROM ApplicationForm WHERE Id = :started.applicationId];
        Assert.areEqual(draft.Name, reference, 'reference number returned');
        Assert.areEqual('Draft', draft.Status__c, 'the guest does not submit directly');
        Assert.areEqual('Portal', draft.Channel__c, 'channel = Portal');
        Assert.areEqual('0123', draft.Aadhaar_Last4__c, 'only the last 4 Aadhaar digits are kept');
        Assert.areEqual('ABCPN1234A', draft.Identity_Number__c, 'PAN saved in capitals');
        Assert.isNull(draft.Portal_Token_Hash__c, 'token ended after submit');
        Assert.isTrue(draft.Terms_Accepted__c && String.isNotBlank(draft.Terms_Version__c), 'terms version stamped');
        Assert.areEqual(2, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :draft.Id], 'two files attached');
        Applicant person = [SELECT Email, Phone FROM Applicant WHERE ApplicationFormId = :draft.Id];
        Assert.areEqual('9876543210', person.Phone, 'phone cleaned');

        Test.getEventBus().deliver();   // the platform event flow moves it to Submitted (as a system user)
        Test.stopTest();
        Assert.areNotEqual('Draft', [SELECT Status__c FROM ApplicationForm WHERE Id = :draft.Id].Status__c, 'submitted by the event flow');
    }

    @isTest
    static void invalidInputGivesClearMessages() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        PortalApplicationService.ApplicationInput bad;

        Assert.isTrue(startError(null).contains('fill in the form'), 'empty form');
        bad = input(savings.Id); bad.firstName = ''; bad.city = null;
        String message = startError(bad);
        Assert.isTrue(message.contains('first name') && message.contains('address'), message);
        bad = input(savings.Id); bad.kycConsent = false;
        Assert.isTrue(startError(bad).contains('KYC'), 'consent');
        bad = input(savings.Id); bad.termsAccepted = false;
        Assert.isTrue(startError(bad).contains('Terms'), 'terms');
        bad = input(savings.Id); bad.birthDate = Date.today().addYears(-18).addDays(1);
        Assert.isTrue(startError(bad).contains('at least 18'), '17 years 364 days blocked');
        bad = input(savings.Id); bad.email = 'not-an-email';
        Assert.isTrue(startError(bad).contains('valid email'), 'email');
        bad = input(savings.Id); bad.phone = '12345';
        Assert.isTrue(startError(bad).contains('mobile'), 'phone');
        bad = input(savings.Id); bad.postalCode = '0123';
        Assert.isTrue(startError(bad).contains('PIN'), 'pin');
        bad = input(savings.Id); bad.panNumber = 'ABC123';
        Assert.isTrue(startError(bad).contains('valid PAN'), 'pan');
        bad = input(savings.Id); bad.aadhaarNumber = '1234';
        Assert.isTrue(startError(bad).contains('Aadhaar'), 'aadhaar');
        bad = input(savings.Id); bad.gender = null;
        Assert.isTrue(startError(bad).contains('gender'), 'gender is required');
        bad = input(savings.Id); bad.gender = 'Unknown value';
        Assert.isTrue(startError(bad).contains('choose your gender'), 'gender must be from the list');
        bad = input(savings.Id); bad.declarationAccepted = false;
        Assert.isTrue(startError(bad).contains('declaration'), 'the LWC path still needs the declaration up front');
        bad = input(savings.Id); bad.employmentType = 'Pilot';
        Assert.isTrue(startError(bad).contains('occupation'), 'employment');
        bad = input(savings.Id); bad.occupation = 'Astronaut';
        Assert.isTrue(startError(bad).contains('occupation from the list'), 'occupation must be from the list');
        bad = input(savings.Id); bad.occupation = 'Politician'; bad.depositBand = null;
        Assert.isTrue(startError(bad).contains('deposit band'), 'politicians must choose a band');
        bad = input(savings.Id); bad.city = 'Chennai';
        Assert.isTrue(startError(bad).contains('state and then your city'), 'city must belong to the state');
        bad = input(savings.Id); bad.openingDeposit = -1;
        Assert.isTrue(startError(bad).contains('deposit'), 'deposit');
        bad = input(UserInfo.getUserId());
        Assert.isTrue(startError(bad).contains('Nexora accounts'), 'unknown product');
    }

    @isTest
    static void occupationAndDepositBandAreSaved() {
        // 10 Dec: a Media Person chooses the band; the opening deposit is its lower end; employment from occupation
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        PortalApplicationService.ApplicationInput media = input(savings.Id);
        media.employmentType = null;
        media.occupation = 'Media Person';
        media.depositBand = '3 Cr to 5 Cr';

        Test.startTest();
        PortalApplicationService.StartResult result = PortalApplicationService.startApplication(media);
        Test.stopTest();

        ApplicationForm saved = [SELECT Occupation__c, Deposit_Band__c, Employment_Type__c, Address_State__c, Address_City__c FROM ApplicationForm WHERE Id = :result.applicationId];
        Assert.areEqual('Media Person', saved.Occupation__c);
        Assert.areEqual('3 Cr to 5 Cr', saved.Deposit_Band__c);
        Assert.areEqual('Self-Employed', saved.Employment_Type__c);
        Assert.areEqual('Maharashtra', saved.Address_State__c);
        Assert.areEqual('Pune', saved.Address_City__c);
        Assert.areEqual(30000000, [SELECT Opening_Deposit__c FROM ApplicationFormProduct WHERE ApplicationFormId = :result.applicationId].Opening_Deposit__c);
    }

    @isTest
    static void exactly18IsAllowedAndDuplicatesAreStopped() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        PortalApplicationService.ApplicationInput first = input(savings.Id);
        first.birthDate = Date.today().addYears(-18);
        Assert.isNull(startError(first), 'turning 18 today is allowed');

        PortalApplicationService.ApplicationInput samePan = input(savings.Id);
        samePan.email = 'someone.else@nexorabank.example';
        Assert.isTrue(startError(samePan).contains('already have an application'), 'same PAN stopped');
        PortalApplicationService.ApplicationInput sameEmail = input(savings.Id);
        sameEmail.panNumber = 'ABCPZ9999Z';
        Assert.isTrue(startError(sameEmail).contains('already have an application'), 'same email stopped');
    }

    @isTest
    static void uploadAndSubmitAreProtected() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        PortalApplicationService.StartResult started = PortalApplicationService.startApplication(input(savings.Id));
        Id appId = started.applicationId;
        String token = started.uploadToken;

        List<String> errors = new List<String>();
        List<List<String>> attempts = new List<List<String>>{
            new List<String>{ 'wrong-token', 'PAN', 'a.pdf', base64('x') },
            new List<String>{ token, 'Passport', 'a.pdf', base64('x') },
            new List<String>{ token, 'PAN', 'virus.exe', base64('x') },
            new List<String>{ token, 'PAN', 'a.pdf', '' }
        };
        for (List<String> attempt : attempts) {
            try {
                PortalApplicationService.uploadDocument(appId, attempt[0], attempt[1], attempt[2], attempt[3]);
                errors.add('no error');
            } catch (AuraHandledException error) {
                errors.add(error.getMessage());
            }
        }
        Assert.isTrue(errors[0].contains('session has ended'), errors[0]);
        Assert.isTrue(errors[1].contains('PAN or Aadhaar'), errors[1]);
        Assert.isTrue(errors[2].contains('PDF, JPG or PNG'), errors[2]);
        Assert.isTrue(errors[3].contains('empty'), errors[3]);

        PortalApplicationService.maxFileBytes = 3;
        try {
            PortalApplicationService.uploadDocument(appId, token, 'PAN', 'big.pdf', base64('more than three bytes'));
            Assert.fail('too big');
        } catch (AuraHandledException error) {
            Assert.isTrue(error.getMessage().contains('3 MB'), error.getMessage());
        }
        PortalApplicationService.maxFileBytes = 3 * 1024 * 1024;

        try {
            PortalApplicationService.submitApplication(appId, token);
            Assert.fail('files are required');
        } catch (AuraHandledException error) {
            Assert.isTrue(error.getMessage().contains('both your PAN card and your Aadhaar card'), error.getMessage());
        }
        for (Integer i = 0; i < 4; i++) {
            PortalApplicationService.uploadDocument(appId, token, 'PAN', 'pan' + i + '.jpg', base64('p' + i));
        }
        try {
            PortalApplicationService.uploadDocument(appId, token, 'Aadhaar', 'fifth.png', base64('five'));
            Assert.fail('limit of 4 files');
        } catch (AuraHandledException error) {
            Assert.isTrue(error.getMessage().contains('at most 4'), error.getMessage());
        }
    }

    @isTest
    static void trackingNeedsReferenceAndEmailOrBirthDate() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        PortalApplicationService.StartResult started = PortalApplicationService.startApplication(input(savings.Id));
        String reference = [SELECT Name FROM ApplicationForm WHERE Id = :started.applicationId].Name;

        System.runAs(guest()) {
            Assert.isTrue(PortalApplicationService.trackApplication(reference.toLowerCase(), 'NEHA.portal@nexorabank.example', null).contains('not submitted'), 'by email');
            Assert.isTrue(PortalApplicationService.trackApplication(reference, null, Date.newInstance(1995, 8, 20)).contains('not submitted'), 'by date of birth');
            List<List<Object>> wrong = new List<List<Object>>{
                new List<Object>{ reference, 'other@nexorabank.example', null },
                new List<Object>{ 'AF-99999999', 'neha.portal@nexorabank.example', null },
                new List<Object>{ '', null, null }
            };
            for (List<Object> attempt : wrong) {
                try {
                    PortalApplicationService.trackApplication((String) attempt[0], (String) attempt[1], (Date) attempt[2]);
                    Assert.fail('should not be found');
                } catch (AuraHandledException error) {
                    Assert.isTrue(error.getMessage().contains('could not find') || error.getMessage().contains('Enter your reference'), error.getMessage());
                }
            }
        }
    }

    @isTest
    static void statusSentencesNeverShowInternalDetails() {
        Assert.isTrue(PortalApplicationService.statusSentence('Submitted').contains('under review'), 'submitted');
        Assert.isTrue(PortalApplicationService.statusSentence('Under Review').contains('under review'), 'under review');
        Assert.isTrue(PortalApplicationService.statusSentence('Documents Requested').contains('more documents'), 'documents');
        Assert.isTrue(PortalApplicationService.statusSentence('Approved').contains('approved'), 'approved');
        Assert.isTrue(PortalApplicationService.statusSentence('Rejected').contains('could not approve'), 'rejected');
        Assert.isTrue(PortalApplicationService.statusSentence('Something Else').contains('being processed'), 'other');
    }

    @isTest
    static void websiteFlowAsksTheDeclarationOnTheLastStep() {
        Product2 savings = BD360TestData.createProduct('Nexora Savings Account');
        PortalApplicationService.ApplicationInput form = input(savings.Id);
        form.declarationAccepted = null;          // not asked yet on step 1-3 of the website form
        PortalApplicationService.StartResult started;
        String reference;
        Test.startTest();
        System.runAs(guest()) {
            started = PortalApplicationService.startDraft(form);
            PortalApplicationService.uploadDocument(started.applicationId, started.uploadToken, 'PAN', 'pan.jpg', base64('pan'));
            PortalApplicationService.uploadDocument(started.applicationId, started.uploadToken, 'Aadhaar', 'aadhaar.pdf', base64('aadhaar'));
            try {
                PortalApplicationService.submitWithDeclaration(started.applicationId, started.uploadToken, false);
                Assert.fail('the declaration is required to submit');
            } catch (PortalApplicationService.PortalException error) {
                // issue #93: the flow gets a normal exception it can catch, not an AuraHandledException
                Assert.isTrue(error.getMessage().contains('true and complete'), error.getMessage());
            }
            reference = PortalApplicationService.submitWithDeclaration(started.applicationId, started.uploadToken, true);
        }
        Test.stopTest();
        ApplicationForm saved = [SELECT Name, Gender__c, Portal_Token_Hash__c FROM ApplicationForm WHERE Id = :started.applicationId];
        Assert.areEqual(saved.Name, reference, 'reference returned');
        Assert.areEqual('Female', saved.Gender__c, 'gender saved on the application');
        Assert.isNull(saved.Portal_Token_Hash__c, 'token ended after submit');
    }

    @isTest
    static void websiteFlowStillChecksEverythingElse() {
        PortalApplicationService.ApplicationInput form = input(null);
        form.termsAccepted = false;
        try {
            PortalApplicationService.startDraft(form);
            Assert.fail('terms are accepted on step 1');
        } catch (PortalApplicationService.PortalException error) {
            Assert.isTrue(error.getMessage().contains('account type') || error.getMessage().contains('Terms'), error.getMessage());
        }
    }

    @isTest
    static void websiteFlowGetsReadableErrorsItCanCatch() {
        // issue #93: our own messages pass through; anything unexpected becomes a general message
        Exception own = PortalApplicationService.flowError(new PortalApplicationService.PortalException('Please enter a valid PAN.'));
        Assert.areEqual('Please enter a valid PAN.', own.getMessage(), 'own message kept');
        Exception unexpected = PortalApplicationService.flowError(new DmlException('internal detail'));
        Assert.isTrue(unexpected instanceof PortalApplicationService.PortalException, 'catchable type');
        Assert.isFalse(unexpected.getMessage().contains('internal detail'), 'no internal details shown');
    }

    @IsTest
    static void mobileNumberAcceptsCountryCodeAndLeadingZero() {
        Assert.areEqual('9845012345', PortalApplicationService.mobileDigits('+91 98450 12345'), '+91 removed');
        Assert.areEqual('9845012345', PortalApplicationService.mobileDigits('098450-12345'), 'leading 0 removed');
        Assert.areEqual('9845012345', PortalApplicationService.mobileDigits('98450 12345'), 'plain number kept');
        Assert.areEqual('', PortalApplicationService.mobileDigits(null), 'blank stays blank');
    }
}
