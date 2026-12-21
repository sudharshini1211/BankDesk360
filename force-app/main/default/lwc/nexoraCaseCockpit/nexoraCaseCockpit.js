// nexoraCaseCockpit - "Case cockpit" at the top of the BD360 Case record page (staff only).
// Shows, at one glance: request type, status journey (New -> Working -> Closed, Escalated in amber),
// escalation level, SLA, OTP check, approval status, the request details that matter for this
// request type (card, fee dispute, address, statement), the AI case summary and the resolution.
// No Apex: @wire(getRecord) reads the fields and respects field-level security.
// The BD360 custom fields are "optional fields", so a user without access still sees the panel.
import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import { formatInr } from 'c/nexoraFormat';

import CASE_NUMBER from '@salesforce/schema/Case.CaseNumber';
import STATUS from '@salesforce/schema/Case.Status';
import PRIORITY from '@salesforce/schema/Case.Priority';
import SUBJECT from '@salesforce/schema/Case.Subject';
import ORIGIN from '@salesforce/schema/Case.Origin';
import RECORD_TYPE from '@salesforce/schema/Case.RecordType.Name';
import CONTACT_NAME from '@salesforce/schema/Case.Contact.Name';
// BD360 fields (optional)
import ESCALATION from '@salesforce/schema/Case.Escalation_Level__c';
import SLA_BREACHED from '@salesforce/schema/Case.SLA_Breached__c';
import OTP_VERIFIED from '@salesforce/schema/Case.OTP_Verified__c';
import APPROVAL from '@salesforce/schema/Case.Approval_Status__c';
import CARD_LAST4 from '@salesforce/schema/Case.Card_Last4__c';
import DISPUTED from '@salesforce/schema/Case.Disputed_Amount__c';
import REVERSAL from '@salesforce/schema/Case.Reversal_Amount__c';
import ABOVE_LIMIT from '@salesforce/schema/Case.Above_Agent_Limit__c';
import NEW_ADDRESS from '@salesforce/schema/Case.New_Address__c';
import STATEMENT_FROM from '@salesforce/schema/Case.Statement_From__c';
import STATEMENT_TO from '@salesforce/schema/Case.Statement_To__c';
import SUMMARY from '@salesforce/schema/Case.AI_Case_Summary__c';
import RESOLUTION_NOTES from '@salesforce/schema/Case.Resolution_Notes__c';
import RESOLUTION_HOURS from '@salesforce/schema/Case.Resolution_Hours__c';

const FIELDS = [CASE_NUMBER, STATUS, PRIORITY, SUBJECT, ORIGIN];
const OPTIONAL = [RECORD_TYPE, CONTACT_NAME, ESCALATION, SLA_BREACHED, OTP_VERIFIED, APPROVAL, CARD_LAST4, DISPUTED,
    REVERSAL, ABOVE_LIMIT, NEW_ADDRESS, STATEMENT_FROM, STATEMENT_TO, SUMMARY, RESOLUTION_NOTES, RESOLUTION_HOURS];

// Request types that need the one-time code (OTP) step-up before the case is created
const OTP_TYPES = ['Card Block', 'Address Change'];

// Tile colours
const ESCALATION_TONE = { L1: 'good', L2: 'wait', L3: 'bad' };
const APPROVAL_TONE = { Pending: 'wait', Approved: 'good', Rejected: 'neutral', 'Not Required': 'neutral' };
const PRIORITY_TONE = { High: 'bad', Medium: 'wait', Low: 'good' };

export default class NexoraCaseCockpit extends LightningElement {
    @api recordId; // given automatically by the record page

    @wire(getRecord, { recordId: '$recordId', fields: FIELDS, optionalFields: OPTIONAL })
    caseRecord;

    get hasData() {
        return Boolean(this.caseRecord && this.caseRecord.data);
    }

    get errorMessage() {
        return this.caseRecord && this.caseRecord.error ? 'Could not load the case.' : null;
    }

    value(field) {
        return getFieldValue(this.caseRecord.data, field);
    }

