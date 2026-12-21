import { createElement } from 'lwc';
import NexoraCaseCockpit from 'c/nexoraCaseCockpit';
import { getRecord } from 'lightning/uiRecordApi';

const one = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);
const all = (el, id) => el.shadowRoot.querySelectorAll(`[data-id="${id}"]`);
const flush = () => Promise.resolve();

// Builds a getRecord-style response; RecordType / Contact are nested records
function record(values, recordType, contact) {
    const fields = {};
    Object.keys(values).forEach((name) => {
        fields[name] = { value: values[name], displayValue: null };
    });
    if (recordType) {
        fields.RecordType = { value: { fields: { Name: { value: recordType } } }, displayValue: recordType };
    }
    if (contact) {
        fields.Contact = { value: { fields: { Name: { value: contact } } }, displayValue: contact };
    }
    return { apiName: 'Case', id: '500000000000001', fields };
}

function build() {
    const element = createElement('c-nexora-case-cockpit', { is: NexoraCaseCockpit });
    element.recordId = '500000000000001';
    document.body.appendChild(element);
    return element;
}

describe('c-nexora-case-cockpit', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('shows a skeleton while loading', () => {
        const element = build();
        expect(element.shadowRoot.querySelector('.nxc-skel')).not.toBeNull();
    });

    it('shows a working card block case with OTP, card and no summary', async () => {
        const element = build();
        getRecord.emit(record({ CaseNumber: '00001042', Status: 'Working', Priority: 'High', Subject: 'Block my card', Origin: 'Portal',
            Escalation_Level__c: 'L2', SLA_Breached__c: false, OTP_Verified__c: true, Approval_Status__c: null, Card_Last4__c: '4321' }, 'Card Block', 'Priya Sharma'));
        await flush();
        expect(one(element, 'type').textContent).toBe('Card Block');
        expect(one(element, 'number').textContent).toBe('00001042');
        expect(one(element, 'customer').textContent).toBe('Priya Sharma');
        expect(one(element, 'priority').className).toContain('nxc-pill_bad');
        expect(one(element, 'status').textContent).toBe('Working');
        const steps = all(element, 'journey-step');
        expect(steps[0].className).toContain('nxc-step_done');
        expect(steps[1].className).toContain('nxc-step_current');
        expect(one(element, 'escalation').textContent).toBe('L2');
        expect(one(element, 'sla').textContent).toBe('On track');
        expect(one(element, 'otp').textContent).toBe('Verified');
        expect(one(element, 'approval').textContent).toBe('Not Required');
        expect(all(element, 'detail')[0].textContent).toContain('•••• •••• •••• 4321');
        expect(one(element, 'no-summary')).not.toBeNull();
        expect(one(element, 'resolution')).toBeNull();
    });

    it('shows an escalated fee dispute above the agent limit with a breached SLA', async () => {
        const element = build();
        getRecord.emit(record({ CaseNumber: '00001043', Status: 'Escalated', Priority: 'Low', Escalation_Level__c: 'L3', SLA_Breached__c: true,
            Approval_Status__c: 'Pending', Disputed_Amount__c: 500, Reversal_Amount__c: 1500, Above_Agent_Limit__c: true,
            AI_Case_Summary__c: 'Customer disputes a fee.' }, 'Fee Dispute'));
        await flush();
        const steps = all(element, 'journey-step');
        expect(steps[1].className).toContain('nxc-step_escalated');
        expect(steps[1].textContent).toContain('Escalated');
        expect(one(element, 'sla').textContent).toBe('Breached');
        expect(one(element, 'otp').textContent).toBe('Not needed');
        expect(one(element, 'approval').textContent).toBe('Pending');
        const rows = all(element, 'detail');
        expect(rows).toHaveLength(2);
        expect(rows[1].textContent).toContain('above agent limit');
        expect(one(element, 'summary').textContent).toBe('Customer disputes a fee.');
        expect(one(element, 'priority').className).toContain('nxc-pill_good');
    });

    it('shows a closed address change with statement period, resolution and missing OTP', async () => {
        const element = build();
        getRecord.emit(record({ CaseNumber: '00001044', Status: 'Closed', OTP_Verified__c: false, New_Address__c: '1 Demo Street',
            Statement_From__c: '2026-11-01', Statement_To__c: null, Resolution_Notes__c: 'Address updated.', Resolution_Hours__c: 5.25 }, 'Address Change'));
        await flush();
        const steps = all(element, 'journey-step');
        expect(steps[2].className).toContain('nxc-step_closed');
        expect(steps[0].className).toContain('nxc-step_done');
        expect(one(element, 'otp').textContent).toBe('Not verified');
        expect(one(element, 'resolution').textContent).toContain('5.3 h');
        expect(all(element, 'detail')[1].textContent).toContain('2026-11-01 to ?');
        expect(one(element, 'priority')).toBeNull();
        expect(one(element, 'escalation').textContent).toBe('L1');
    });

    it('treats an unknown status as the first step and shows a default type', async () => {
        const element = build();
        getRecord.emit(record({ CaseNumber: '1', Status: 'On Hold' }));
        await flush();
        expect(all(element, 'journey-step')[0].className).toContain('nxc-step_current');
        expect(one(element, 'type').textContent).toBe('Service request');
        expect(one(element, 'subject')).toBeNull();
    });

    it('shows an error when the case cannot be read', async () => {
        const element = build();
        getRecord.error();
        await flush();
        expect(one(element, 'error')).not.toBeNull();
    });
});
