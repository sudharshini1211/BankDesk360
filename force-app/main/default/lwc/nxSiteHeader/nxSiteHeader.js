// nxSiteHeader - utility bar + main header of the public Nexora Bank website (DESIGN-SPEC 2.1 / 2.2).
// Guest visitor:     "Open an Account" (outline) + "Login" (filled).
// Logged-in visitor: their initials + "Logout" instead of the Login button.
// On small screens (< 768px) the menu collapses behind a "Menu" button (Hick's law: few choices visible).
import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';
import isGuest from '@salesforce/user/isGuest';
import USER_ID from '@salesforce/user/Id';
import FIRST_NAME from '@salesforce/schema/User.FirstName';
import LAST_NAME from '@salesforce/schema/User.LastName';
import { loadBrand, pageRef, openChat } from 'c/nxBrand';

export default class NxSiteHeader extends NavigationMixin(LightningElement) {
    /** Admin can hide the navy utility bar in Experience Builder. */
    @api showUtilityBar = false;
    @api helpline = '1800-000-0000';

    isGuest = isGuest;
    menuOpen = false;
    firstName;
    lastName;

    // Main menu: each item says where it goes (a page or the chat). Max 5 items (Hick's law).
    navItems = [
        { key: 'accounts', label: 'Accounts', target: 'apply' },
        { key: 'cards', label: 'Cards', target: 'login' },
        { key: 'services', label: 'Services', target: 'login' },
        { key: 'help', label: 'Help & Support', target: 'help' },
        { key: 'about', label: 'About Us', target: 'home' }
    ];

    connectedCallback() {
        loadBrand(this);
    }

    // Only read the user record for a logged-in customer (the guest user has no name to show)
    @wire(getRecord, { recordId: '$userIdForWire', fields: [FIRST_NAME, LAST_NAME] })
    wiredUser({ data }) {
        if (data) {
            this.firstName = getFieldValue(data, FIRST_NAME);
            this.lastName = getFieldValue(data, LAST_NAME);
        }
    }

    get userIdForWire() {
        return this.isGuest ? undefined : USER_ID;
    }

    get isLoggedIn() {
        return !this.isGuest;
    }

    /** "Priya Sharma" -> "PS" */
    get initials() {
        const first = this.firstName ? this.firstName.charAt(0) : '';
        const last = this.lastName ? this.lastName.charAt(0) : '';
        return (first + last).toUpperCase() || 'NB';
    }

    get menuButtonLabel() {
        return this.menuOpen ? 'Close menu' : 'Open menu';
    }

    get navClass() {
        return this.menuOpen ? 'nav nav_open' : 'nav';
    }

    get menuExpanded() {
        return this.menuOpen ? 'true' : 'false';
    }

    // ---------- events

    handleMenuToggle() {
        this.menuOpen = !this.menuOpen;
    }

    /** One handler for every link: data-target is a page key from nxBrand, or "chat". */
    handleNavigate(event) {
        const target = event.currentTarget.dataset.target;
        this.menuOpen = false;
        if (target === 'chat') {
            openChat();
            return;
        }
        this[NavigationMixin.Navigate](pageRef(target));
    }

    /** Search box: pressing Enter hands the question to Nexora Assist (the site has no search page). */
    handleSearchKey(event) {
        if (event.key === 'Enter') {
            event.preventDefault();
            openChat();
        }
    }
}
