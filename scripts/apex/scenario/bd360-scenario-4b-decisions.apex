// Scenario load step 4b (user request, 14 Dec): officer decisions on the step-4a applications, the real way.
//   Approve (approval process)        : Divya Rao, Nandini Joshi -> Person Account, bank account, deposit, portal user
//   Reject (ApplicationDecisionService): Gauri Deshpande (KYC no match), Mohan Reddy (business proof not provided)
//   Request Documents                  : Lakshmi Narayanan (address proof)
// Left pending on purpose: Arnav (Onboarding), Farhan (manual review), Harish (PEP, Compliance), Jayant (Premium, Team Lead).
// Ishita stays Submitted: the KYC service was "down" (simulator F) - the Retry KYC action is the next step.
// Notifications are paused (step 0): no outcome email and no portal welcome email.
Map<String, Id> appIdByPan = new Map<String, Id>();
for (ApplicationForm f : [SELECT Id, Identity_Number__c FROM ApplicationForm
                          WHERE Identity_Number__c IN ('DVRPR5532B', 'NJSPJ4310G', 'GDSPD7754X', 'MRDPR3209E', 'LNRPN2198D')
                          AND Status__c = 'Under Review']) {
    appIdByPan.put(f.Identity_Number__c, f.Id);
}
// approvals
for (String pan : new List<String>{ 'DVRPR5532B', 'NJSPJ4310G' }) {
    if (!appIdByPan.containsKey(pan)) {
        continue;
    }
    List<ProcessInstanceWorkitem> pending = [SELECT Id FROM ProcessInstanceWorkitem
        WHERE ProcessInstance.TargetObjectId = :appIdByPan.get(pan) AND ProcessInstance.Status = 'Pending'];
    if (pending.isEmpty()) {
        continue;
    }
    Approval.ProcessWorkitemRequest decision = new Approval.ProcessWorkitemRequest();
    decision.setWorkitemId(pending[0].Id);
    decision.setAction('Approve');
    decision.setComments('KYC matched, documents verified. Approved.');
    System.debug('DECISION ' + pan + ' approve: ' + Approval.process(decision).getInstanceStatus());
}
// reject / request documents (same code as the officer quick actions)
List<ApplicationDecisionService.Request> decisions = new List<ApplicationDecisionService.Request>();
Map<String, List<String>> plan = new Map<String, List<String>>{
    'GDSPD7754X' => new List<String>{ ApplicationDecisionService.REJECT, 'PAN details do not match the applicant name and date of birth.' },
    'MRDPR3209E' => new List<String>{ ApplicationDecisionService.REJECT, 'Business registration proof not provided after two reminders.' },
    'LNRPN2198D' => new List<String>{ ApplicationDecisionService.REQUEST_DOCUMENTS, 'Please upload a recent address proof (utility bill or rent agreement).' }
};
for (String pan : plan.keySet()) {
    if (!appIdByPan.containsKey(pan)) {
        continue;
    }
    ApplicationDecisionService.Request r = new ApplicationDecisionService.Request();
    r.applicationId = appIdByPan.get(pan);
    r.decision = plan.get(pan)[0];
    r.comment = plan.get(pan)[1];
    decisions.add(r);
}
for (ApplicationDecisionService.Result r : ApplicationDecisionService.decide(decisions)) {
    System.debug('DECISION ' + r.success + ' ' + r.message);
}
