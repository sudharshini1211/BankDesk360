// bd360Terms - shows the current Nexora Bank (fictional) demo Terms and Conditions (Phase 5B).
// Used on the officer screen flow BD360_New_Application (in a scroll box above the acceptance checkbox)
// and, in Phase 3, on the public "Terms & Conditions" page of the portal.
// The text comes from Terms_Version__mdt through TermsService.getCurrentTerms.
import { LightningElement, api, wire } from 'lwc';
import getCurrentTerms from '@salesforce/apex/TermsService.getCurrentTerms';

export default class Bd360Terms extends LightningElement {
    // true = fixed-height box with its own scroll bar (flow screen); false = full page
    @api scrollable = false;

    terms;
    errorMessage;

    // Loads the current terms once (cached by Salesforce)
    @wire(getCurrentTerms)
    wiredTerms({ data, error }) {
        if (data) {
            this.terms = data;
            this.errorMessage = undefined;
        } else if (error) {
            this.terms = undefined;
            this.errorMessage = (error.body && error.body.message) || 'The terms could not be loaded.';
        }
    }

    // The CSS class switches between the scroll box and the full-page view
    get boxClass() {
        return this.scrollable ? 'terms-text terms-scroll slds-box slds-theme_default' : 'terms-text';
    }

    // Full page = site width and margins (nx-wrap); flow screen = no extra wrapper styling
    get wrapClass() {
        return this.scrollable ? '' : 'nx-wrap terms-page';
    }

    get versionLine() {
        if (!this.terms) {
            return '';
        }
        return 'Version ' + this.terms.version + (this.terms.effectiveDate ? ' – effective ' + this.terms.effectiveDate : '');
    }
}
