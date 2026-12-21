// nexoraFlowHeader - branded header for every BD360 screen flow screen.
// Shows a navy banner with an eyebrow label, a title, a subtitle and (optional) a step tracker
// "Step 2 of 4" with the step names, so officers always know where they are in the flow.
// It only displays the values the flow passes in. No Apex.
import { LightningElement, api } from 'lwc';

export default class NexoraFlowHeader extends LightningElement {
    @api eyebrow;      // small gold label above the title, e.g. "New account application"
    @api heading;        // main title of the screen
    @api subtitle;     // one line that says what to do on this screen
    @api steps;        // step names separated by commas, e.g. "Applicant,Terms,Documents,Done"
    @api currentStep;  // number of the current step (1 = first)
    @api iconName = 'utility:identity'; // any SLDS utility icon

    // Turns the comma list into objects the template can loop over
    get stepList() {
        if (!this.steps) {
            return [];
        }
        const current = Number(this.currentStep) || 1;
        return this.steps
            .split(',')
            .map((name) => name.trim())
            .filter((name) => name)
            .map((name, index) => {
                const number = index + 1;
                let state = 'todo';
                if (number < current) {
                    state = 'done';
                } else if (number === current) {
                    state = 'current';
                }
                return {
                    key: 'step-' + number,
                    name,
                    number,
                    isDone: state === 'done',
                    css: 'nxf-step nxf-step_' + state,
                    ariaCurrent: state === 'current' ? 'step' : null,
                    style: '--i:' + index
                };
            });
    }

    get hasSteps() {
        return this.stepList.length > 0;
    }

    // "Step 2 of 4"
    get stepText() {
        const total = this.stepList.length;
        const current = Math.min(Number(this.currentStep) || 1, total);
        return 'Step ' + current + ' of ' + total;
    }

    // Width of the teal progress bar under the steps (only transform is animated: scaleX)
    get progressStyle() {
        const total = this.stepList.length;
        const current = Math.min(Number(this.currentStep) || 1, total);
        const ratio = total > 1 ? (current - 1) / (total - 1) : 1;
        return 'transform: scaleX(' + ratio + ');';
    }
}
