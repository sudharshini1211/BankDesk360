// portalAccountSummary - BBB-41: the customer's account and debit card (design 3-Portal-Home "Account + card").
// Data comes from PortalDataController.getMySummary (own customer only). The parent nxPortalHome loads it once
// and passes it in, so the greeting, promo and this card all use the same data.
//
// Security rules from Nexora design rules:
//   - account numbers are shown as "XXXX XXXX 1234" (last 4 only)
//   - card numbers as "•••• •••• •••• 1234", never the full number
// The buttons do not create anything themselves: they send a "request" event and the parent opens that
// request form (the shared BD360_Create_Service_Case flow runs when the customer submits it).
import { LightningElement, api } from 'lwc';

const RUPEES = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR', minimumFractionDigits: 2 });
const ACTIVE_CARD = 'Issued';

/** Last 4 digits of any number text ("NXB-APP-0042" -> "0042"). */
function lastFour(value) {
    const digits = (value || '').replace(/[^0-9]/g, '');
    return digits.length >= 4 ? digits.slice(-4) : digits;
}

export default class PortalAccountSummary extends LightningElement {
    /** { customerName, accounts: [...], cards: [...] } from PortalDataController.getMySummary */
    @api summary;
    /** Which panels to show: 'all' (Dashboard), 'accounts' (Accounts page) or 'cards' (Cards page). */
    @api show = 'all';

    get showAccounts() {
        return this.show !== 'cards';
    }

    get showCards() {
        return this.show !== 'accounts';
    }

    get accounts() {
        const rows = (this.summary && this.summary.accounts) || [];
        return rows.map((row) => {
            const isActive = !row.status || row.status === 'Active';
            return {
                id: row.id,
                title: (row.accountType || 'Savings') + ' Account',
                maskedNumber: 'A/c no. XXXX XXXX ' + lastFour(row.accountNumber),
                balance: RUPEES.format(row.balance || 0),
                statusLabel: row.status || 'Active',
                statusClass: isActive ? 'nx-pill nx-pill_success' : 'nx-pill nx-pill_neutral',
                hasMinimum: row.minimumBalance > 0,
                minimumText: 'Keep at least ' + RUPEES.format(row.minimumBalance || 0) + ' to avoid the minimum-balance fee.',
                hasBranch: !!row.ifsc,
                branchText: (row.branchName || 'Nexora Bank') + ' · IFSC ' + row.ifsc
            };
        });
    }

    get hasAccounts() {
        return this.accounts.length > 0;
    }

    /** The newest card is shown (the list is oldest first). */
    get card() {
        const cards = (this.summary && this.summary.cards) || [];
        if (cards.length === 0) {
            return undefined;
        }
        const card = cards[cards.length - 1];
        const isActive = card.status === ACTIVE_CARD;
        let validThru = '--/--';
        if (card.expiryDate) {
            const [year, month] = card.expiryDate.split('-');
            validThru = month + '/' + year.slice(-2);
        }
        return {
            id: card.id,
            number: '•••• •••• •••• ' + lastFour(card.maskedNumber),
            holder: ((this.summary && this.summary.customerName) || '').toUpperCase(),
            validThru: 'Valid thru ' + validThru,
            isActive,
            statusLabel: isActive ? 'Active' : card.status,
            statusClass: isActive ? 'nx-pill nx-pill_success' : 'nx-pill nx-pill_danger',
            // blocked card: frost and grayscale (exaggerated feedback)
            visualClass: isActive ? 'card-visual' : 'card-visual card-visual_blocked'
        };
    }

    /** The Cards page explains how to get a card when there is none (the Dashboard shows the promo instead). */
    get noCardMessage() {
        return this.show === 'cards';
    }

    handleRequest(event) {
        const requestType = event.currentTarget.dataset.request;
        this.dispatchEvent(new CustomEvent('request', { detail: { requestType }, bubbles: true, composed: true }));
    }
}
