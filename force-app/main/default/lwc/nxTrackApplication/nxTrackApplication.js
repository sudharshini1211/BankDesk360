// nxTrackApplication - public "Track my application" page (Nexora Bank LWR site, 9 Dec 2026).
// The visitor enters the application number + the email OR the date of birth used in the application.
// PortalApplicationService.trackApplication checks both and returns ONE status sentence - no other data.
// A link like /track-application?ref=AF-00000123 fills in the application number.
import { LightningElement, wire } from 'lwc';
import { NavigationMixin, CurrentPageReference } from 'lightning/navigation';
import trackApplication from '@salesforce/apex/PortalApplicationService.trackApplication';
import { loadBrand, goTo } from 'c/nxBrand';

const GENERIC_ERROR = 'Sorry, something went wrong. Please try again.';

export default class NxTrackApplication extends NavigationMixin(LightningElement) {
    reference = '';
    email = '';
    birthDate;
    method = 'email';      // 'email' or 'dob' - which detail the visitor confirms with
    status;
    shownReference;
    errorMessage;
    checking = false;

    /** Reads ?ref=AF-... from the page address (for links in emails). */
    @wire(CurrentPageReference)
    setPage(pageReference) {
        const ref = pageReference && pageReference.state ? pageReference.state.ref : undefined;
        if (ref && !this.reference) {
            this.reference = ref;
        }
    }

    connectedCallback() {
        loadBrand(this);
    }

    get useEmail() {
        return this.method === 'email';
    }

    /** The two choice pills (email / date of birth). */
    get methods() {
        return [
            { value: 'email', label: 'Email' },
            { value: 'dob', label: 'Date of birth' }
        ].map((item) => ({
            ...item,
            checked: item.value === this.method ? 'true' : 'false',
            className: item.value === this.method ? 'pill pill_on' : 'pill'
        }));
    }

    handleMethod(event) {
        this.method = event.currentTarget.dataset.method;
        this.errorMessage = undefined;
    }

    handleField(event) {
        this[event.target.dataset.field] = event.detail.value;
    }

    /** Checks the fields, then asks Apex for the status sentence. */
    async handleCheck(event) {
        if (event) {
            event.preventDefault();
        }
        this.status = undefined;
        this.errorMessage = undefined;

        const fields = [...this.template.querySelectorAll('lightning-input')];
        const allValid = fields.reduce((valid, field) => field.reportValidity() && valid, true);
        if (!allValid) {
            return;
        }

        this.checking = true;
        const reference = (this.reference || '').trim().toUpperCase();
        try {
            this.status = await trackApplication({
                reference,
                email: this.useEmail ? this.email : null,
                birthDate: this.useEmail ? null : this.birthDate
            });
            this.shownReference = reference;
        } catch (error) {
            this.errorMessage = (error && error.body && error.body.message) || GENERIC_ERROR;
        } finally {
            this.checking = false;
        }
    }

    /** data-target: a page key from nxBrand, or "chat". */
    handleNav(event) {
        goTo(this, event.currentTarget.dataset.target);
    }
}
