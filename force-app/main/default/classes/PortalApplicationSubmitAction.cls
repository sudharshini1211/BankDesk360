/**
 * PortalApplicationSubmitAction
 * Flow action "Nexora: Submit website application" - last step ("Review & submit") of the guest screen flow
 * BD360_Open_Account_Guest. Checks the declaration and hands the application to the normal submit
 * (PortalApplicationService.submitWithDeclaration: both documents needed, token ended, platform event fired so the
 * system flow sets Status = Submitted and KYC, risk rating and approval routing run as for officer applications).
 */
public with sharing class PortalApplicationSubmitAction {

    public class Request {
        @InvocableVariable(label='Application Id' required=true) public String applicationId;
        @InvocableVariable(label='Upload token' required=true) public String uploadToken;
        @InvocableVariable(label='Declaration accepted') public Boolean declarationAccepted;
    }

    public class Result {
        @InvocableVariable(label='Success') public Boolean isSuccess = false;
        @InvocableVariable(label='Reference number') public String reference;
        @InvocableVariable(label='Error message') public String errorMessage;
    }

    @InvocableMethod(label='Nexora: Submit website application'
        description='Checks the declaration and submits the website application (BD360_Open_Account_Guest).'
        category='BankDesk360')
    public static List<Result> submit(List<Request> requests) {
        List<Result> results = new List<Result>();
        for (Request request : requests) {
            Result result = new Result();
            try {
                Id applicationId = String.isBlank(request.applicationId) ? null : Id.valueOf(request.applicationId);
                result.reference = PortalApplicationService.submitWithDeclaration(applicationId, request.uploadToken, request.declarationAccepted);
                result.isSuccess = true;
            } catch (Exception error) {
                result.errorMessage = error instanceof StringException
                    ? 'Your session has ended. Please start the application again.'
                    : error.getMessage();
            }
            results.add(result);
        }
        return results;
    }
}
