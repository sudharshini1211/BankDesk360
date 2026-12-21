/**
 * PortalApplicationStartAction
 * Flow action "Nexora: Start website application" used by the guest screen flow BD360_Open_Account_Guest
 * (Open an Account page of the Nexora Bank LWR site). Plan story SITE-REBUILD.
 *
 * It only turns the flow's values into a PortalApplicationService.ApplicationInput and calls startDraft,
 * which does every check (18+, PAN / Aadhaar format, duplicate, terms) and creates the Draft application.
 * Errors are returned as text (errorMessage) so the flow can show them on the same screen.
 * Ids are passed as Text: an empty Id input makes a flow fail (see section 11 of PROJECT_DOCUMENTATION.md).
 */
public with sharing class PortalApplicationStartAction {

    /** What the flow sends: the visitor's answers from steps 1-3 of the form. */
    public class Request {
        @InvocableVariable(label='Product Id' required=true) public String productId;
        @InvocableVariable(label='First name' required=true) public String firstName;
        @InvocableVariable(label='Last name' required=true) public String lastName;
        @InvocableVariable(label='Date of birth' required=true) public Date birthDate;
        @InvocableVariable(label='Gender' required=true) public String gender;
        @InvocableVariable(label='Email' required=true) public String email;
        @InvocableVariable(label='Mobile number' required=true) public String phone;
        @InvocableVariable(label='Street' required=true) public String street;
        @InvocableVariable(label='City' required=true) public String city;
        @InvocableVariable(label='State' required=true) public String state;
        @InvocableVariable(label='PIN code' required=true) public String postalCode;
        @InvocableVariable(label='Employment type (old; leave empty when Occupation is given)') public String employmentType;
        @InvocableVariable(label='Occupation') public String occupation;
        @InvocableVariable(label='Opening deposit band (Politician / Media Person)') public String depositBand;
        @InvocableVariable(label='Expected monthly deposit') public Decimal expectedMonthlyDeposit;
        @InvocableVariable(label='Opening deposit') public Decimal openingDeposit;
        @InvocableVariable(label='PAN' required=true) public String panNumber;
        @InvocableVariable(label='Aadhaar number' required=true) public String aadhaarNumber;
        @InvocableVariable(label='Agreed to Terms and KYC check') public Boolean termsAndKycAccepted;
    }

    /** What the flow gets back. */
    public class Result {
        @InvocableVariable(label='Success') public Boolean isSuccess = false;
        @InvocableVariable(label='Application Id') public String applicationId;
        @InvocableVariable(label='Reference number') public String reference;
        @InvocableVariable(label='Upload token') public String uploadToken;
        @InvocableVariable(label='Error message') public String errorMessage;
    }

    @InvocableMethod(label='Nexora: Start website application'
        description='Checks the website form and creates a Draft application (BD360_Open_Account_Guest).'
        category='BankDesk360')
    public static List<Result> start(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            results.add(startOne(request));
        }
        return results;
    }

    private static Result startOne(Request request) {
        Result result = new Result();
        try {
            PortalApplicationService.StartResult started = PortalApplicationService.startDraft(toInput(request));
            result.isSuccess = true;
            result.applicationId = started.applicationId;
            result.reference = started.reference;
            result.uploadToken = started.uploadToken;
        } catch (Exception error) {
            result.errorMessage = error.getMessage();   // already a friendly message from the service
        }
        return result;
    }

    /** Copies the flow values into the service's input. Missing money values count as 0. */
    @TestVisible
    private static PortalApplicationService.ApplicationInput toInput(Request request) {
        PortalApplicationService.ApplicationInput input = new PortalApplicationService.ApplicationInput();
        input.productId = toId(request.productId);
        input.firstName = request.firstName;
        input.lastName = request.lastName;
        input.birthDate = request.birthDate;
        input.gender = request.gender;
        input.email = request.email;
        input.phone = request.phone;
        input.street = request.street;
        input.city = request.city;
        input.state = request.state;
        input.postalCode = request.postalCode;
        input.employmentType = request.employmentType;
        input.occupation = request.occupation;
        input.depositBand = request.depositBand;
        input.expectedMonthlyDeposit = request.expectedMonthlyDeposit == null ? 0 : request.expectedMonthlyDeposit;
        input.openingDeposit = request.openingDeposit == null ? 0 : request.openingDeposit;
        input.panNumber = request.panNumber;
        input.aadhaarNumber = request.aadhaarNumber;
        input.kycConsent = request.termsAndKycAccepted == true;
        input.termsAccepted = request.termsAndKycAccepted == true;
        return input;
    }

    /** Text → Id; blank or not an Id gives null (the service then says "Please fill in: account type"). */
    @TestVisible
    private static Id toId(String value) {
        if (String.isBlank(value)) {
            return null;
        }
        try {
            return Id.valueOf(value.trim());
        } catch (Exception error) {
            return null;
        }
    }
}
