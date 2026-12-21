# BankDesk360 – Architecture

BankDesk360 is built on Salesforce Financial Services Cloud for **Nexora Bank** (fictional, synthetic data).
This page explains how the parts fit together. For setup, see the [README](README.md).

## Overview

```mermaid
flowchart LR
    subgraph Channels
        G[Public website<br/>guest]
        P[Net Banking portal<br/>logged-in customer]
        O[Staff console<br/>officers and agents]
        C[Chat – Agentforce<br/>Nexora Bank Assistant]
        M[Nexora Pay<br/>mobile app]
    end

    subgraph Onboarding
        A[ApplicationForm<br/>+ Applicant + Product]
        K[KYC<br/>simulator / TruID]
        R[Risk rating<br/>Risk_Rule__mdt]
        AP[Approval<br/>Officer / Manager / Compliance]
        S[Customer setup<br/>Person Account, Financial Account,<br/>card, portal user]
    end

    subgraph Servicing
        SR[Service request Case]
        SLA[Entitlements<br/>+ milestones]
        E[Escalation<br/>+ alerts]
    end

    G -->|Open an Account| A
    O -->|New Application| A
    A -->|Status = Submitted| K --> R --> AP -->|Approved| S
    S --> P
    P -->|Card block, fee dispute,<br/>address change, statement,<br/>debit card| SR
    C --> SR
    SR --> SLA --> E
    M -->|REST| P
    K -. callout .-> T[(TruID API)]
    E -. callout .-> SL[(Slack)]
    SR -. callout .-> W[(WhatsApp / Twilio)]
```

## 1. Account opening

| Step | How it works |
|---|---|
| Officer entry | Screen flow `BD360_New_Application`: product choice, personal details, PAN / Aadhaar, document upload, Terms & Conditions. Duplicate check on identity number. |
| Public entry | Screen flow `BD360_Open_Account_Guest` on the website. The guest saves a draft, then publishes the `BD360_Portal_Submission__e` platform event. `BD360PortalSubmissionTrigger` → `PortalSubmissionHandler` submits it as an internal user, so the guest never reads or updates records. |
| Eligibility | `AgeRule` (18+, minimum age in `BD360_Setting__mdt`), `OccupationRule`, `TermsService` (accepted version and time stored on the application). |
| Submit → KYC | Record-triggered flow `BD360_Application_Submitted` runs when Status = Submitted and calls `KycService` (simulator) or `TruIdKycService` (TruID), depending on `TruID_Setting__mdt`. |
| Risk rating | `RiskRatingService` adds points from `Risk_Rule__mdt` (KYC result, employment, deposit amount) and sets a band: Priority < Personal < Private < Premium. |
| Approval | Three ApplicationForm approval processes route by band: Officer, Manager or Compliance queue. `BD360_Application_Stamps` records who decided and when. |
| Customer setup | `BD360_Application_Approved` → `CustomerSetupService` creates the Person Account, Financial Account and opening transaction in one all-or-nothing step (savepoint/rollback), then `PortalUserSetupJob` creates the portal user. |
| Outcome email | `BD360_Application_Outcome_Email` on Approved, Rejected or Documents Requested. |

### KYC options

| Route | Classes | Switch |
|---|---|---|
| Simulator (default) | `KycService`, `MockKycService` | `TruID_Setting__mdt.Use_TruID__c = false` |
| TruID document OCR | `TruIdKycService`, `TruIdOcrClient`, `TruIdDocumentFinder` | `Use_TruID__c = true` |
| TruID DigiLocker | `TruIdDigiLockerService`, `TruIdDigiLockerClient`, flows `BD360_DigiLocker_*` | `Use_DigiLocker__c = true` |
| TruID Aadhaar OKYC | `TruIdOkycService`, flow `BD360_TruID_OKYC` | settings record |

Every callout writes an `Integration_Log__c` row (`IntegrationLogger`) with a redacted request and response.
Retryable failures (408, 429, 5xx, timeout, "not final" results) are retried by the `TruIdKycRetryJob`
Queueable, at most 3 times (`Retry_Count__c`, enforced by a validation rule). After that the application
goes to Manual Review. Only masked PAN and the last 4 digits of Aadhaar are stored.

For demos without a TruID subscription, `MockTruId*` classes expose a mock TruID REST API inside the
same org (`TruID_Mock` Named Credential).

## 2. Net Banking portal

Experience Cloud LWR site `Nexora_Bank1` (network "Nexora Bank").

| Area | Components |
|---|---|
| Public website | `nxSiteHeader`, `nxHeroCarousel`, `nxProductCards`, `nxCardPromo`, `nxLoanCalculator`, `nxStoryCards`, `nxSafetyBanner`, `nxSiteFooter`, `nxApplyPage`, `nxTrackApplication`, `bd360Terms` |
| Login | `nxLoginPanel` (`NexoraLoginController`), `nxPasswordGate` (first-login password change, `PortalPasswordService`), `nxIdleTimeout` |
| Dashboard | `nxPortalHeader`, `nxPortalHome`, `portalAccountSummary`, `nxTransactionList`, `nxQuickServices`, `nexoraStatementPdf` |
| Service requests | `requestCatalog`, `requestStatus` → flow `BD360_Create_Service_Case` |
| Profile and help | `nxPortalProfile`, `nxHelpCenter`, `nxChatButton` |
| Payments | `bd360MakePayment` (`PaymentService`), `nexoraPayQr` (`NexoraPayService`) |
| Shared styling | `nexoraTheme`, `nxStyles`, `NexoraSiteAssets` static resource (brand tokens, fonts) |

Data access: `PortalDataController` and `NexoraPortalController` always filter by the logged-in user's
account, with OWD Private and a sharing set, so a customer sees only their own records.

