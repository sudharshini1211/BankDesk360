# BankDesk360 for Nexora Bank

A Salesforce Financial Services Cloud proof of concept for **Nexora Bank**, a fictional bank.
All data is synthetic.

BankDesk360 follows a customer through one connected flow: online application, KYC check,
risk-based approval, automatic customer setup, a net-banking portal, SLA-tracked service requests,
and an Agentforce assistant.

## Features

- **Account opening:** officer screen flow and a public "Open an Account" form on the Experience site,
  with the 18+ age rule, duplicate check, PAN / Aadhaar upload and Terms & Conditions acceptance.
- **KYC:** simulator by default; optional TruID OCR and DigiLocker routes behind feature switches
  (`TruID_Setting__mdt`), with integration logging and a retry limit of 3.
- **Risk rating and approval:** rule-based rating (`Risk_Rule__mdt`) routes each application to the right
  approval queue; the decision and approver are recorded.
- **Customer setup:** on approval, creates a Person Account, Financial Account, opening transaction and portal
  user in one all-or-nothing step.
- **Net Banking portal (LWR):** dashboard, accounts, transactions, cards, statements, payments and Nexora Pay (QR).
  Each customer sees only their own data.
- **Service requests:** card block, fee dispute, address change, statement and debit card requests, with OTP
  step-up for sensitive actions, approvals, entitlements, milestones and escalation.
- **Agentforce:** "Nexora Bank Assistant" agent (`aiAuthoringBundles/`) with request-status and create-request
  actions, embedded in the portal through Messaging for In-App and Web.
- **Reporting:** reports and the `BankDesk360_Lifecycle` dashboard.

See [ARCHITECTURE.md](ARCHITECTURE.md) for the design and screenshots.

## Project structure

| Path | Contents |
|---|---|
| `force-app/main/default` | Main package: Apex, LWC, flows, objects, permission sets, Experience site, agent |
| `org-setup/` | Org-level sharing settings (separate package directory) |
| `bd360-payments/` | Payments add-on: Apex + LWC, a React web test client and a Capacitor Android app |
| `scripts/apex/` | Anonymous Apex for setup and demo data (personas, portal users, seed and scenario data) |
| `scripts/sla-v2/` | Entitlement process metadata (version 2, SLA in hours) |
| `jest-stubs/` | Stubs used by the LWC Jest tests |

## Design rules

- No record triggers. Record-triggered flows call `@InvocableMethod` Apex. The only Apex trigger listens to the
  `BD360_Portal_Submission__e` platform event (public form submissions).
- No OmniStudio for guided forms. Screen flows and LWC are used instead.
- Beginner-friendly, commented code; every Apex class has a test class.
- Secrets are never stored in source. Named Credential principal values are entered in Setup.

## Getting started

Prerequisites: Salesforce CLI, Node.js, and a Financial Services Cloud org with Person Accounts,
Experience Cloud and Agentforce enabled.

```bash
npm install
sf org login web --alias bd360
sf project deploy start --source-dir force-app --target-org bd360 --test-level RunLocalTests
sf project deploy start --source-dir org-setup --target-org bd360
sf apex run --file scripts/apex/bd360-create-personas.apex --target-org bd360
sf apex run --file scripts/apex/bd360-seed.apex --target-org bd360
```

Before the first deploy, replace these placeholders with usernames and addresses from your own org:

| File | Placeholder |
|---|---|
| `networks/Nexora Bank.network-meta.xml` | `noreply@nexorabank.example` (site email sender) |
| `queues/BD360_Chat_Support.queue-meta.xml` | `admin@nexorabank.example.bd360` (queue member) |
| `platformEventSubscriberConfigs/BD360_Portal_Submission_Config...xml` | `admin@nexorabank.example.bd360` (run-as user) |
| Email templates, agent, site, CORS/CSP, branding sets, mobile app | `your-site.my.site.com`, `your-site.my.salesforce-sites.com`, `your-org.lightning.force.com` (your org's domains) |

Then publish the agent and the site:

```bash
sf agent publish authoring-bundle --api-name Nexora_Bank_Assistant --target-org bd360
sf community publish --name "Nexora Bank Portal" --target-org bd360
```

## Tests

```bash
npm run lint
npm run test:unit
sf apex run test --target-org bd360 --code-coverage --result-format human --wait 20
```

## Contributors

See the [project contributors](https://github.com/Meiyazhagan03/BankDesk360/graphs/contributors) on GitHub.


## License

Released under the [MIT License](LICENSE). Copyright (c) 2026 Meiyazhagan B.

Third-party files keep their own licenses:

| File | License |
|---|---|
| `staticresources/NexoraJsPdf` (jsPDF) | MIT |
| `staticresources/NexoraSiteAssets/fonts` (Inter, Plus Jakarta Sans) | SIL Open Font License 1.1 (license files included) |

## Disclaimer

Nexora Bank is fictional. This project is a demo with synthetic data. It is not a real banking service
and the included terms are not legal advice.