    // ---- Header ----
    get caseNumber() { return this.value(CASE_NUMBER); }
    get status() { return this.value(STATUS) || 'New'; }
    get subject() { return this.value(SUBJECT); }
    get requestType() { return this.value(RECORD_TYPE) || 'Service request'; }
    get customerName() { return this.value(CONTACT_NAME); }
    get origin() { return this.value(ORIGIN); }
    get priority() { return this.value(PRIORITY); }
    get priorityClass() { return 'nxc-pill nxc-pill_' + (PRIORITY_TONE[this.priority] || 'neutral'); }

    // ---- Journey: New -> Working (or Escalated) -> Closed ----
    get journey() {
        const status = this.status;
        const isEscalated = status === 'Escalated';
        const position = { New: 0, Working: 1, Escalated: 1, Closed: 2 }[status];
        const current = position === undefined ? 0 : position;
        const names = ['New', isEscalated ? 'Escalated' : 'Working', 'Closed'];
        return names.map((name, index) => {
            let state = 'todo';
            if (index < current || (index === 2 && status === 'Closed')) {
                state = index === current && status === 'Closed' ? 'closed' : 'done';
            }
            if (index === current && status !== 'Closed') {
                state = 'current';
            }
            const tone = index === 1 && isEscalated ? ' nxc-step_escalated' : '';
            return {
                key: 'c-' + index,
                name,
                number: index + 1,
                isDone: state === 'done' || state === 'closed',
                css: 'nxc-step nxc-step_' + state + tone,
                ariaCurrent: state === 'current' || state === 'closed' ? 'step' : null
            };
        });
    }

    // ---- Tiles ----
    get escalationLevel() { return this.value(ESCALATION) || 'L1'; }
    get escalationClass() { return this.tile(ESCALATION_TONE[this.escalationLevel]); }

    get slaBreached() { return this.value(SLA_BREACHED) === true; }
    get slaLabel() { return this.slaBreached ? 'Breached' : 'On track'; }
    get slaClass() { return this.tile(this.slaBreached ? 'bad' : 'good'); }

    get needsOtp() { return OTP_TYPES.includes(this.value(RECORD_TYPE)); }
    get otpLabel() {
        if (!this.needsOtp) {
            return 'Not needed';
        }
        return this.value(OTP_VERIFIED) === true ? 'Verified' : 'Not verified';
    }
    get otpClass() {
        if (!this.needsOtp) {
            return this.tile('neutral');
        }
        return this.tile(this.value(OTP_VERIFIED) === true ? 'good' : 'bad');
    }

    get approvalStatus() { return this.value(APPROVAL) || 'Not Required'; }
    get approvalClass() { return this.tile(APPROVAL_TONE[this.approvalStatus]); }

    tile(tone) {
        return 'nxc-tile nxc-tile_' + (tone || 'neutral');
    }

    // ---- Request details: only the rows that have a value ----
    get details() {
        const rows = [];
        const last4 = this.value(CARD_LAST4);
        if (last4) {
            rows.push({ label: 'Card', value: '•••• •••• •••• ' + last4 });
        }
        const disputed = this.value(DISPUTED);
        if (disputed !== null && disputed !== undefined) {
            rows.push({ label: 'Disputed amount', value: formatInr(disputed) });
        }
        const reversal = this.value(REVERSAL);
        if (reversal !== null && reversal !== undefined) {
            const flag = this.value(ABOVE_LIMIT) === true ? ' – above agent limit, needs approval' : '';
            rows.push({ label: 'Reversal amount', value: formatInr(reversal) + flag });
        }
        const address = this.value(NEW_ADDRESS);
        if (address) {
            rows.push({ label: 'New address', value: address });
        }
        const from = this.value(STATEMENT_FROM);
        const to = this.value(STATEMENT_TO);
        if (from || to) {
            rows.push({ label: 'Statement period', value: (from || '?') + ' to ' + (to || '?') });
        }
        return rows.map((row, index) => ({ ...row, key: 'd-' + index, style: '--i:' + index }));
    }

    get hasDetails() {
        return this.details.length > 0;
    }

    // ---- Summary and resolution ----
    get summary() { return this.value(SUMMARY); }
    get resolutionNotes() { return this.value(RESOLUTION_NOTES); }
    get resolutionHours() {
        const hours = this.value(RESOLUTION_HOURS);
        return hours === null || hours === undefined ? null : Number(hours).toFixed(1) + ' h';
    }
    get hasResolution() { return Boolean(this.resolutionNotes || this.resolutionHours); }
}
