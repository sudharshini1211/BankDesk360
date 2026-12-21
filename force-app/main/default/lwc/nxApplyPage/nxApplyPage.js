// nxApplyPage - "Interested? Open an Account" page (design 4-Open-an-Account).
// Shows the navy banner, a 4-step pill stepper, the website application Screen Flow
// (BD360_Open_Account_Guest) and the "Keep these ready" side panel.
//
// The flow tells us which step it is on through its output variable "currentStep" (1-5):
// 1 Personal details, 2 Address, 3 KYC documents, 4 Review & submit, 5 = submitted.
// lightning-flow sends that value in its "statuschange" event, and we colour the pills from it.
import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { loadBrand, imageUrl, goTo } from 'c/nxBrand';

const STEP_LABELS = ['Personal details', 'Address', 'KYC documents', 'Review & submit'];

export default class NxApplyPage extends NavigationMixin(LightningElement) {
    /** API name of the guest Screen Flow (editable in Experience Builder). */
    @api flowApiName = 'BD360_Open_Account_Guest';

    /** Step the flow is on (1-5). Starts at 1 before the flow reports anything. */
    currentStep = 1;

    bannerImage = imageUrl('apply-banner.jpg');
    approvedImage = imageUrl('apply-approved.jpg');

    connectedCallback() {
        loadBrand(this);
    }

    /** Always false: only used so the flow's screen components are bundled with this page (see template). */
    get preloadFlowComponents() {
        return false;
    }

    /** The 4 pills with their state class: done, current or upcoming. */
    get steps() {
        return STEP_LABELS.map((label, index) => {
            const number = index + 1;
            let state = 'upcoming';
            if (number < this.currentStep) {
                state = 'done';
            } else if (number === this.currentStep) {
                state = 'current';
            }
            return {
                number,
                label,
                className: 'step step_' + state,
                ariaCurrent: state === 'current' ? 'step' : null,
                isDone: state === 'done'
            };
        });
    }

    /** Text for screen readers, for example "Step 2 of 4: Address". */
    get stepSummary() {
        if (this.currentStep > STEP_LABELS.length) {
            return 'Application submitted';
        }
        return 'Step ' + this.currentStep + ' of ' + STEP_LABELS.length + ': ' + STEP_LABELS[this.currentStep - 1];
    }

    /** lightning-flow statuschange: read currentStep; go back home when the visitor finishes. */
    handleStatusChange(event) {
        const detail = event.detail || {};
        const outputs = detail.outputVariables || [];
        const stepOutput = outputs.find((output) => output.name === 'currentStep');
        if (stepOutput && stepOutput.value) {
            const step = Number(stepOutput.value);
            if (step >= 1 && step <= STEP_LABELS.length + 1) {
                this.currentStep = step;
            }
        }
        if (detail.status === 'FINISHED' || detail.status === 'FINISHED_SCREEN') {
            goTo(this, 'home');
        }
    }

    /** "Track my application" link in the side note opens the public tracking page. */
    handleTrack() {
        goTo(this, 'track');
    }
}
