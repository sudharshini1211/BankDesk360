import { createElement } from 'lwc';
import NexoraCaseActions from 'c/nexoraCaseActions';
import { getRecord, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import NexoraFlowModal from 'c/nexoraFlowModal';

jest.mock('c/nexoraFlowModal', () => ({ __esModule: true, default: { open: jest.fn() } }));
jest.mock('lightning/uiRecordApi', () => {
    const actual = jest.requireActual('lightning/uiRecordApi');
    return { ...actual, notifyRecordUpdateAvailable: jest.fn(() => Promise.resolve()) };
}, { virtual: true });

const one = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);
const all = (el, id) => el.shadowRoot.querySelectorAll(`[data-id="${id}"]`);
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

function record(values, recordType) {
    const fields = {};
    Object.keys(values).forEach((name) => {
        fields[name] = { value: values[name], displayValue: null };
    });
    if (recordType) {
        fields.RecordType = { value: { fields: { Name: { value: recordType } } }, displayValue: recordType };
    }
    return { apiName: 'Case', id: '500000000000001', fields };
}

function build() {
    const element = createElement('c-nexora-case-actions', { is: NexoraCaseActions });
    element.recordId = '500000000000001';
    document.body.appendChild(element);
    return element;
}

const titles = (element) => Array.from(all(element, 'rec')).map((r) => r.querySelector('.nxa-rec-title').textContent);

describe('c-nexora-case-actions', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('shows a skeleton, then urgent recommendations first', async () => {
        const element = build();
        expect(element.shadowRoot.querySelector('.nxa-skel')).not.toBeNull();
        getRecord.emit(record({ Status: 'Escalated', IsClosed: false, Escalation_Level__c: 'L3', OTP_Verified__c: false, Approval_Status__c: 'Pending' }, 'Card Block'));
        await flush();
        expect(titles(element)).toEqual(['SLA breached', 'Identity not verified', 'Waiting for approval', 'Escalated', 'No summary yet']);
        expect(all(element, 'rec')[0].className).toContain('nxa-rec_bad');
    });

    it('recommends supervisor approval above the agent limit and starting a new case', async () => {
        const element = build();
        getRecord.emit(record({ Status: 'New', IsClosed: false, Above_Agent_Limit__c: true, Approval_Status__c: 'Not Required', AI_Case_Summary__c: 'x' }, 'Fee Dispute'));
        await flush();
        expect(titles(element)).toEqual(['Above your limit', 'New case']);
    });

    it('says all in order or case closed', async () => {
        const element = build();
        getRecord.emit(record({ Status: 'Working', IsClosed: false, OTP_Verified__c: true, AI_Case_Summary__c: 'x' }, 'Address Change'));
        await flush();
        expect(titles(element)).toEqual(['All in order']);
        getRecord.emit(record({ Status: 'Closed', IsClosed: true, Escalation_Level__c: 'L3' }));
        await flush();
        expect(titles(element)).toEqual(['Case closed']);
        expect(all(element, 'rec')[0].className).toContain('nxa-rec_good');
    });

    it('runs the summary flow in a modal and refreshes the record', async () => {
        NexoraFlowModal.open.mockResolvedValue('finished');
        const element = build();
        getRecord.emit(record({ Status: 'Working', IsClosed: false }));
        await flush();
        one(element, 'summarize').click();
        await flush();
        expect(NexoraFlowModal.open).toHaveBeenCalledWith(expect.objectContaining({ flowApiName: 'BD360_Case_Summary', recordId: '500000000000001' }));
        expect(notifyRecordUpdateAvailable).toHaveBeenCalled();
    });

    it('does not refresh when the modal is closed early', async () => {
        NexoraFlowModal.open.mockResolvedValue(undefined);
        const element = build();
        getRecord.emit(record({ Status: 'Working', IsClosed: false }));
        await flush();
        one(element, 'summarize').click();
        await flush();
        expect(notifyRecordUpdateAvailable).not.toHaveBeenCalled();
    });

    it('opens the quick update, saves and shows the tick', async () => {
        const element = build();
        getRecord.emit(record({ Status: 'Working', IsClosed: false }));
        await flush();
        expect(one(element, 'update-form')).toBeNull();
        one(element, 'toggle-update').click();
        await flush();
        const form = one(element, 'update-form');
        expect(form).not.toBeNull();
        expect(one(element, 'toggle-update').textContent).toContain('Hide quick update');
        form.dispatchEvent(new CustomEvent('submit'));
        await flush();
        expect(one(element, 'save').disabled).toBe(true);
        form.dispatchEvent(new CustomEvent('error'));
        await flush();
        expect(one(element, 'save').disabled).toBe(false);
        form.dispatchEvent(new CustomEvent('success'));
        await flush();
        expect(one(element, 'saved')).not.toBeNull();
        expect(notifyRecordUpdateAvailable).toHaveBeenCalled();
        one(element, 'toggle-update').click();
        await flush();
        expect(one(element, 'update-form')).toBeNull();
    });

    it('shows an error when the case cannot be read', async () => {
        const element = build();
        getRecord.error();
        await flush();
        expect(one(element, 'error')).not.toBeNull();
    });
});
