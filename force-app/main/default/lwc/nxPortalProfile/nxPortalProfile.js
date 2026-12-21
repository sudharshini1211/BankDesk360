// nxPortalProfile - Net Banking "Profile" page: the customer's own contact details (PortalDataController.getMyProfile).
// Only one thing is edited here: the WhatsApp updates switch (plan story WA, consent on Account.WhatsApp_Opt_In__c).
// An address change needs a one-time code and staff approval (BBB-46), so that button opens the request form
// on the Service Requests page.
import { LightningElement, api } from 'lwc';
import setMyOptIn from '@salesforce/apex/WhatsAppService.setMyOptIn';
import { NavigationMixin } from 'lightning/navigation';
import { goTo } from 'c/nxBrand';

const DATE_TEXT = new Intl.DateTimeFormat('en-IN', { day: '2-digit', month: 'short', year: 'numeric' });

export default class NxPortalProfile extends NavigationMixin(LightningElement) {
    /** Profile from PortalDataController.getMyProfile, loaded once by nxPortalHome. */
    @api profile;

    get hasProfile() {
        return !!(this.profile && this.profile.fullName);
    }

    get address() {
        const parts = [this.profile.street, this.profile.city, this.profile.postalCode].filter((part) => !!part);
        return parts.length ? parts.join(', ') : 'Not on file';
    }

    get customerSince() {
        return this.profile.customerSince ? DATE_TEXT.format(new Date(this.profile.customerSince)) : '-';
    }

    /** Switch state: null until the customer changes it, then their latest choice. */
    optInChoice = null;
    saving = false;
    whatsAppMessage = '';

    get whatsAppOn() {
        return this.optInChoice === null ? !!this.profile.whatsAppOptIn : this.optInChoice;
    }

    get whatsApp() {
        return this.whatsAppOn ? 'Yes - updates on WhatsApp' : 'No';
    }

    /** Optimistic UI: the switch moves at once; it moves back if the save fails. */
    async handleWhatsAppToggle(event) {
        const wanted = event.target.checked;
        const before = this.whatsAppOn;
        this.optInChoice = wanted;
        this.saving = true;
        this.whatsAppMessage = '';
        try {
            await setMyOptIn({ optIn: wanted });
            this.whatsAppMessage = wanted
                ? 'Done. We will send request updates to your mobile on WhatsApp.'
                : 'Done. We will not send you WhatsApp messages.';
        } catch {
            // Keep the old choice; the reason is not shown to the customer
            this.optInChoice = before;
            this.whatsAppMessage = 'Sorry, we could not save your choice. Please try again.';
        } finally {
            this.saving = false;
        }
    }

    handleAddressChange() {
        goTo(this, 'portalRequests', { request: 'Address_Change' });
    }
}
