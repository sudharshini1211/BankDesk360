// nxPortalHeader - navy header of the logged-in Nexora Net Banking portal.
// Tabs: Dashboard · Accounts · Cards · Service Requests · Profile · Help. Each tab is its own LWR page
// (user decision, 10 Dec); one login opens all of them until the customer logs out.
// The active tab comes from the current page (CurrentPageReference), so the header needs no settings.
// The header is on every Net Banking page, so it also carries:
//   - c-nx-idle-timeout   : warning at 2:30 and automatic logout after 3 minutes without activity
//   - c-nx-password-gate  : mandatory "set your own password" screen at the first login
import { LightningElement, wire } from 'lwc';
import { NavigationMixin, CurrentPageReference } from 'lightning/navigation';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import USER_ID from '@salesforce/user/Id';
import FIRST_NAME from '@salesforce/schema/User.FirstName';
import LAST_NAME from '@salesforce/schema/User.LastName';
import { loadBrand, goTo } from 'c/nxBrand';
import { startChatIdentity, clearChatIdentity } from 'c/nexoraChatIdentity';

// key = page key in nxBrand; route = API name of that LWR page
const TABS = [
    { key: 'portal', label: 'Dashboard', route: 'Portal_Home__c' },
    { key: 'portalAccounts', label: 'Accounts', route: 'Portal_Accounts__c' },
    { key: 'portalCards', label: 'Cards', route: 'Portal_Cards__c' },
    { key: 'portalRequests', label: 'Service Requests', route: 'Portal_Requests__c' },
    { key: 'portalProfile', label: 'Profile', route: 'Portal_Profile__c' },
    { key: 'portalHelp', label: 'Help', route: 'Portal_Help__c' }
];

export default class NxPortalHeader extends NavigationMixin(LightningElement) {
    activeTab = 'portal';
    menuOpen = false;
    firstName;
    lastName;

    connectedCallback() {
        loadBrand(this);
        // Tell the Nexora Assist chat who is logged in (signed token from ChatTokenService, issue #53).
        // The Net Banking chat channel has User Verification on, so its button only appears after this.
        startChatIdentity();
    }

    @wire(CurrentPageReference)
    wiredPage(pageRef) {
        const route = pageRef && pageRef.attributes ? pageRef.attributes.name : undefined;
        const tab = TABS.find((item) => item.route === route);
        this.activeTab = tab ? tab.key : 'portal';
    }

    @wire(getRecord, { recordId: USER_ID, fields: [FIRST_NAME, LAST_NAME] })
    wiredUser({ data }) {
        if (data) {
            this.firstName = getFieldValue(data, FIRST_NAME);
            this.lastName = getFieldValue(data, LAST_NAME);
        }
    }

    get tabs() {
        return TABS.map((tab) => ({
            ...tab,
            className: tab.key === this.activeTab ? 'tab tab_active' : 'tab',
            ariaCurrent: tab.key === this.activeTab ? 'page' : null
        }));
    }

    /** "PS" for Priya Sharma; a dot while the name loads. */
    get initials() {
        const first = this.firstName ? this.firstName.charAt(0) : '';
        const last = this.lastName ? this.lastName.charAt(0) : '';
        return (first + last).toUpperCase() || '•';
    }

    get fullName() {
        return [this.firstName, this.lastName].filter(Boolean).join(' ') || 'Customer';
    }

    get navClass() {
        return this.menuOpen ? 'tabs tabs_open' : 'tabs';
    }

    get menuExpanded() {
        return this.menuOpen ? 'true' : 'false';
    }

    handleTab(event) {
        this.menuOpen = false;
        goTo(this, event.currentTarget.dataset.key);
    }

    /** The bell shows the customer's requests (their updates live there). */
    handleBell() {
        goTo(this, 'portalRequests');
    }

    handleMenu() {
        this.menuOpen = !this.menuOpen;
    }

    handleLogo() {
        goTo(this, 'portal');
    }

    handleLogout() {
        clearChatIdentity(); // end the verified chat on this browser before logging out
        goTo(this, 'logout');
    }
}
