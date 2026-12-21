// nxQuickServices - cream strip with the most-used services (DESIGN-SPEC 2.5, frequency of use).
// "Track my application" opens the public tracking page for everyone (9 Dec 2026).
// Guest visitors are sent to Login first for the other services. A logged-in customer goes straight to the portal home page,
// where the request catalog opens the right form from the "request" URL parameter.
import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import isGuest from '@salesforce/user/isGuest';
import { loadBrand, goTo } from 'c/nxBrand';

// requestType = developer name in Request_Type_Config__mdt (same names the requestCatalog component uses)
const SERVICES = [
    { key: 'block', label: 'Block lost card', requestType: 'Card_Block', style: 'chip chip_navy' },
    { key: 'track', label: 'Track my application', requestType: 'track', style: 'chip' },
    { key: 'fee', label: 'Raise fee dispute', requestType: 'Fee_Dispute', style: 'chip' },
    { key: 'address', label: 'Change address', requestType: 'Address_Change', style: 'chip' },
    { key: 'statement', label: 'Get statement', requestType: 'Statement_Request', style: 'chip' },
    { key: 'fraud', label: 'Report fraud', requestType: 'chat', style: 'chip chip_danger' }
];

export default class NxQuickServices extends NavigationMixin(LightningElement) {
    services = SERVICES;

    connectedCallback() {
        loadBrand(this);
    }

    handleService(event) {
        const requestType = event.currentTarget.dataset.request;
        if (requestType === 'track') {
            goTo(this, 'track'); // public page: application number + email or date of birth (no login)
        } else if (requestType === 'chat') {
            goTo(this, 'chat'); // report fraud: talk to Nexora Assist / a person straight away
        } else if (isGuest) {
            goTo(this, 'login');
        } else {
            goTo(this, 'portalRequests', requestType ? { request: requestType } : undefined);
        }
    }
}
