import { createElement } from 'lwc';
import NexoraCaseResolution from 'c/nexoraCaseResolution';
import getGuide from '@salesforce/apex/CaseResolutionService.getGuide';
import resolve from '@salesforce/apex/CaseResolutionService.resolve';
import requestReversal from '@salesforce/apex/CaseResolutionService.requestReversal';
import { getRecord } from 'lightning/uiRecordApi';
import { refreshApex } from '@salesforce/apex';

jest.mock('@salesforce/apex/CaseResolutionService.getGuide', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });
jest.mock('@salesforce/apex/CaseResolutionService.resolve', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/CaseResolutionService.requestReversal', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex', () => ({ refreshApex: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('lightning/uiRecordApi', () => {
    const { createLdsTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return {
        getRecord: createLdsTestWireAdapter(jest.fn()),
        notifyRecordUpdateAvailable: jest.fn(() => Promise.resolve())
    };
}, { virtual: true });

const one = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);
const flush = () => new Promise((r) => setTimeout(r, 0));

function build() {
    const element = createElement('c-nexora-case-resolution', { is: NexoraCaseResolution });
    element.recordId = '500000000000001';
    document.body.appendChild(element);
    return element;
}

const FEE_GUIDE = {
    requestType: 'Fee Dispute',
    steps: ['Open the transaction', 'Compare the balance', 'Enter the amount'],
    actionLabel: 'Reverse the fee and close',
    canResolve: true,
    notesRequired: false,
    isClosed: false
};

describe('c-nexora-case-resolution', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('shows numbered steps and the action button', async () => {
        const element = build();
        getGuide.emit(FEE_GUIDE);
        await flush();
        const steps = element.shadowRoot.querySelectorAll('[data-id="step"]');
        expect(steps.length).toBe(3);
        expect(steps[0].textContent).toContain('1');
        expect(one(element, 'resolve').textContent).toContain('Reverse the fee and close');
    });

    it('runs the action and shows a toast', async () => {
        resolve.mockResolvedValue('Rs 200 credited back and the case is closed.');
        const element = build();
        getGuide.emit(FEE_GUIDE);
        await flush();
        const toast = jest.fn();
        element.addEventListener('lightning__showtoast', toast);
        one(element, 'resolve').click();
        await flush();
        expect(resolve).toHaveBeenCalledWith({ caseId: '500000000000001', notes: '' });
        expect(toast).toHaveBeenCalled();
    });

    it('asks for notes when they are required', async () => {
        const element = build();
        getGuide.emit({ ...FEE_GUIDE, actionLabel: 'Close - the fee was correct', notesRequired: true });
        await flush();
        one(element, 'resolve').click();
        await flush();
        expect(resolve).not.toHaveBeenCalled();
        expect(one(element, 'error').textContent).toContain('notes');
    });

    it('shows the server error', async () => {
        resolve.mockRejectedValue({ body: { message: 'This dispute has no account.' } });
        const element = build();
        getGuide.emit(FEE_GUIDE);
        await flush();
        one(element, 'resolve').click();
        await flush();
        await flush();
        expect(one(element, 'error').textContent).toBe('This dispute has no account.');
    });

    it('explains what it is waiting for', async () => {
        const element = build();
        getGuide.emit({ ...FEE_GUIDE, canResolve: false, waitingFor: 'A Service Manager must approve it first.' });
        await flush();
        expect(one(element, 'resolve')).toBeNull();
        expect(one(element, 'waiting').textContent).toContain('Service Manager');
    });

    it('shows a load error', async () => {
        const element = build();
        getGuide.error();
        await flush();
        expect(one(element, 'load-error')).not.toBeNull();
    });

    // 16 Dec: fee dispute with no reversal amount yet offers both choices
    const UNDECIDED = {
        ...FEE_GUIDE,
        actionLabel: 'Close - the fee was correct',
        notesRequired: true,
        canReverse: true,
        suggestedAmount: 3500,
        agentLimit: 1000
    };

    it('offers the reversal pre-filled with the disputed amount and sends it for approval above the limit', async () => {
        requestReversal.mockResolvedValue('Sent to a Service Manager for approval.');
        const element = build();
        getGuide.emit(UNDECIDED);
        await flush();
        expect(one(element, 'amount').value).toBe(3500);
        expect(one(element, 'reverse').textContent).toContain('manager approval');
        expect(one(element, 'resolve').textContent).toContain('the fee was correct');
        one(element, 'reverse').click();
        await flush();
        expect(requestReversal).toHaveBeenCalledWith({ caseId: '500000000000001', amount: 3500, notes: '' });
    });

    it('reverses and closes within the limit, and checks the amount', async () => {
        requestReversal.mockResolvedValue('credited back');
        const element = build();
        getGuide.emit(UNDECIDED);
        await flush();
        const input = one(element, 'amount');
        input.value = '0';
        input.dispatchEvent(new CustomEvent('change', { detail: { value: '0' } }));
        await flush();
        one(element, 'reverse').click();
        await flush();
        expect(requestReversal).not.toHaveBeenCalled();
        expect(one(element, 'error').textContent).toContain('amount');

        input.dispatchEvent(new CustomEvent('change', { detail: { value: '500' } }));
        await flush();
        expect(one(element, 'reverse').textContent).toContain('and close');
        one(element, 'reverse').click();
        await flush();
        expect(requestReversal).toHaveBeenCalledWith({ caseId: '500000000000001', amount: 500, notes: '' });
    });

    it('reloads the guide when the case changes on the page', async () => {
        build();
        getGuide.emit(FEE_GUIDE);
        getRecord.emit({ fields: { Reversal_Amount__c: { value: null }, Approval_Status__c: { value: 'Not Required' }, Status: { value: 'New' } } });
        await flush();
        expect(refreshApex).not.toHaveBeenCalled();
        getRecord.emit({ fields: { Reversal_Amount__c: { value: 3500 }, Approval_Status__c: { value: 'Pending' }, Status: { value: 'New' } } });
        await flush();
        expect(refreshApex).toHaveBeenCalled();
    });
});
