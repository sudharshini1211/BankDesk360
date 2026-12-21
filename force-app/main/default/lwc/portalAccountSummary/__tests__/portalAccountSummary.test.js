import { createElement } from 'lwc';
import PortalAccountSummary from 'c/portalAccountSummary';

jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('lightning/navigation', () => {
    const Navigate = Symbol('Navigate');
    const Mixin = (Base) => class extends Base {
        [Navigate](reference) { Mixin.calls.push(reference); }
    };
    Mixin.Navigate = Navigate;
    Mixin.calls = [];
    return { NavigationMixin: Mixin };
}, { virtual: true });

const SUMMARY = {
    customerName: 'Priya Sharma',
    accounts: [{ id: 'fa1', accountType: 'Savings', accountNumber: 'NXB-APP-0042', balance: 125000, status: 'Active', minimumBalance: 1000 }],
    cards: [{ id: 'c1', maskedNumber: 'XXXX XXXX XXXX 4417', status: 'Issued', expiryDate: '2030-11-30' }]
};

function make(summary) {
    const element = createElement('c-portal-account-summary', { is: PortalAccountSummary });
    element.summary = summary;
    document.body.appendChild(element);
    return element;
}

describe('c-portal-account-summary', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        delete window.embeddedservice_bootstrap;
    });

    it('shows a masked account, Indian-format balance and the minimum-balance hint', () => {
        const root = make(SUMMARY).shadowRoot;
        expect(root.querySelector('.title').textContent).toBe('Savings Account');
        expect(root.querySelector('.muted').textContent).toBe('A/c no. XXXX XXXX 0042');
        expect(root.querySelector('.balance').textContent).toContain('1,25,000.00');
        expect(root.querySelector('.minimum').textContent).toContain('1,000.00');
        expect(root.querySelector('.nx-pill').className).toContain('nx-pill_success');
    });

    it('shows the card masked as dots with expiry and sends request events', () => {
        const element = make(SUMMARY);
        const handler = jest.fn();
        element.addEventListener('request', handler);
        const root = element.shadowRoot;
        expect(root.querySelector('.card-number').textContent).toBe('•••• •••• •••• 4417');
        expect(root.querySelector('.card-bottom').textContent).toContain('PRIYA SHARMA');
        expect(root.querySelector('.card-bottom').textContent).toContain('Valid thru 11/30');
        root.querySelector('.block').click();
        root.querySelector('[data-request="Fee_Dispute"]').click();
        root.querySelector('[data-request="Address_Change"]').click();
        expect(handler.mock.calls.map((call) => call[0].detail.requestType)).toEqual(['Card_Block', 'Fee_Dispute', 'Address_Change']);
    });

    it('frosts a blocked card, hides the block button and handles missing data', () => {
        const root = make({
            customerName: 'Priya Sharma',
            accounts: [{ id: 'fa1', accountNumber: '12', balance: null, status: 'Closed' }],
            cards: [{ id: 'c2', maskedNumber: '', status: 'Blocked' }]
        }).shadowRoot;
        expect(root.querySelector('.card-visual').className).toContain('card-visual_blocked');
        expect(root.querySelector('.block')).toBeNull();
        expect(root.querySelector('.card-bottom').textContent).toContain('--/--');
        expect(root.querySelector('.minimum')).toBeNull();
        expect(root.querySelector('.nx-pill').className).toContain('nx-pill_neutral');
        expect(root.querySelector('.title').textContent).toBe('Savings Account');
    });

    it('shows a friendly empty state with no accounts and no card', () => {
        const root = make(undefined).shadowRoot;
        expect(root.querySelector('.empty').textContent).toContain('being set up');
        expect(root.querySelector('.card-visual')).toBeNull();
    });

    it('accounts page shows branch + IFSC and no card; cards page shows only the card', () => {
        const withBranch = { ...SUMMARY, accounts: [{ ...SUMMARY.accounts[0], branchName: 'Nexora Bank - Bengaluru Main Branch', ifsc: 'NXRB000B001' }] };
        let element = createElement('c-portal-account-summary', { is: PortalAccountSummary });
        element.summary = withBranch;
        element.show = 'accounts';
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('.branch').textContent).toBe('Nexora Bank - Bengaluru Main Branch · IFSC NXRB000B001');
        expect(element.shadowRoot.querySelector('.card-visual')).toBeNull();
        document.body.removeChild(element);

        element = createElement('c-portal-account-summary', { is: PortalAccountSummary });
        element.summary = { ...SUMMARY, cards: [] };
        element.show = 'cards';
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('.branch')).toBeNull();
        expect(element.shadowRoot.textContent).toContain('You do not have a debit card yet');
        const requests = [];
        element.addEventListener('request', (event) => requests.push(event.detail.requestType));
        element.shadowRoot.querySelector('[data-request="Debit_Card_Request"]').click();
        expect(requests).toEqual(['Debit_Card_Request']);
    });
});
