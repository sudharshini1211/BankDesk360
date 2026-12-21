// nexoraApprovalPanel: hidden without a request, approve, reject needs a comment, server error, non-approver view
import { createElement } from 'lwc';
import NexoraApprovalPanel from 'c/nexoraApprovalPanel';
import getPendingApproval from '@salesforce/apex/RecordApprovalController.getPendingApproval';
import decide from '@salesforce/apex/RecordApprovalController.decide';
import { notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';

jest.mock('@salesforce/apex/RecordApprovalController.getPendingApproval', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/RecordApprovalController.decide', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('lightning/uiRecordApi', () => ({ notifyRecordUpdateAvailable: jest.fn(() => Promise.resolve()) }), { virtual: true });

const PENDING = {
    workitemId: '04iXX0000000001', processName: 'BD360 Address Change Enhanced', approverName: 'BD360 Team Leads',
    submittedBy: 'Nexora Bank', submittedOn: '2026-12-11T01:00:00.000Z', canAct: true
};
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

async function create() {
    const element = createElement('c-nexora-approval-panel', { is: NexoraApprovalPanel });
    element.recordId = '500XX0000000001';
    document.body.appendChild(element);
    await flush();
    return element;
}
const root = (element) => element.shadowRoot;
const button = (element, action) => root(element).querySelector(`button[data-action="${action}"]`);
function comment(element, text) {
    const box = root(element).querySelector('lightning-textarea');
    box.value = text;
    box.dispatchEvent(new CustomEvent('change'));
}

describe('c-nexora-approval-panel', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        jest.clearAllMocks();
    });

    it('stays hidden when nothing is pending or the request cannot be read', async () => {
        getPendingApproval.mockResolvedValueOnce(null);
        let element = await create();
        expect(root(element).querySelector('section')).toBeNull();
        document.body.removeChild(element);

        getPendingApproval.mockRejectedValueOnce({ body: { message: 'no access' } });
        element = await create();
        expect(root(element).querySelector('section')).toBeNull();
    });

    it('shows the request and approves it, then refreshes the record and hides the buttons', async () => {
        getPendingApproval.mockResolvedValueOnce(PENDING).mockResolvedValueOnce(null);
        decide.mockResolvedValue();
        const element = await create();
        expect(root(element).querySelector('.nxp-title').textContent).toBe('BD360 Address Change Enhanced');
        expect(root(element).textContent).toContain('BD360 Team Leads');

        comment(element, 'Address proof checked.');
        button(element, 'Approve').click();
        await flush();
        await flush();

        expect(decide).toHaveBeenCalledWith({ recordId: '500XX0000000001', action: 'Approve', comments: 'Address proof checked.' });
        expect(notifyRecordUpdateAvailable).toHaveBeenCalledWith([{ recordId: '500XX0000000001' }]);
        expect(root(element).querySelector('.nxp_done').textContent).toContain('Request approved.');
        expect(button(element, 'Approve')).toBeNull();
    });

    it('asks for a comment before rejecting, then rejects', async () => {
        getPendingApproval.mockResolvedValue(PENDING);
        decide.mockResolvedValue();
        const element = await create();

        button(element, 'Reject').click();
        await flush();
        expect(decide).not.toHaveBeenCalled();
        expect(root(element).querySelector('.nxp-error').textContent).toContain('comment');
        expect(root(element).querySelector('section').className).toContain('nxp_shake');

        comment(element, 'Address is incomplete.');
        button(element, 'Reject').click();
        await flush();
        await flush();
        expect(decide.mock.calls[0][0].action).toBe('Reject');
        expect(root(element).querySelector('.nxp_done').textContent).toContain('Request rejected.');
    });

    it('shows the server message when the decision fails', async () => {
        getPendingApproval.mockResolvedValue(PENDING);
        decide.mockRejectedValueOnce({ body: { message: 'You are not an approver for this request.' } }).mockRejectedValueOnce({});
        const element = await create();

        button(element, 'Approve').click();
        await flush();
        expect(root(element).querySelector('.nxp-error').textContent).toBe('You are not an approver for this request.');
        button(element, 'Approve').click();
        await flush();
        expect(root(element).querySelector('.nxp-error').textContent).toContain('could not be saved');
    });

    it('people who cannot decide only see who it is waiting with', async () => {
        getPendingApproval.mockResolvedValue({ ...PENDING, canAct: false });
        const element = await create();
        expect(button(element, 'Approve')).toBeNull();
        expect(root(element).querySelector('.nxp-note').textContent).toContain('Only BD360 Team Leads can decide');
    });
});
