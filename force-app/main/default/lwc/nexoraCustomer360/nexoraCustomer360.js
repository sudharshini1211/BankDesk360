// nexoraCustomer360 - "Customer 360" at the top of the BD360 Customer (Account) record page (staff only).
// One view of the customer: profile + risk, totals, accounts with balances, debit cards,
// latest transactions and open service requests.
// Data (no new Apex, nothing changed in Apex):
//   - getRecord: the customer's own fields (respects field-level security, BD360 fields are optional)
//   - PortalDataController.getMySummary / getMyTransactions: the staff-preview methods
//     (internal user = previewed account)
//   - getRelatedListRecords: the customer's cases
import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import { getRelatedListRecords } from 'lightning/uiRelatedListApi';
import getMySummary from '@salesforce/apex/PortalDataController.getMySummary';
import getMyTransactions from '@salesforce/apex/PortalDataController.getMyTransactions';
import { formatInr } from 'c/nexoraFormat';

import NAME from '@salesforce/schema/Account.Name';
import EMAIL from '@salesforce/schema/Account.PersonEmail';
import PHONE from '@salesforce/schema/Account.Phone';
import CITY from '@salesforce/schema/Account.PersonMailingCity';
import CUSTOMER_SINCE from '@salesforce/schema/Account.Customer_Since__c';
import RISK from '@salesforce/schema/Account.Risk_Rating__c';
import RISK_REASON from '@salesforce/schema/Account.Risk_Reason__c';
import SERVICE_FLAG from '@salesforce/schema/Account.Service_Flag__c';
import WHATSAPP from '@salesforce/schema/Account.WhatsApp_Opt_In__c';
import SOURCE_APP_ID from '@salesforce/schema/Account.Source_Application__c';
import SOURCE_APP_NAME from '@salesforce/schema/Account.Source_Application__r.Name';

const OPTIONAL = [EMAIL, PHONE, CITY, CUSTOMER_SINCE, RISK, RISK_REASON, SERVICE_FLAG, WHATSAPP, SOURCE_APP_ID, SOURCE_APP_NAME];
const CASE_FIELDS = ['Case.Id', 'Case.CaseNumber', 'Case.Status', 'Case.Subject', 'Case.IsClosed', 'Case.CreatedDate', 'Case.RecordType.Name'];

// Customer level (10 Dec): Personal < Priority < Premium; Premium is reviewed at L2
const RISK_TONE = { Personal: 'good', Priority: 'wait', Premium: 'orange' };
const CASE_TONE = { New: 'info', Working: 'info', Escalated: 'wait', Closed: 'good' };
const CARD_TONE = { Active: 'good', Issued: 'good', Blocked: 'bad' };

// "•••• 4321" - never show a full account number
export function maskTail(value) {
    const text = String(value || '').replace(/\s/g, '');
    return text ? '•••• ' + text.slice(-4) : '••••';
}

export default class NexoraCustomer360 extends NavigationMixin(LightningElement) {
    @api recordId; // given automatically by the record page

    @wire(getRecord, { recordId: '$recordId', fields: [NAME], optionalFields: OPTIONAL })
    customer;

    @wire(getMySummary, { previewAccountId: '$recordId' })
    summary;

    @wire(getMyTransactions, { previewAccountId: '$recordId', fromDate: null, toDate: null, maxRows: 5 })
    transactions;

    @wire(getRelatedListRecords, { parentRecordId: '$recordId', relatedListId: 'Cases', fields: CASE_FIELDS, sortBy: ['-Case.CreatedDate'], pageSize: 20 })
    cases;

    value(field) {
        return getFieldValue(this.customer.data, field);
    }

    // ---- Profile ----
    get hasCustomer() { return Boolean(this.customer && this.customer.data); }
    get customerError() { return this.customer && this.customer.error ? 'Could not load the customer.' : null; }
    get name() { return this.value(NAME); }
    get initials() {
        return (this.name || '?').split(' ').filter((part) => part).slice(0, 2).map((part) => part[0].toUpperCase()).join('');
    }
    get email() { return this.value(EMAIL); }
    get phone() { return this.value(PHONE); }
    get city() { return this.value(CITY); }
    get customerSince() { return this.value(CUSTOMER_SINCE); }
    get riskRating() { return this.value(RISK); }
    get riskReason() { return this.value(RISK_REASON); }
    get riskClass() { return 'nx3-pill nx3-pill_' + (RISK_TONE[this.riskRating] || 'neutral'); }
    get enhancedChecks() { return this.value(SERVICE_FLAG) === 'Enhanced checks'; }
    get whatsApp() { return this.value(WHATSAPP) === true; }
    get sourceAppName() { return this.value(SOURCE_APP_NAME); }
    get sourceAppId() { return this.value(SOURCE_APP_ID); }

