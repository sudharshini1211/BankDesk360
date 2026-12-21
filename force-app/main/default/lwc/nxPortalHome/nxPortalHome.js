// nxPortalHome - body of the logged-in Nexora Net Banking pages. One component, one page per header tab
// (user decision, 10 Dec: separate pages, one login for all of them until logout).
// The "page" property is set on each LWR page in Experience Builder:
//   dashboard - greeting, card promo, account + card, quick actions, last 10 transactions, my requests
//   accounts  - account cards with branch + IFSC, transaction history with a date filter
//   cards     - debit card (block / request a new one)
//   requests  - request catalog (forms, OTP, flow-backed) + my requests
//   profile   - contact details + address-change link
// (Help uses nxHelpCenter directly.)
//
// Data: PortalDataController (profile + summary), the logged-in customer's own records only.
// A "request" event from a child (for example "Block this card") opens that form: on the Service Requests
// page straight away, on any other page by going to Service Requests with ?request=<type>.
import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import getMyProfile from '@salesforce/apex/PortalDataController.getMyProfile';
import getMySummary from '@salesforce/apex/PortalDataController.getMySummary';
import { loadBrand, goTo, prefersReducedMotion } from 'c/nxBrand';

const ACTIVE_CARD = 'Issued';

// Dashboard quick actions: the most-used tasks one tap away (frequency of use)
const QUICK_ACTIONS = [
    { type: 'Card_Block', label: 'Block card' },
    { type: 'Fee_Dispute', label: 'Dispute a fee' },
    { type: 'Address_Change', label: 'Change address' },
    { type: 'Statement_Request', label: 'Get statement' },
    { type: 'Debit_Card_Request', label: 'Request debit card' }
];

const TITLES = {
    accounts: { title: 'Accounts', sub: 'Your balances, branch details and transaction history.' },
    cards: { title: 'Cards', sub: 'Your Nexora debit card.' },
    requests: { title: 'Service Requests', sub: 'Raise a request and follow it until it is done.' },
    profile: { title: 'Profile', sub: 'Your contact details with Nexora Bank.' }
};

export default class NxPortalHome extends NavigationMixin(LightningElement) {
    /** Which Net Banking page this is (see the list above). */
    @api page = 'dashboard';

    profile = {};
    summary;
    isLoading = true;
    errorMessage;
    quickActions = QUICK_ACTIONS;

    connectedCallback() {
        loadBrand(this);
    }

    // previewAccountId is empty: for a portal user Apex always uses their own account
    @wire(getMyProfile, { previewAccountId: null })
    wiredProfile({ data, error }) {
        if (data) {
            this.profile = data;
        } else if (error) {
            this.errorMessage = 'We could not load your details. Please refresh the page.';
        }
    }

    @wire(getMySummary, { previewAccountId: null })
    wiredSummary({ data, error }) {
        if (data) {
            this.summary = data;
            this.isLoading = false;
        } else if (error) {
            this.isLoading = false;
            this.errorMessage = 'We could not load your accounts. Please refresh the page.';
        }
    }

    get isDashboard() { return !TITLES[this.page]; }
    get isAccounts() { return this.page === 'accounts'; }
    get isCards() { return this.page === 'cards'; }
    get isRequests() { return this.page === 'requests'; }
    get isProfile() { return this.page === 'profile'; }
    get showSummary() { return this.isDashboard || this.isAccounts || this.isCards; }

    /** 'all' on the Dashboard, only accounts or only cards on their own pages. */
    get summaryMode() {
        return this.isDashboard ? 'all' : this.page;
    }

    get pageTitle() { return TITLES[this.page] ? TITLES[this.page].title : ''; }
    get pageSub() { return TITLES[this.page] ? TITLES[this.page].sub : ''; }

    /** Promo: an active account and no active debit card yet. */
    get showCardPromo() {
        if (!this.summary) {
            return false;
        }
        const hasActiveAccount = (this.summary.accounts || []).some((row) => !row.status || row.status === 'Active');
        const hasActiveCard = (this.summary.cards || []).some((card) => card.status === ACTIVE_CARD);
        return hasActiveAccount && !hasActiveCard;
    }

    handleQuickAction(event) {
        this.openRequest(event.currentTarget.dataset.request);
    }

    /** A child asked for a request form (for example "Block this card"). */
    handleRequest(event) {
        this.openRequest(event.detail && event.detail.requestType);
    }

    openRequest(requestType) {
        if (!requestType) {
            return;
        }
        const catalog = this.template.querySelector('c-request-catalog');
        if (catalog) {
            catalog.openRequest(requestType);
            const target = this.template.querySelector('[data-section="requests"]');
            if (target && typeof target.scrollIntoView === 'function') {
                target.scrollIntoView({ behavior: prefersReducedMotion() ? 'auto' : 'smooth', block: 'start' });
            }
            return;
        }
        goTo(this, 'portalRequests', { request: requestType });
    }
}
