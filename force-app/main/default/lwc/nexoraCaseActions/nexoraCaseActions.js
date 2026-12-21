// nexoraCaseActions - "Actions & recommendations" for the BD360 Case record page (staff only).
//  1. Recommended next steps: simple rules on the case fields (SLA, escalation, approval, OTP, summary).
//     They are advice only - nothing is changed automatically.
//  2. One-click actions: Summarize case (runs the screen flow BD360_Case_Summary in a modal)
//     and a quick update form (Status, Priority, Resolution notes) saved with Lightning Data Service.
// No Apex: getRecord reads the fields, lightning-record-edit-form saves them.
import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import NexoraFlowModal from 'c/nexoraFlowModal';

import STATUS from '@salesforce/schema/Case.Status';
import IS_CLOSED from '@salesforce/schema/Case.IsClosed';
import RECORD_TYPE from '@salesforce/schema/Case.RecordType.Name';
import ESCALATION from '@salesforce/schema/Case.Escalation_Level__c';
import APPROVAL from '@salesforce/schema/Case.Approval_Status__c';
import OTP_VERIFIED from '@salesforce/schema/Case.OTP_Verified__c';
import ABOVE_LIMIT from '@salesforce/schema/Case.Above_Agent_Limit__c';
import SUMMARY from '@salesforce/schema/Case.AI_Case_Summary__c';

const FIELDS = [STATUS, IS_CLOSED];
const OPTIONAL = [RECORD_TYPE, ESCALATION, APPROVAL, OTP_VERIFIED, ABOVE_LIMIT, SUMMARY];
const OTP_TYPES = ['Card Block', 'Address Change'];
const ICONS = { bad: 'utility:error', wait: 'utility:warning', info: 'utility:info', good: 'utility:success' };

export default class NexoraCaseActions extends LightningElement {
    @api recordId; // given automatically by the record page

    showUpdate = false;
    saving = false;
    savedTick = false;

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

    // ---- Recommended next steps (most urgent first) ----
    get recommendations() {
        if (!this.hasData) {
            return [];
        }
        const list = [];
        const add = (tone, title, text) => list.push({ tone, title, text });
        const status = this.value(STATUS);
        const isClosed = this.value(IS_CLOSED) === true;

        if (isClosed) {
            add('good', 'Case closed', 'Nothing to do. Reopen only if the customer comes back on the same request.');
        } else {
            if (this.value(ESCALATION) === 'L3') {
                add('bad', 'SLA breached', 'Contact the customer today and resolve the case or update them on the next step.');
            }
            if (OTP_TYPES.includes(this.value(RECORD_TYPE)) && this.value(OTP_VERIFIED) !== true) {
                add('bad', 'Identity not verified', 'The one-time code was not verified. Do not block the card or change the address until it is.');
            }
            if (this.value(APPROVAL) === 'Pending') {
                add('wait', 'Waiting for approval', 'The approver decides first. No action is needed from you until then.');
            } else if (this.value(ABOVE_LIMIT) === true && this.value(APPROVAL) !== 'Approved') {
                add('wait', 'Above your limit', 'The reversal amount is above the agent limit and needs supervisor approval.');
            }
            if (status === 'Escalated') {
                add('wait', 'Escalated', 'The next-level owner should pick this up. Add what you already know in the feed.');
            }
            if (status === 'New') {
                add('info', 'New case', 'Set the status to Working when you start, so the customer sees progress.');
            }
            if (!this.value(SUMMARY)) {
                add('info', 'No summary yet', 'Run Summarize case before you hand the case over.');
            }
            if (list.length === 0) {
                add('good', 'All in order', 'Work the request and close the case with resolution notes.');
            }
        }
        return list.map((item, index) => ({
            ...item,
            key: 'r-' + index,
            icon: ICONS[item.tone],
            css: 'nxa-rec nxa-rec_' + item.tone,
            style: '--i:' + index
        }));
    }

    get isClosed() {
        return this.hasData && this.value(IS_CLOSED) === true;
    }

    // ---- Actions ----
    async handleSummarize() {
        const result = await NexoraFlowModal.open({
            size: 'medium',
            label: 'Summarize case',
            flowApiName: 'BD360_Case_Summary',
            recordId: this.recordId
        });
        if (result === 'finished') {
            // The flow saved the summary on the case: refresh every component on the page
            await notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
        }
    }

    toggleUpdate() {
        this.showUpdate = !this.showUpdate;
        this.savedTick = false;
    }

    get updateLabel() {
        return this.showUpdate ? 'Hide quick update' : 'Quick update';
    }

    get updateIcon() {
        return this.showUpdate ? 'utility:chevronup' : 'utility:edit';
    }

    get updateClass() {
        return this.showUpdate ? 'nxa-update nxa-update_open' : 'nxa-update';
    }

    handleSubmit() {
        this.saving = true;
    }

    handleSuccess() {
        this.saving = false;
        this.savedTick = true;
        this.dispatchEvent(new ShowToastEvent({ title: 'Case updated', variant: 'success' }));
        notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
    }

    handleError() {
        this.saving = false;
    }
}
