// Tara approval test, step 3 of 3: Kavya asks for an address change through the shared flow
// BD360_Create_Service_Case (same path as the portal). Her Service Flag is "Enhanced checks", so the case goes to
// approval process BD360_Address_Change_Enhanced -> queue BD360 Team Leads (Tara).
// The OTP step is simulated: a test OTP row is stored as Verified (the customer would type the code in the portal).
Account kavya = [SELECT Id, Service_Flag__c, Risk_Rating__c FROM Account WHERE FirstName = 'Kavya' AND LastName = 'Menon' AND IsPersonAccount = true LIMIT 1];
System.debug('BD360 Kavya: level=' + kavya.Risk_Rating__c + ' flag=' + kavya.Service_Flag__c);

OTP_Verification__c otp = new OTP_Verification__c(Account__c = kavya.Id, Purpose__c = 'Address Change',
    OTP_hash__c = 'test-otp-simulated', Expires_At__c = System.now().addMinutes(5), Status__c = 'Verified',
    Verified_At__c = System.now(), Attempts__c = 1, Max_Attempts__c = 3);
insert otp;

Map<String, Object> inputs = new Map<String, Object>{
    'requestType' => 'Address_Change',
    'accountId' => kavya.Id,
    'otpId' => otp.Id,
    'street' => 'Flat 12B, Lotus Residency, 4th Cross Road, Near City Park',
    'city' => 'Chennai',
    'state' => 'Tamil Nadu',
    'postalCode' => '600020',
    'description' => 'Moving to a new flat (test request for the Team Lead approval).'
};
Flow.Interview caseFlow = Flow.Interview.createInterview('BD360_Create_Service_Case', inputs);
caseFlow.start();
System.debug('BD360 case: success=' + caseFlow.getVariableValue('success') + ' number=' + caseFlow.getVariableValue('caseNumber')
    + ' message=' + caseFlow.getVariableValue('message'));
