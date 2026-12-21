// nexoraFlowResult - result card for the last screen of a BD360 screen flow.
// One clear outcome: an animated icon (tick / warning / cross / info), a title, a message,
// an optional reference chip (e.g. the application number), up to 4 "label: value" rows
// and an optional "What happens next" note. Display only - no Apex.
import { LightningElement, api } from 'lwc';

// variant -> CSS modifier and screen-reader text
const VARIANTS = {
    success: { css: 'success', srText: 'Success' },
    warning: { css: 'warning', srText: 'Needs attention' },
    error: { css: 'error', srText: 'Error' },
    info: { css: 'info', srText: 'Information' },
    neutral: { css: 'neutral', srText: 'Information' } // used for a rejected application (never red)
};

export default class NexoraFlowResult extends LightningElement {
    @api variant = 'success';
    @api heading;
    @api message;
    @api reference;       // shown as a chip, e.g. "AF-0012"
    @api referenceLabel = 'Reference';
    @api nextSteps;       // "What happens next" text
    @api label1; @api value1;
    @api label2; @api value2;
    @api label3; @api value3;
    @api label4; @api value4;

    get config() {
        return VARIANTS[(this.variant || '').toLowerCase()] || VARIANTS.info;
    }

    get cardClass() {
        return 'nxr-card nx-enter nxr-card_' + this.config.css;
    }

    get srText() {
        return this.config.srText;
    }

    // Which icon to draw
    get isSuccess() { return this.config.css === 'success'; }
    get isWarning() { return this.config.css === 'warning'; }
    get isError() { return this.config.css === 'error'; }
    get isInfo() { return this.config.css === 'info' || this.config.css === 'neutral'; }

    // Only rows that have a value are shown
    get rows() {
        const pairs = [
            [this.label1, this.value1],
            [this.label2, this.value2],
            [this.label3, this.value3],
            [this.label4, this.value4]
        ];
        return pairs
            .filter((pair) => pair[0] && pair[1] !== undefined && pair[1] !== null && pair[1] !== '')
            .map((pair, index) => ({ key: 'row-' + index, label: pair[0], value: String(pair[1]), style: '--i:' + (index + 2) }));
    }

    get hasRows() {
        return this.rows.length > 0;
    }
}
