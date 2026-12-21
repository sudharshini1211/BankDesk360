// nxTransactionList - the customer's own transactions (PortalDataController.getMyTransactions).
//   Dashboard:     <c-nx-transaction-list max-rows="10"> - the last 10, no filters
//   Accounts page: <c-nx-transaction-list show-filters max-rows="200"> - quick date pills + from / to dates
// The customer always comes from the logged-in user inside Apex, never from this page.
import { LightningElement, api, wire } from 'lwc';
import getMyTransactions from '@salesforce/apex/PortalDataController.getMyTransactions';

const RUPEES = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR', minimumFractionDigits: 2 });
const DATE_TEXT = new Intl.DateTimeFormat('en-IN', { day: '2-digit', month: 'short', year: 'numeric' });

// at most 5 filter pills (Hick's law)
const RANGES = [
    { key: '7', label: 'Last 7 days', days: 7 },
    { key: '30', label: 'Last 30 days', days: 30 },
    { key: '90', label: 'Last 3 months', days: 90 },
    { key: 'all', label: 'All', days: null }
];

/** Date as yyyy-mm-dd (what <input type="date"> and Apex Date expect). */
function isoDate(date) {
    const month = String(date.getMonth() + 1).padStart(2, '0');
    const day = String(date.getDate()).padStart(2, '0');
    return date.getFullYear() + '-' + month + '-' + day;
}

export default class NxTransactionList extends LightningElement {
    @api title = 'Recent transactions';
    @api showFilters = false;
    @api maxRows = 10;

    fromDate = null;
    toDate = null;
    activeRange = 'all';
    rows = [];
    isLoading = true;
    errorMessage;

    @wire(getMyTransactions, { previewAccountId: null, fromDate: '$fromDate', toDate: '$toDate', maxRows: '$maxRows' })
    wiredRows({ data, error }) {
        if (data) {
            this.rows = data;
            this.errorMessage = undefined;
            this.isLoading = false;
        } else if (error) {
            this.rows = [];
            this.errorMessage = 'We could not load your transactions. Please refresh the page.';
            this.isLoading = false;
        }
    }

    get ranges() {
        return RANGES.map((range) => ({
            ...range,
            className: range.key === this.activeRange ? 'pill pill_on' : 'pill',
            pressed: range.key === this.activeRange ? 'true' : 'false'
        }));
    }

    get items() {
        return this.rows.map((row, index) => ({
            id: row.id,
            description: row.description || (row.isCredit ? 'Credit' : 'Debit'),
            meta: (row.transactionDate ? DATE_TEXT.format(new Date(row.transactionDate)) : '') + (row.accountName ? ' · ' + row.accountName : ''),
            amount: (row.isCredit ? '+ ' : '- ') + RUPEES.format(row.amount || 0),
            amountClass: row.isCredit ? 'amount amount_credit' : 'amount',
            badge: row.isFee ? 'Fee' : null,
            // list items enter with a short stagger (follow-through)
            style: 'animation-delay: ' + Math.min(index, 10) * 40 + 'ms'
        }));
    }

    get hasRows() {
        return this.rows.length > 0;
    }

    get emptyText() {
        return this.activeRange === 'all' && !this.fromDate && !this.toDate
            ? 'No transactions yet.'
            : 'No transactions in these dates.';
    }

    handleRange(event) {
        const range = RANGES.find((item) => item.key === event.currentTarget.dataset.key);
        this.activeRange = range.key;
        this.isLoading = true;
        if (range.days) {
            const from = new Date();
            from.setDate(from.getDate() - range.days);
            this.fromDate = isoDate(from);
        } else {
            this.fromDate = null;
        }
        this.toDate = null;
    }

    handleDate(event) {
        const field = event.target.dataset.field; // fromDate or toDate
        this[field] = event.target.value || null;
        this.activeRange = 'custom';
        this.isLoading = true;
    }
}