    // ---- Accounts and cards (existing staff-preview Apex) ----
    get summaryData() { return this.summary && this.summary.data ? this.summary.data : null; }
    get summaryLoading() { return !this.summary || (!this.summary.data && !this.summary.error); }

    get accounts() {
        const rows = this.summaryData ? this.summaryData.accounts || [] : [];
        return rows.map((row, index) => ({
            key: row.id,
            id: row.id,
            name: row.name,
            type: row.accountType || 'Account',
            masked: maskTail(row.accountNumber),
            balance: formatInr(row.balance),
            isNegative: Number(row.balance) < 0,
            balanceClass: Number(row.balance) < 0 ? 'nx3-amount nx3-amount_debit' : 'nx3-amount',
            style: '--i:' + index
        }));
    }
    get hasAccounts() { return this.accounts.length > 0; }
    get accountCount() { return this.accounts.length; }

    get totalBalance() {
        const rows = this.summaryData ? this.summaryData.accounts || [] : [];
        return formatInr(rows.reduce((sum, row) => sum + (Number(row.balance) || 0), 0));
    }

    get cards() {
        const rows = this.summaryData ? this.summaryData.cards || [] : [];
        return rows.map((row, index) => ({
            key: row.id,
            id: row.id,
            masked: '•••• •••• •••• ' + String(row.maskedNumber || '').slice(-4),
            status: row.status || 'Unknown',
            pillClass: 'nx3-pill nx3-pill_' + (CARD_TONE[row.status] || 'neutral'),
            cardClass: 'nx3-card' + (row.status === 'Blocked' ? ' nx3-card_blocked' : ''),
            expiry: row.expiryDate,
            style: '--i:' + index
        }));
    }
    get hasCards() { return this.cards.length > 0; }
    get activeCardCount() { return this.cards.filter((card) => card.status !== 'Blocked').length; }

    // ---- Transactions ----
    get transactionRows() {
        const rows = this.transactions && this.transactions.data ? this.transactions.data : [];
        return rows.map((row, index) => ({
            key: row.id,
            date: row.transactionDate,
            description: row.description || 'Transaction',
            account: row.accountName,
            amount: (row.isCredit ? '+ ' : '− ') + formatInr(row.amount),
            amountClass: row.isCredit ? 'nx3-amount nx3-amount_credit' : 'nx3-amount nx3-amount_debit',
            isFee: row.isFee === true,
            style: '--i:' + index
        }));
    }
    get hasTransactions() { return this.transactionRows.length > 0; }

    // ---- Cases ----
    get caseRows() {
        const records = this.cases && this.cases.data ? this.cases.data.records : [];
        return records.map((record) => {
            const f = record.fields;
            const status = f.Status.value;
            const type = f.RecordType && f.RecordType.value ? f.RecordType.value.fields.Name.value : 'Service request';
            return {
                key: f.Id.value,
                id: f.Id.value,
                number: f.CaseNumber.value,
                subject: f.Subject.value || type,
                type,
                status,
                isClosed: f.IsClosed.value === true,
                pillClass: 'nx3-pill nx3-pill_' + (CASE_TONE[status] || 'neutral')
            };
        });
    }
    get openCases() {
        return this.caseRows.filter((row) => !row.isClosed).map((row, index) => ({ ...row, style: '--i:' + index }));
    }
    get hasOpenCases() { return this.openCases.length > 0; }
    get openCaseCount() { return this.openCases.length; }
    get escalatedCount() { return this.openCases.filter((row) => row.status === 'Escalated').length; }

    // Tile tones
    get requestsTileClass() { return 'nx3-tile' + (this.escalatedCount > 0 ? ' nx3-tile_wait' : ''); }

    // ---- Navigation ----
    openRecord(event) {
        event.preventDefault();
        const recordId = event.currentTarget.dataset.recordId;
        this[NavigationMixin.Navigate]({ type: 'standard__recordPage', attributes: { recordId, actionName: 'view' } });
    }

    // Whole rows are links: Enter or Space opens them too (keyboard users)
    handleRowKey(event) {
        if (event.key === 'Enter' || event.key === ' ') {
            this.openRecord(event);
        }
    }
}