## 3. Service requests and SLA

| Request | Approval | Notes |
|---|---|---|
| Card block | – | OTP step-up (`StepUpVerificationService`, `OTP_Verification__c`, hashed code) |
| Fee dispute | `BD360_Fee_Reversal` above the agent limit (`Fee_Reversal_Limit__mdt`) | `BD360_Fee_Reversal_Check` |
| Address change | `BD360_Address_Change_Standard` / `_Enhanced` | OTP step-up, `AddressChangeService` |
| Statement | `BD360_Long_Statement` for long periods | `StatementService`, `LongStatementService` |
| Debit card | Case approval | `BD360_Case_After_Approval` → `CardIssueService` creates a masked `IssuedCard` |

Request types are configured in `Request_Type_Config__mdt`. Each type has an entitlement process with
milestones (`CaseMilestoneService`). Breaches create `Case_Escalation__c` rows (`BD360_Case_Escalate`) and alerts
(custom notification, Slack via `SlackAlertService`). Staff use the case cockpit LWCs (`nexoraCaseCockpit`,
`nexoraCaseMilestones`, `nexoraCaseActions`, `nexoraCaseResolution`) and the Summarize Case action
(`CaseSummaryService`).

## 4. Agentforce assistant

Agent **Nexora Bank Assistant** is defined in Agent Script (`aiAuthoringBundles/Nexora_Bank_Assistant`).

- **Router:** greets the user and picks a subagent.
- **banking_help:** general questions for any visitor (products, documents, eligibility, tracking).
- **Request actions:** `AgentRequestStatusAction`, `AgentCreateRequestAction` – logged-in customer only.
- **escalation:** saves a hand-over case (`AgentHandoverCaseAction`) and transfers to a person.

Identity comes from the verified portal login (`ChatIdentityService`, `ChatTokenService`, `nexoraChatIdentity`),
never from what the user types. Guardrails: the agent never approves, reverses fees, blocks cards, changes
addresses or discusses another customer.

Channels: Messaging for In-App and Web (`BD360_Portal_Chat`, `BD360_NetBanking_Chat`), routed by the
Omni-Channel flows `BD360_Chat_Inbound` and `BD360_Chat_Escalate`, with the `BD360_Chat_Support` queue as fallback.
WhatsApp notifications use `WhatsAppService` (Twilio Named Credential).

## 5. Security model

| Layer | Setup |
|---|---|
| Roles | Onboarding Officer, Service Agent, Team Lead, Service Manager, Compliance |
| Queues | Onboarding Officers, Compliance, Account Services, Card Services, Team Leads, Service Managers, Chat Support |
| Permission sets | One per persona (`BD360_Onboarding_Officer`, `BD360_Service_Agent`, `BD360_Team_Lead_Manager`, `BD360_Compliance`, `BD360_Manager_Reporting`, `BD360_Admin`), plus `BD360_Portal_Customer`, `BD360_Agent_Actions`, `BD360_Chat_Agent` and callout permission sets |
| Sensitive data | Risk rating is visible to compliance, team leads and managers only; service agents see a derived Service Flag (`Service_Flag_Map__mdt`). PAN is masked, only the last 4 digits of Aadhaar are stored, and card numbers are masked. |
| Secrets | Named Credentials + External Credentials (`BD360_TruID`, `BD360_Slack`, `BD360_Twilio`). Values are entered in Setup, never in source. |
| Guest user | Inserts only through `PortalApplicationService` (validated input, PDF/JPG/PNG up to 3 MB). |

## 6. Configuration without code

| Custom metadata | Controls |
|---|---|
| `BD360_Setting__mdt` | Minimum age and general settings |
| `Risk_Rule__mdt` | Risk points and band limits |
| `Service_Flag_Map__mdt` | Risk band → Service Flag |
| `Request_Type_Config__mdt` | Service request types, queues, SLA |
| `Fee_Reversal_Limit__mdt` | Agent limit for fee reversals |
| `Terms_Version__mdt` | Versioned Terms & Conditions text |
| `TruID_Setting__mdt`, `Mock_TruID_Setting__mdt` | KYC route, endpoints, retry rules |
| `Slack_Setting__mdt`, `WhatsApp_Setting__mdt` | Alert and messaging switches |

## 7. Reporting

23 reports in `BD360_Reports` and 5 dashboards in `BD360_Dashboards`: `BankDesk360_Lifecycle`,
Onboarding and Risk, Service and SLA, Customers and Channels, and Integration Health.

## 8. Payments add-on (`bd360-payments/`)

- `PaymentService`: one payment = ownership and balance check, a debit transaction and a balance update.
  Used by the portal (`PaymentController`, `bd360MakePayment`) and by a REST API (`PaymentRestService`).
  QR payments between Nexora Bank customers are in the main package (`NexoraPayService`).
- `react-app/` and `web-test/`: a small React client for the REST API.
- `android-app/`: a Capacitor Android app (Nexora Pay) that signs in through the Experience site.

## 9. Testing

- Apex: every class has a `*Test` class with mocks for all callouts (`KycCalloutMock`, `TruIdCalloutMock`,
  `TruIdDigiLockerMock`).
- LWC: Jest tests in each component's `__tests__` folder (`npm run test:unit`).

## Screenshots

Public pages of the Nexora Bank site. All data is synthetic.

| | |
|---|---|
| **Home page**<br/>![Home page](screenshots/01-home.png) | **Open an Account form**<br/>![Open an Account](screenshots/02-open-account.png) |
| **Net Banking login**<br/>![Login](screenshots/03-login.png) | **Track an application**<br/>![Track application](screenshots/04-track-application.png) |
| **Help & Support**<br/>![Help](screenshots/05-help.png) | |
