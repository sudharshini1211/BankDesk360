import { createElement } from 'lwc';
import NxTransactionList from 'c/nxTransactionList';
import getMyTransactions from '@salesforce/apex/PortalDataController.getMyTransactions';

jest.mock('@salesforce/apex/PortalDataController.getMyTransactions', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });

const flush = () => Promise.resolve();
const ROWS = [
    { id: 't1', transactionDate: '2026-12-09T10:00:00.000Z', description: 'Opening deposit', amount: 125000, isCredit: true, isFee: false, accountName: 'Savings' },
    { id: 't2', transactionDate: '2026-12-08T10:00:00.000Z', description: 'Minimum balance charge', amount: 200, isCredit: false, isFee: true, accountName: 'Savings' }
];

function make(props = {}) {
    const element = createElement('c-nx-transaction-list', { is: NxTransactionList });
    Object.assign(element, props);
    document.body.appendChild(element);
    return element;
}

describe('c-nx-transaction-list', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
    });

    it('shows skeletons, then credits and debits in Indian rupees', async () => {
        const element = make();
        expect(element.shadowRoot.querySelectorAll('.skeleton').length).toBe(3);
        getMyTransactions.emit(ROWS);
        await flush();
        const amounts = [...element.shadowRoot.querySelectorAll('.amount')].map((node) => node.textContent);
        expect(amounts[0]).toBe('+ ₹1,25,000.00');
        expect(amounts[1]).toBe('- ₹200.00');
        expect(element.shadowRoot.querySelector('.amount_credit')).not.toBeNull();
        expect(element.shadowRoot.querySelector('.badge').textContent).toBe('Fee');
        expect(element.shadowRoot.querySelector('.pills')).toBeNull(); // no filters on the Dashboard
    });

    it('filters by a quick range and by dates', async () => {
        const element = make({ showFilters: true, maxRows: 200 });
        getMyTransactions.emit(ROWS);
        await flush();
        element.shadowRoot.querySelector('[data-key="30"]').click();
        await flush();
        const params = getMyTransactions.getLastConfig();
        expect(params.fromDate).toMatch(/^\d{4}-\d{2}-\d{2}$/);
        expect(params.toDate).toBeNull();
        expect(element.shadowRoot.querySelector('[data-key="30"]').getAttribute('aria-pressed')).toBe('true');

        const to = element.shadowRoot.querySelector('[data-field="toDate"]');
        to.value = '2026-12-31';
        to.dispatchEvent(new CustomEvent('change'));
        await flush();
        expect(getMyTransactions.getLastConfig().toDate).toBe('2026-12-31');
        getMyTransactions.emit([]);
        await flush();
        expect(element.shadowRoot.querySelector('.empty').textContent).toBe('No transactions in these dates.');

        element.shadowRoot.querySelector('[data-key="all"]').click();
        await flush();
        expect(getMyTransactions.getLastConfig().fromDate).toBeNull();
    });

    it('shows an empty message and an error message', async () => {
        const element = make();
        getMyTransactions.emit([]);
        await flush();
        expect(element.shadowRoot.querySelector('.empty').textContent).toBe('No transactions yet.');
        getMyTransactions.error();
        await flush();
        expect(element.shadowRoot.querySelector('.error').textContent).toContain('could not load');
    });
});
