/**
 * RiskRatingService
 * Jira: BBB-20 (Rule-based risk rating), BBB-30 (routing starts after the rating is saved)
 *
 * What it does (changed 10 Dec, user decision - the level now comes from money, not from points):
 *   1. Occupation rules (OccupationRule): Employment Type from the occupation, and an opening deposit of
 *      5 crore or more sets PEP_Flag__c = true; so does the occupation Politician or Media Person (10 Dec).
 *   2. Adds up risk points with the rules in custom metadata Risk_Rule__mdt (KYC result, PEP flag,
 *      employment type, expected deposit). The points are kept for information in Risk_Reason__c.
 *   3. Level (Risk_Rating__c) from the OPENING DEPOSIT (CustomerLevelService.levelFor):
 *      Personal below Rs 5 lakh -> Priority Rs 5 lakh to below 1 crore -> Premium 1 crore and above.
 *   4. Review level: L2 for Premium, PEP or KYC result other than Match; otherwise L1.
 *   5. Saves everything, sets Status = Under Review and submits the application for approval.
 *      Two approval processes pick it up by Review_Level__c: L1 -> Onboarding Officers, L2 -> Compliance.
 *
 * Why Apex and not Flow: looping over a list of rule records and adding points is
 * much easier to read (and test) in a few lines of Apex.
 */
public with sharing class RiskRatingService {

    public class Request {
        @InvocableVariable(label='Application Form Id' required=true)
        public Id applicationId;
    }

    @InvocableMethod(label='BD360: Calculate Risk Rating' description='Recalculates the risk rating for applications that already have a KYC result.')
    public static void calculate(List<Request> requests) {
        Set<Id> applicationIds = new Set<Id>();
        for (Request request : requests) {
            applicationIds.add(request.applicationId);
        }
        rateApplications(applicationIds);
    }

    public static void rateApplications(Set<Id> applicationIds) {
        List<Risk_Rule__mdt> rules = new List<Risk_Rule__mdt>();
        for (Risk_Rule__mdt rule : Risk_Rule__mdt.getAll().values()) {
            if (rule.Active__c) {
                rules.add(rule);
            }
        }

        List<ApplicationForm> applications = [
            SELECT Id, KYC_Status__c, KYC_Result__c, PEP_Flag__c, Employment_Type__c, Expected_Monthly_Deposit__c, Occupation__c
            FROM ApplicationForm
            WHERE Id IN :applicationIds AND KYC_Status__c = 'Completed'
        ];

        // Opening deposit of each application (it decides the level at onboarding)
        Map<Id, Decimal> depositByApp = new Map<Id, Decimal>();
        for (ApplicationFormProduct chosen : [
            SELECT ApplicationFormId, Opening_Deposit__c FROM ApplicationFormProduct WHERE ApplicationFormId IN :applicationIds
        ]) {
            depositByApp.put(chosen.ApplicationFormId, chosen.Opening_Deposit__c);
        }

        for (ApplicationForm application : applications) {
            Decimal deposit = depositByApp.get(application.Id) == null ? 0 : depositByApp.get(application.Id);
            List<String> reasons = new List<String>();

            // 1. Occupation rules
            if (String.isBlank(application.Employment_Type__c) && String.isNotBlank(application.Occupation__c)) {
                application.Employment_Type__c = OccupationRule.employmentFor(application.Occupation__c);
            }
            if (OccupationRule.isPepByOccupation(application.Occupation__c) && application.PEP_Flag__c != true) {
                application.PEP_Flag__c = true;
                reasons.add('PEP set automatically: occupation ' + application.Occupation__c);
            } else if (OccupationRule.isPepByDeposit(deposit) && application.PEP_Flag__c != true) {
                application.PEP_Flag__c = true;
                reasons.add('PEP set automatically: opening deposit of 5 crore or more');
            }

            // 2. Risk points (information)
            Integer points = addPoints(application, rules, reasons);

            // 3. + 4. Level from the opening deposit, then the review level
            application.Risk_Points__c = points;
            application.Risk_Rating__c = CustomerLevelService.levelFor(deposit);
            application.Review_Level__c = CustomerLevelService.reviewLevelFor(application.Risk_Rating__c, application.PEP_Flag__c, application.KYC_Result__c);
            application.Risk_Reason__c = IntegrationLogger.shorten('Level ' + application.Risk_Rating__c + ' from opening deposit Rs ' + deposit.format()
                + '; review ' + application.Review_Level__c + '. Risk points: ' + points + ' (' + String.join(reasons, '; ') + ')', 1000);
            application.Status__c = 'Under Review';
        }

        update applications;
        submitForApproval(applications);
    }

    /** Adds the points of every matching rule and writes "rule +points" into reasons. */
    @TestVisible
    private static Integer addPoints(ApplicationForm application, List<Risk_Rule__mdt> rules, List<String> reasons) {
        Integer points = 0;
        for (Risk_Rule__mdt rule : rules) {
            Integer rulePoints = rule.Points__c == null ? 0 : rule.Points__c.intValue();
            Boolean applies = false;

            if (rule.Rule_Category__c == 'KYC Result') {
                applies = rule.Input_Value__c == application.KYC_Result__c;
            } else if (rule.Rule_Category__c == 'PEP') {
                applies = application.PEP_Flag__c == true;
            } else if (rule.Rule_Category__c == 'Employment') {
                // No employment type entered counts as "Unknown"
                String employment = String.isBlank(application.Employment_Type__c) ? 'Unknown' : application.Employment_Type__c;
                applies = rule.Input_Value__c == employment;
            } else if (rule.Rule_Category__c == 'Deposit') {
                Decimal limitAmount = Decimal.valueOf(rule.Input_Value__c);
                applies = application.Expected_Monthly_Deposit__c != null && application.Expected_Monthly_Deposit__c > limitAmount;
            }

            if (applies) {
                points += rulePoints;
                reasons.add(rule.MasterLabel + ' +' + rulePoints);
            }
        }
        return points;
    }

    /**
     * Submits each application to the approval process. allOrNone = false, so if no approval
     * process is active yet the rating is still saved (the error is only written to the debug log).
     */
    private static void submitForApproval(List<ApplicationForm> applications) {
        if (applications.isEmpty()) {
            return;
        }
        List<Approval.ProcessSubmitRequest> submitRequests = new List<Approval.ProcessSubmitRequest>();
        for (ApplicationForm application : applications) {
            Approval.ProcessSubmitRequest submitRequest = new Approval.ProcessSubmitRequest();
            submitRequest.setObjectId(application.Id);
            submitRequest.setComments('Submitted automatically after KYC and risk rating.');
            submitRequests.add(submitRequest);
        }
        try {
            List<Approval.ProcessResult> results = Approval.process(submitRequests, false);
            List<Id> submitted = new List<Id>();
            for (Approval.ProcessResult result : results) {
                if (result.isSuccess()) {
                    submitted.add(result.getEntityId());
                } else {
                    System.debug(LoggingLevel.WARN, 'Approval submit failed: ' + result.getErrors());
                }
            }
            // Also tell the approvers in Slack (#nexora-approvals); does nothing while Slack is off
            SlackApprovalAlertService.notifyLater(submitted);
        } catch (Exception error) {
            System.debug(LoggingLevel.WARN, 'Approval submit failed: ' + error.getMessage());
        }
    }
}
