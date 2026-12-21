// requestStatus - BBB-42
// Lists the customer's requests with status and due time (due time comes from the case milestone).
// Styled for the Nexora Bank LWR site as a simple table with status pills.
// refreshApex() asks Salesforce for fresh data when the customer clicks Refresh.
import { LightningElement, api, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import getMyRequests from '@salesforce/apex/ServiceRequestService.getMyRequests';

// Status pill colours (design 3-Portal-Home "My requests"). Case statuses in this org: New, Working, Escalated, Closed.
// Closed = green, Escalated = amber (needs attention), New / Working = teal info. Never red for a status.
const DONE_STATUSES = ['Closed'];
const WAITING_STATUSES = ['Escalated'];

const DATE_TIME = { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' };
const SHORT_DATE_TIME = { day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' };

/** "08 Dec 2026, 10:30" in Indian English. Empty value gives a dash. */
function formatDate(value, options) {
    return value ? new Intl.DateTimeFormat('en-IN', options).format(new Date(value)) : '—';
}

function pillClass(status) {
    if (DONE_STATUSES.includes(status)) {
        return 'nx-pill nx-pill_success';
    }
    if (WAITING_STATUSES.includes(status)) {
        return 'nx-pill nx-pill_warning';
    }
    return 'nx-pill nx-pill_info';
}

export default class RequestStatus extends LightningElement {
    // Only set on an internal Account page (staff preview). It MUST start as null, not undefined:
    // a wire whose '$recordId' parameter is undefined is never called, so on the customer portal
    // the cards, accounts, fees and "My requests" did not load at all (issue #76).
    @api recordId = null;

    wiredResult;
    rows = [];
    errorMessage;

    @wire(getMyRequests, { previewAccountId: '$recordId' })
    wiredRequests(result) {
        this.wiredResult = result; // keep it so refreshApex can reload
        if (result.data) {
            // Format once here so the table markup stays simple
            this.rows = result.data.map((row) => ({
                ...row,
                raisedOn: formatDate(row.createdDate, DATE_TIME),
                dueOn: DONE_STATUSES.includes(row.status) ? '—' : formatDate(row.dueBy, SHORT_DATE_TIME),
                statusClass: pillClass(row.status)
            }));
            this.errorMessage = undefined;
        } else if (result.error) {
            this.errorMessage = 'We could not load your requests.';
        }
    }

    get hasRows() {
        return this.rows.length > 0;
    }

    handleRefresh() {
        refreshApex(this.wiredResult);
    }
}
