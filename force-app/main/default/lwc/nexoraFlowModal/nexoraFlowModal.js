// nexoraFlowModal - opens any screen flow in a modal window (used by nexoraCaseActions).
// Usage:  const result = await NexoraFlowModal.open({ size: 'medium', label, flowApiName, recordId });
// Closes itself with 'finished' when the flow ends. No Apex.
import { api } from 'lwc';
import LightningModal from 'lightning/modal';

export default class NexoraFlowModal extends LightningModal {
    @api flowApiName;
    @api recordId;

    // The flow gets the record id as its "recordId" input variable
    get inputVariables() {
        return [{ name: 'recordId', type: 'String', value: this.recordId }];
    }

    handleStatusChange(event) {
        const status = event.detail.status;
        if (status === 'FINISHED' || status === 'FINISHED_SCREEN') {
            this.close('finished');
        }
    }
}
