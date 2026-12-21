// nexoraCaseResolution - "How to solve this request" on the BD360 Case record page (staff only, user request 10 Dec).
//  1. Shows the numbered steps for the request type (Request_Type_Config__mdt.Resolution_Steps__c via Apex).
//  2. Offers the one final action for this case (reverse the fee, approve and issue the card, or close), or says
//     what it is waiting for (manager approval, address-change approval).
//  3. Fee dispute with no reversal amount yet (16 Dec): also offers "Reverse Rs X" (pre-filled with the disputed
//     amount) next to "Close - the fee was correct". Above the agent limit it goes to a Service Manager for approval.
//  4. Reloads itself when the case changes on the page (reversal amount, approval status, status).
// Apex: CaseResolutionService.getGuide (cacheable), resolve and requestReversal.
import { LightningElement, api, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { getRecord, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import getGuide from '@salesforce/apex/CaseResolutionService.getGuide';
import resolve from '@salesforce/apex/CaseResolutionService.resolve';
import requestReversal from '@salesforce/apex/CaseResolutionService.requestReversal';

// case fields that change which action is offered
const WATCHED_FIELDS = ['Case.Reversal_Amount__c', 'Case.Approval_Status__c', 'Case.Status'];

// Indian rupee format, e.g. ₹3,500.00
const RUPEES = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' });

export default class NexoraCaseResolution extends LightningElement {
    @api recordId; // given automatically by the record page

    guide;
    loadError;
    notes = '';
    working = false;
    errorMessage;
    wiredGuide; // kept so refreshApex can reload it after the action
    amount;          // reversal amount typed by the agent (starts as the disputed amount)
    lastCaseValues;  // watched case fields, to notice a change made elsewhere on the page

    @wire(getGuide, { caseId: '$recordId' })
    receiveGuide(result) {
        this.wiredGuide = result;
        if (result.data) {
            this.guide = result.data;
            this.loadError = undefined;
            if (this.amount === undefined && result.data.suggestedAmount) {
                this.amount = result.data.suggestedAmount;
            }
        } else if (result.error) {
            this.loadError = 'Could not load the steps for this case.';
        }
    }

    /** When the agent edits the case on the page (e.g. Reversal Amount), reload the guide so the right button shows. */
    @wire(getRecord, { recordId: '$recordId', fields: WATCHED_FIELDS })
    receiveCase({ data }) {
        if (!data) {
            return;
        }
        const values = JSON.stringify(WATCHED_FIELDS.map((field) => {
            const value = data.fields[field.split('.')[1]];
            return value ? value.value : null;
        }));
        if (this.lastCaseValues !== undefined && this.lastCaseValues !== values && this.wiredGuide) {
            refreshApex(this.wiredGuide);
        }
        this.lastCaseValues = values;
    }

    /** Steps with a number and a small stagger for the entrance animation. */
    get steps() {
        return (this.guide ? this.guide.steps : []).map((text, index) => ({
            key: 's-' + index,
            number: index + 1,
            text,
            style: '--i:' + index
        }));
    }

    get notesLabel() {
        if (this.guide && this.guide.canReverse) {
            return 'Notes (required if the fee was correct)';
        }
        return this.guide && this.guide.notesRequired ? 'What did you do? (required)' : 'Notes for the case (optional)';
    }

    /** Above the agent limit the reversal needs a Service Manager's approval first. */
    get aboveLimit() {
        return Boolean(this.guide && this.guide.agentLimit && Number(this.amount) > this.guide.agentLimit);
    }

    get reverseLabel() {
        const amount = Number(this.amount) > 0 ? RUPEES.format(Number(this.amount)) : 'the fee';
        return this.aboveLimit ? 'Send ' + amount + ' for manager approval' : 'Reverse ' + amount + ' and close';
    }

    get limitHint() {
        return this.guide && this.guide.agentLimit
            ? 'Your limit is ' + RUPEES.format(this.guide.agentLimit) + '. Above it a Service Manager approves first.'
            : '';
    }

    /** "Close - the fee was correct" is the secondary choice when a reversal is offered. */
    get resolveClass() {
        return this.guide && this.guide.canReverse ? 'nxr-btn nxr-btn-secondary' : 'nxr-btn';
    }

    handleAmount(event) {
        this.amount = event.detail.value;
    }

    /** Fee dispute: reverse the amount (or send it for approval when above the limit). Notes are optional. */
    async handleReverse() {
        this.errorMessage = undefined;
        if (!(Number(this.amount) > 0)) {
            this.errorMessage = 'Enter the amount to give back.';
            return;
        }
        await this.runAction(() => requestReversal({ caseId: this.recordId, amount: Number(this.amount), notes: this.notes }));
    }

    /** The red * only when notes are needed for the one button shown (with a reversal choice the label explains it). */
    get notesMarkedRequired() {
        return Boolean(this.guide && this.guide.notesRequired && !this.guide.canReverse);
    }

    handleNotes(event) {
        this.notes = event.detail.value;
    }

    async handleResolve() {
        this.errorMessage = undefined;
        if (this.guide.notesRequired && !this.notes.trim()) {
            this.errorMessage = 'Please write what you did in the notes.';
            return;
        }
        await this.runAction(() => resolve({ caseId: this.recordId, notes: this.notes }));
    }

    /** Runs one Apex action: spinner, toast, then reload the guide and the record page. */
    async runAction(callApex) {
        this.working = true;
        try {
            const message = await callApex();
            this.dispatchEvent(new ShowToastEvent({ title: 'Done', message, variant: 'success' }));
            this.notes = '';
            await refreshApex(this.wiredGuide);
            await notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
        } catch (error) {
            this.errorMessage = (error && error.body && error.body.message) || 'The action did not work. Please try again.';
        } finally {
            this.working = false;
        }
    }
}
