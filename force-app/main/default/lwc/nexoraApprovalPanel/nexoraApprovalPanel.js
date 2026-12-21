// nexoraApprovalPanel - "Approval needed" card on the record page (user request 11 Dec):
// approve or reject the pending approval request without opening the separate approval page.
// Apex: RecordApprovalController (only the assigned approver, a member of the approver queue, or an admin may act).
import { LightningElement, api } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import getPendingApproval from '@salesforce/apex/RecordApprovalController.getPendingApproval';
import decide from '@salesforce/apex/RecordApprovalController.decide';

export default class NexoraApprovalPanel extends LightningElement {
    @api recordId;

    pending;          // the pending request, or null
    comments = '';
    errorMessage;
    doneMessage;
    workingAction;    // 'Approve' / 'Reject' while saving
    shake = false;

    connectedCallback() {
        this.load();
    }

    /** Reads the pending approval (not cached, so it is always current). */
    async load() {
        try {
            this.pending = await getPendingApproval({ recordId: this.recordId });
        } catch {
            this.pending = null; // no access or no request: the card simply stays hidden
        }
    }

    get isWorking() {
        return Boolean(this.workingAction);
    }

    get approving() {
        return this.workingAction === 'Approve';
    }

    get rejecting() {
        return this.workingAction === 'Reject';
    }

    get cardClass() {
        return 'nxp' + (this.shake ? ' nxp_shake' : '');
    }

    handleComments(event) {
        this.comments = event.target.value;
        this.errorMessage = undefined;
    }

    async handleDecision(event) {
        const action = event.currentTarget.dataset.action;
        if (action === 'Reject' && !this.comments.trim()) {
            this.fail('Please add a comment that explains the rejection.');
            return;
        }
        this.workingAction = action;
        this.errorMessage = undefined;
        try {
            await decide({ recordId: this.recordId, action, comments: this.comments });
            const word = action === 'Approve' ? 'approved' : 'rejected';
            this.doneMessage = `Request ${word}.`;
            this.dispatchEvent(new ShowToastEvent({ title: `Request ${word}`, message: 'Your decision has been saved.', variant: 'success' }));
            this.comments = '';
            this.pending = null;
            // refresh the record page (status, owner, approval history)
            await notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
            await this.load();
        } catch (error) {
            this.fail(error && error.body && error.body.message ? error.body.message : 'The decision could not be saved. Please try again.');
        } finally {
            this.workingAction = undefined;
        }
    }

    /** Red message plus a short shake (exaggerated feedback). */
    fail(message) {
        this.errorMessage = message;
        this.shake = true;
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => { this.shake = false; }, 320);
    }
}
