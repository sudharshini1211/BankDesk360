/**
 * Tests for PortalPasswordService (demo Net Banking first password + mandatory change). Synthetic data only;
 * in tests the passwords are recorded in PortalPasswordService.passwordsSetInTest instead of really being set.
 */
@isTest
private class PortalPasswordServiceTest {

    private static User testUser(String email, Boolean mustChange) {
        Profile standard = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '');
        User person = new User(ProfileId = standard.Id, FirstName = 'Suresh', LastName = 'Kumar', Email = email,
            Username = 'suresh' + unique + '@nexorabank.example.test', Alias = 'skumar', TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_IN', EmailEncodingKey = 'UTF-8', LanguageLocaleKey = 'en_US', Must_Change_Password__c = mustChange);
        insert person;
        return person;
    }

    private static PortalPasswordService.Customer customer(Id userId, String email, String firstName, Date birthDate, String phone) {
        PortalPasswordService.Customer row = new PortalPasswordService.Customer();
        row.userId = userId;
        row.email = email;
        row.firstName = firstName;
        row.birthDate = birthDate;
        row.phone = phone;
        return row;
    }

    @isTest
    static void firstPasswordFollowsTheAgreedRule() {
        Assert.areEqual('suresh120220049089', PortalPasswordService.firstPassword('Suresh', Date.newInstance(2004, 2, 12), '8989789089'),
            'example from the user: Suresh Kumar, 12/02/2004, 8989789089');
        Assert.areEqual('maryann050119959876', PortalPasswordService.firstPassword('Mary Ann', Date.newInstance(1995, 1, 5), '+91 98765 49876'),
            'spaces / symbols removed, day and month padded');
        Assert.isNull(PortalPasswordService.firstPassword(null, Date.today(), '9876543210'), 'no first name');
        Assert.isNull(PortalPasswordService.firstPassword('Suresh', null, '9876543210'), 'no date of birth');
        Assert.isNull(PortalPasswordService.firstPassword('Suresh', Date.today(), '12'), 'mobile too short');
    }

    @isTest
    static void everyNewCustomerGetsTheFirstPassword() {
        User synthetic = testUser('suresh.kumar@nexorabank.example', false);
        User realEmail = testUser('someone@realmail.test', false);
        User missing = testUser('missing.dob@nexorabank.example', false);
        Integer count = PortalPasswordService.applyFirstPasswords(new List<PortalPasswordService.Customer>{
            customer(synthetic.Id, synthetic.Email, 'Suresh', Date.newInstance(2004, 2, 12), '8989789089'),
            customer(realEmail.Id, realEmail.Email, 'Real', Date.newInstance(1990, 1, 1), '9000000000'),
            customer(missing.Id, missing.Email, 'Missing', null, '9000000000')
        });
        Assert.areEqual(2, count, 'every customer with all details, whatever the email address (10 Dec)');
        Assert.areEqual('suresh120220049089', PortalPasswordService.passwordsSetInTest.get(synthetic.Id), 'first password set');
        Assert.areEqual('real010119900000', PortalPasswordService.passwordsSetInTest.get(realEmail.Id), 'a real email address also gets the first password');
        Assert.isTrue([SELECT Must_Change_Password__c FROM User WHERE Id = :synthetic.Id].Must_Change_Password__c, 'must change at first login');
        Assert.areEqual(1, [SELECT COUNT() FROM Integration_Log__c WHERE Service_Name__c = 'Portal Password'], 'missing details are logged');
        Assert.areEqual(1, [SELECT COUNT() FROM User WHERE Id = :realEmail.Id AND Must_Change_Password__c = true], 'real email also must change at first login');
    }

    @isTest
    static void setFirstPasswordsSkipsUsersWithoutAContact() {
        User internal = testUser('internal@nexorabank.example', false);
        PortalPasswordService.setFirstPasswords(new List<Id>{ internal.Id });
        Assert.isTrue(PortalPasswordService.passwordsSetInTest.isEmpty(), 'only portal (contact) users are handled');
    }

    @isTest
    static void customerMustChooseAValidNewPassword() {
        User person = testUser('suresh.kumar@nexorabank.example', true);
        System.runAs(person) {
            Assert.isTrue(PortalPasswordService.mustChangePassword(), 'flag is on');
            List<List<String>> bad = new List<List<String>>{
                new List<String>{ 'Nexora2026', 'Nexora2027' },
                new List<String>{ 'abc12', 'abc12' },
                new List<String>{ 'onlyletters', 'onlyletters' },
                new List<String>{ '', '' }
            };
            for (List<String> attempt : bad) {
                try {
                    PortalPasswordService.changeMyPassword(attempt[0], attempt[1]);
                    Assert.fail('should be refused: ' + attempt[0]);
                } catch (AuraHandledException error) {
                    Assert.isTrue(error.getMessage().contains('match') || error.getMessage().contains('8 characters'), error.getMessage());
                }
            }
            PortalPasswordService.changeMyPassword('MyOwnPass2026', 'MyOwnPass2026');
            Assert.areEqual('MyOwnPass2026', PortalPasswordService.passwordsSetInTest.get(person.Id), 'new password set');
            Assert.isFalse(PortalPasswordService.mustChangePassword(), 'flag cleared');
            try {
                PortalPasswordService.changeMyPassword('Another2026', 'Another2026');
                Assert.fail('only while the first password is in use');
            } catch (AuraHandledException error) {
                Assert.isTrue(error.getMessage().contains('already your own'), error.getMessage());
            }
        }
    }

    @isTest
    static void customerDetailsComeFromTheContactAndPersonAccount() {
        Account personAccount = new Account(Phone = '8989789089', PersonBirthdate = Date.newInstance(2004, 2, 12));
        User portalUser = new User(Email = 'suresh.kumar@nexorabank.example', Contact = new Contact(FirstName = 'Suresh', Account = personAccount));
        PortalPasswordService.Customer row = PortalPasswordService.toCustomer(portalUser);
        Assert.areEqual('suresh120220049089', PortalPasswordService.firstPassword(row.firstName, row.birthDate, row.phone), 'rule from the record');
        PortalPasswordService.Customer empty = PortalPasswordService.toCustomer(new User(Email = 'x@nexorabank.example'));
        Assert.isNull(empty.firstName, 'no contact: nothing to build from');
    }

    @isTest
    static void refusedPasswordsAreLoggedOrShown() {
        User flaggedLater = testUser('policy.test@nexorabank.example', false);
        PortalPasswordService.refuseInTest = true;
        Integer count = PortalPasswordService.applyFirstPasswords(new List<PortalPasswordService.Customer>{
            customer(flaggedLater.Id, flaggedLater.Email, 'Policy', Date.newInstance(1990, 1, 1), '9000000000')
        });
        Assert.areEqual(0, count, 'refused first password is not flagged');
        Assert.areEqual(1, [SELECT COUNT() FROM Integration_Log__c WHERE Service_Name__c = 'Portal Password'], 'refusal logged');

        User person = testUser('policy.change@nexorabank.example', true);
        System.runAs(person) {
            try {
                PortalPasswordService.changeMyPassword('MyOwnPass2026', 'MyOwnPass2026');
                Assert.fail('policy refusal must be shown');
            } catch (AuraHandledException error) {
                Assert.isTrue(error.getMessage().contains('not allowed'), error.getMessage());
            }
        }
        PortalPasswordService.refuseInTest = false;
    }
}
