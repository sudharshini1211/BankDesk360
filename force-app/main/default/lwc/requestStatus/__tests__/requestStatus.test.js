import { createElement } from 'lwc';
import RequestStatus from 'c/requestStatus';
import getMyRequests from '@salesforce/apex/ServiceRequestService.getMyRequests';
import { refreshApex } from '@salesforce/apex';

jest.mock('@salesforce/apex/ServiceRequestService.getMyRequests', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });
jest.mock('@salesforce/apex', () => ({ refreshApex: jest.fn(() => Promise.resolve()) }), { virtual: true });

const flush = () => Promise.resolve();

describe('c-request-status', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
    });

    it('loads My requests on the portal page, where there is no recordId (issue #76)', async () => {
        const element = createElement('c-request-status', { is: RequestStatus });
        document.body.appendChild(element);
        await flush();
        expect(getMyRequests.getLastConfig()).toEqual({ previewAccountId: null });
    });

    it('shows each request with a coloured status pill and due time', async () => {
        const element = createElement('c-request-status', { is: RequestStatus });
        document.body.appendChild(element);
        getMyRequests.emit([
            { id: '1', caseNumber: '00001001', requestType: 'Card Block', status: 'Working', createdDate: '2026-12-08T05:00:00Z', dueBy: '2026-12-08T09:00:00Z' },
            { id: '2', caseNumber: '00001002', requestType: 'Fee Dispute', status: 'Escalated', createdDate: '2026-12-07T05:00:00Z', dueBy: null },
            { id: '3', caseNumber: '00001003', requestType: 'Statement Request', status: 'Closed', createdDate: '2026-12-06T05:00:00Z', dueBy: '2026-12-07T05:00:00Z' }
        ]);
        await flush();
        const rows = element.shadowRoot.querySelectorAll('tbody tr');
        expect(rows.length).toBe(3);
        const pills = element.shadowRoot.querySelectorAll('.nx-pill');
        expect(pills[0].className).toContain('nx-pill_info');
        expect(pills[1].className).toContain('nx-pill_warning');
        expect(pills[2].className).toContain('nx-pill_success');
        expect(rows[0].textContent).toContain('2026');
        expect(rows[1].querySelectorAll('td')[4].textContent).toBe('—');
        expect(rows[2].querySelectorAll('td')[4].textContent).toBe('—');
    });

    it('shows an empty message, an error message and refreshes on demand', async () => {
        const element = createElement('c-request-status', { is: RequestStatus });
        document.body.appendChild(element);
        getMyRequests.emit([]);
        await flush();
        expect(element.shadowRoot.querySelector('.empty').textContent).toContain('no requests');
        getMyRequests.error();
        await flush();
        expect(element.shadowRoot.querySelector('.error').textContent).toContain('could not load');
        element.shadowRoot.querySelector('.refresh').click();
        expect(refreshApex).toHaveBeenCalled();
    });
});
