/**
 * StepUpVerificationService
 * Jira: BBB-44 (block lost card "after the extra check"), BBB-46 (address change), BBB-11 (OTP object)
 *
 * A mock one-time password (OTP) for sensitive requests:
 *   1. sendOtp()  - makes a 6-digit code, stores only its SHA-256 hash in OTP_Verification__c,
 *                   and emails the code to the customer's email on file (expires after N minutes).
 *   2. verifyOtp() - the customer types the code; we hash it and compare. 3 wrong tries = Failed.
 *   3. isVerified() - ServiceRequestService checks this before creating the case.
 * The plain code is never saved anywhere. A real bank would send an SMS; the plan accepts email for the POC.
 */
public without sharing class StepUpVerificationService {

    @TestVisible
    private static String lastCodeSent; // lets tests type the right code

    public class OtpResult {
        @AuraEnabled public Id otpId;
        @AuraEnabled public String sentTo;
        @AuraEnabled public Integer validMinutes;
    }

    @AuraEnabled
    public static OtpResult sendOtp(String purpose, Id previewAccountId) {
        try {
            return createOtp(PortalDataController.getCustomerId(previewAccountId), purpose);
        } catch (Exception error) {
            throw auraError(error.getMessage());
        }
    }

    public static OtpResult createOtp(Id customerId, String purpose) {
        if (customerId == null) {
            throw new OtpException('No customer found.');
        }
        Account customer = [SELECT Id, FirstName, PersonEmail, PersonContactId FROM Account WHERE Id = :customerId];
        if (String.isBlank(customer.PersonEmail)) {
            throw new OtpException('We have no email address on file to send the code to.');
        }

        BD360_Setting__mdt setting = BD360_Setting__mdt.getInstance('Default');
        Integer minutes = (setting != null && setting.OTP_Valid_Minutes__c != null) ? setting.OTP_Valid_Minutes__c.intValue() : 5;

        // 6-digit random code, for example 042917
        String code = String.valueOf(Math.mod(Math.abs(Crypto.getRandomInteger()), 1000000)).leftPad(6, '0');

        OTP_Verification__c otp = new OTP_Verification__c(
            Account__c = customerId,
            Purpose__c = purpose,
            OTP_hash__c = hashCode(customerId, code),
            Expires_At__c = System.now().addMinutes(minutes),
            Status__c = 'Pending',
            Attempts__c = 0,
            Max_Attempts__c = 3
        );
        insert otp;
        sendCodeByEmail(customer, code, minutes, purpose);
        lastCodeSent = code;

        OtpResult result = new OtpResult();
        result.otpId = otp.Id;
        result.sentTo = maskEmail(customer.PersonEmail);
        result.validMinutes = minutes;
        return result;
    }

    @AuraEnabled
    public static Boolean verifyOtp(Id otpId, String code) {
        OTP_Verification__c otp = [
            SELECT Id, Account__c, OTP_hash__c, Expires_At__c, Status__c, Attempts__c, Max_Attempts__c
            FROM OTP_Verification__c WHERE Id = :otpId
        ];
        // A portal user may only verify their own code
        if (PortalDataController.getCustomerId(otp.Account__c) != otp.Account__c) {
            throw auraError('This code does not belong to you.');
        }
        if (otp.Status__c != 'Pending') {
            return false;
        }
        if (System.now() > otp.Expires_At__c) {
            otp.Status__c = 'Expired';
            update otp;
            return false;
        }

        otp.Attempts__c = (otp.Attempts__c == null ? 0 : otp.Attempts__c) + 1;
        Boolean correct = hashCode(otp.Account__c, code == null ? '' : code.trim()) == otp.OTP_hash__c;
        if (correct) {
            otp.Status__c = 'Verified';
            otp.Verified_At__c = System.now();
        } else if (otp.Attempts__c >= otp.Max_Attempts__c) {
            otp.Status__c = 'Failed';
        }
        update otp;
        return correct;
    }

    /** True only for a verified, unused code of this customer and purpose, verified in the last 15 minutes. */
    public static Boolean isVerified(Id otpId, Id customerId, String purpose) {
        if (otpId == null) {
            return false;
        }
        List<OTP_Verification__c> codes = [
            SELECT Status__c, Account__c, Purpose__c, Case__c, Verified_At__c
            FROM OTP_Verification__c WHERE Id = :otpId
        ];
        if (codes.isEmpty()) {
            return false;
        }
        OTP_Verification__c otp = codes[0];
        return otp.Status__c == 'Verified' && otp.Account__c == customerId && otp.Purpose__c == purpose
            && otp.Case__c == null && otp.Verified_At__c > System.now().addMinutes(-15);
    }

    /** Links the code to the case so it cannot be used again. */
    public static void markUsed(Id otpId, Id caseId) {
        update new OTP_Verification__c(Id = otpId, Case__c = caseId);
    }

    @TestVisible
    private static String hashCode(Id customerId, String code) {
        Blob digest = Crypto.generateDigest('SHA-256', Blob.valueOf(String.valueOf(customerId) + ':' + code));
        return EncodingUtil.convertToHex(digest);
    }

    @TestVisible
    private static String maskEmail(String email) {
        Integer at = email.indexOf('@');
        if (at <= 1) {
            return email;
        }
        return email.left(1) + '*****' + email.substring(at);
    }

    private static void sendCodeByEmail(Account customer, String code, Integer minutes, String purpose) {
        if (NotificationSwitch.isPaused()) {
            return; // a data load has paused all notifications (no template email, no fallback email)
        }
        // Branded template T07 (BD360_OTP_Verification) through EmailService
        if (EmailService.sendOtp(customer, code, purpose)) {
            return;
        }
        // Fallback: the plain-text email, so the customer still gets the code if the template cannot be used
        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        mail.setToAddresses(new List<String>{ customer.PersonEmail });
        mail.setSubject('Your Nexora Bank verification code');
        mail.setPlainTextBody('Dear ' + (customer.FirstName == null ? 'customer' : customer.FirstName) + ',\n\n'
            + 'Your verification code is ' + code + '. It expires in ' + minutes + ' minutes.\n'
            + 'Nexora Bank will never ask you for this code on a call.\n\nNexora Bank');
        try {
            Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail });
        } catch (Exception error) {
            // Usually: Setup > Deliverability is not "All email" (runbook R8)
            IntegrationLogger.logError('OTP Email', null, 'OTP email not sent: ' + error.getMessage());
        }
    }

    private static AuraHandledException auraError(String message) {
        AuraHandledException error = new AuraHandledException(message);
        error.setMessage(message);
        return error;
    }

    public class OtpException extends Exception {}
}
