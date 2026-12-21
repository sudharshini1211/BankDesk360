/**
 * Tests for StepUpVerificationService (BBB-44, BBB-46).
 */
@isTest
private class StepUpVerificationServiceTest {

    @isTest
    static void rightCodeVerifies() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');

        Test.startTest();
        StepUpVerificationService.OtpResult sent = StepUpVerificationService.sendOtp('Card Block', customer.Id);
        Boolean verified = StepUpVerificationService.verifyOtp(sent.otpId, StepUpVerificationService.lastCodeSent);
        Test.stopTest();

        System.assertEquals(true, verified);
        System.assertEquals('p*****@nexorabank.example', sent.sentTo, 'Email is masked on screen');
        OTP_Verification__c otp = [SELECT Status__c, OTP_hash__c FROM OTP_Verification__c WHERE Id = :sent.otpId];
        System.assertEquals('Verified', otp.Status__c);
        System.assertNotEquals(StepUpVerificationService.lastCodeSent, otp.OTP_hash__c, 'Only the hash is stored, never the code');
        System.assertEquals(true, StepUpVerificationService.isVerified(sent.otpId, customer.Id, 'Card Block'));
        System.assertEquals(false, StepUpVerificationService.isVerified(sent.otpId, customer.Id, 'Address Change'), 'A code only works for its own purpose');
    }

    @isTest
    static void threeWrongCodesLockTheCode() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        StepUpVerificationService.OtpResult sent = StepUpVerificationService.createOtp(customer.Id, 'Card Block');

        Test.startTest();
        System.assertEquals(false, StepUpVerificationService.verifyOtp(sent.otpId, '000000x'));
        System.assertEquals(false, StepUpVerificationService.verifyOtp(sent.otpId, '000000y'));
        System.assertEquals(false, StepUpVerificationService.verifyOtp(sent.otpId, '000000z'));
        Boolean afterLock = StepUpVerificationService.verifyOtp(sent.otpId, StepUpVerificationService.lastCodeSent);
        Test.stopTest();

        System.assertEquals(false, afterLock, 'Even the right code fails after 3 wrong tries');
        System.assertEquals('Failed', [SELECT Status__c FROM OTP_Verification__c WHERE Id = :sent.otpId].Status__c);
    }

    @isTest
    static void expiredCodeFails() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        StepUpVerificationService.OtpResult sent = StepUpVerificationService.createOtp(customer.Id, 'Card Block');
        update new OTP_Verification__c(Id = sent.otpId, Expires_At__c = System.now().addMinutes(-1));

        Test.startTest();
        Boolean verified = StepUpVerificationService.verifyOtp(sent.otpId, StepUpVerificationService.lastCodeSent);
        Test.stopTest();

        System.assertEquals(false, verified);
        System.assertEquals('Expired', [SELECT Status__c FROM OTP_Verification__c WHERE Id = :sent.otpId].Status__c);
    }

    @isTest
    static void usedCodeCannotBeUsedAgain() {
        Account customer = BD360TestData.createCustomer('Priya', 'Sharma', 'Priority');
        StepUpVerificationService.OtpResult sent = StepUpVerificationService.createOtp(customer.Id, 'Card Block');
        StepUpVerificationService.verifyOtp(sent.otpId, StepUpVerificationService.lastCodeSent);
        Case anyCase = new Case(Subject = 'test', AccountId = customer.Id);
        insert anyCase;

        Test.startTest();
        StepUpVerificationService.markUsed(sent.otpId, anyCase.Id);
        Test.stopTest();

        System.assertEquals(false, StepUpVerificationService.isVerified(sent.otpId, customer.Id, 'Card Block'));
        System.assertEquals(false, StepUpVerificationService.isVerified(null, customer.Id, 'Card Block'));
    }

    @isTest
    static void customerWithoutEmailGetsAClearError() {
        Id personType = [SELECT Id FROM RecordType WHERE SobjectType = 'Account' AND IsPersonType = true LIMIT 1].Id;
        Account noEmail = new Account(RecordTypeId = personType, LastName = 'NoEmail');
        insert noEmail;

        Test.startTest();
        try {
            StepUpVerificationService.sendOtp('Card Block', noEmail.Id);
            System.assert(false, 'An error was expected');
        } catch (AuraHandledException error) {
            System.assert(error.getMessage().contains('no email'), error.getMessage());
        }
        Test.stopTest();
    }
}
