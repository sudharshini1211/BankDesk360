import { createElement } from 'lwc';
import NexoraCustomer360, { maskTail } from 'c/nexoraCustomer360';
import { getRecord } from 'lightning/uiRecordApi';
import { getRelatedListRecords } from 'lightning/uiRelatedListApi';
import getMySummary from '@salesforce/apex/PortalDataController.getMySummary';
import getMyTransactions from '@salesforce/apex/PortalDataController.getMyTransactions';
import { mockNavigate } from 'lightning/navigation';

// Small stand-in for lightning/navigation that records every Navigate call
jest.mock('lightning/navigation', () => {
    const Navigate = Symbol('Navigate');
    const navigate = jest.fn();
    const NavigationMixin = (Base) => class extends Base {
        [Navigate](pageRef) {
            navigate(pageRef);
        }
    };
    NavigationMixin.Navigate = Navigate;
    return { NavigationMixin, mockNavigate: navigate };
}, { virtual: true });
const getNavigateCalledWith = () => mockNavigate.mock.calls[mockNavigate.mock.calls.length - 1][0];

jest.mock('@salesforce/apex/PortalDataController.getMySummary', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });
jest.mock('@salesforce/apex/PortalDataController.getMyTransactions', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });

const one = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);
const all = (el, id) => el.shadowRoot.querySelectorAll(`[data-id="${id}"]`);
const flush = () => Promise.resolve();

function account(values, sourceName) {
    const fields = {};
    Object.keys(values).forEach((name) => {
        fields[name] = { value: values[name], displayValue: null };
    });
    if (sourceName) {
        fields.Source_Application__r = { value: { fields: { Name: { value: sourceName } } }, displayValue: sourceName };
    }
    return { apiName: 'Account', id: '001000000000001', fields };
}

function caseRecord(id, number, status, closed, type) {
    return {
        fields: {
            Id: { value: id }, CaseNumber: { value: number }, Status: { value: status }, Subject: { value: null },
            IsClosed: { value: closed }, CreatedDate: { value: '2026-12-02T10:00:00Z' },
            RecordType: type ? { value: { fields: { Name: { value: type } } } } : { value: null }
        }
    };
}

function build() {
    const element = createElement('c-nexora-customer360', { is: NexoraCustomer360 });
    element.recordId = '001000000000001';
    document.body.appendChild(element);
    return element;
}

describe('c-nexora-customer360', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('masks numbers', () => {
        expect(maskTail('1234 5678 9012')).toBe('•••• 9012');
        expect(maskTail(null)).toBe('••••');
    });

    it('shows skeletons while loading', () => {
        const element = build();
        expect(element.shadowRoot.querySelector('.nx3-skel-head')).not.toBeNull();
        expect(element.shadowRoot.querySelector('.nx3-skel-line')).not.toBeNull();
    });

    it('shows the full customer view', async () => {
        const element = build();
        getRecord.emit(account({ Name: 'Priya Sharma', PersonEmail: 'priya@nexorabank.example', Phone: '9000000001', PersonMailingCity: 'Pune',
            Customer_Since__c: '2026-12-02', Risk_Rating__c: 'Premium', Risk_Reason__c: 'High deposit', Service_Flag__c: 'Enhanced checks',
            WhatsApp_Opt_In__c: true, Source_Application__c: '13X000000000001' }, 'AF-00000015'));
        getMySummary.emit({ customerName: 'Priya Sharma', accounts: [
            { id: 'fa1', name: 'Savings', accountNumber: '50100012344321', accountType: 'Savings', balance: 125000 },
            { id: 'fa2', name: 'Current', accountNumber: null, accountType: null, balance: -500 }
        ], cards: [
            { id: 'c1', maskedNumber: 'XXXX-XXXX-XXXX-4321', status: 'Active', expiryDate: '2030-12-31' },
            { id: 'c2', maskedNumber: 'XXXX-XXXX-XXXX-9999', status: 'Blocked', expiryDate: null }
        ] });
        getMyTransactions.emit([
            { id: 't1', transactionDate: '2026-12-02T10:00:00Z', description: 'Salary', amount: 50000, isCredit: true, isFee: false, accountName: 'Savings' },
            { id: 't2', transactionDate: '2026-12-01T10:00:00Z', description: null, amount: 250, isCredit: false, isFee: true, accountName: null }
        ]);
        getRelatedListRecords.emit({ records: [
            caseRecord('500a', '00001013', 'Escalated', false, 'Fee Dispute'),
            caseRecord('500b', '00001010', 'Closed', true, 'Debit Card Request'),
            caseRecord('500c', '00001020', 'New', false, null)
        ] });
        await flush();

        expect(one(element, 'name').textContent).toBe('Priya Sharma');
        expect(element.shadowRoot.querySelector('.nx3-avatar').textContent).toBe('PS');
        expect(one(element, 'risk').className).toContain('nx3-pill_orange');
        expect(one(element, 'enhanced')).not.toBeNull();
        expect(one(element, 'whatsapp')).not.toBeNull();
        expect(one(element, 'since')).not.toBeNull();
        expect(one(element, 'total').textContent).toBe('₹1,24,500.00');
        expect(one(element, 'account-count').textContent).toBe('2');
        expect(one(element, 'card-count').textContent).toBe('1');
        expect(one(element, 'open-count').textContent).toBe('2');
        expect(one(element, 'escalated').textContent).toBe('1 escalated');
        const accounts = all(element, 'account');
        expect(accounts[0].textContent).toContain('•••• 4321');
        expect(accounts[1].textContent).toContain('••••');
        expect(accounts[1].querySelector('.nx3-amount_debit')).not.toBeNull();
        const cards = all(element, 'card');
        expect(cards[0].textContent).toContain('•••• •••• •••• 4321');
        expect(cards[1].className).toContain('nx3-card_blocked');
        const tx = all(element, 'transaction');
        expect(tx[0].textContent).toContain('+ ₹50,000.00');
        expect(tx[1].textContent).toContain('− ₹250.00');
        expect(tx[1].textContent).toContain('Fee');
        const cases = all(element, 'case');
        expect(cases).toHaveLength(2);
        expect(cases[0].textContent).toContain('Fee Dispute');
        expect(cases[1].textContent).toContain('Service request');
        expect(one(element, 'source').textContent).toContain('AF-00000015');
        expect(one(element, 'source').textContent).toContain('High deposit');
    });

    it('opens records from rows by click and keyboard', async () => {
        const element = build();
        getRecord.emit(account({ Name: 'Asha' }));
        getMySummary.emit({ accounts: [{ id: 'fa1', accountNumber: '1111', balance: 10 }], cards: [] });
        getRelatedListRecords.emit({ records: [caseRecord('500a', '1', 'Working', false, 'Card Block')] });
        await flush();
        all(element, 'account')[0].click();
        expect(getNavigateCalledWith().attributes.recordId).toBe('fa1');
        all(element, 'case')[0].dispatchEvent(new KeyboardEvent('keydown', { key: 'Tab' }));
        expect(getNavigateCalledWith().attributes.recordId).toBe('fa1');
        all(element, 'case')[0].dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter' }));
        expect(getNavigateCalledWith().attributes.recordId).toBe('500a');
        expect(one(element, 'risk')).toBeNull();
        expect(one(element, 'escalated')).toBeNull();
        expect(one(element, 'source')).toBeNull();
    });

    it('shows empty states and a load error', async () => {
        const element = build();
        getRecord.error();
        getMySummary.emit({ accounts: [], cards: [] });
        getMyTransactions.emit([]);
        getRelatedListRecords.emit({ records: [] });
        await flush();
        expect(one(element, 'error')).not.toBeNull();
        expect(one(element, 'no-accounts')).not.toBeNull();
        expect(one(element, 'no-cards')).not.toBeNull();
        expect(one(element, 'no-transactions')).not.toBeNull();
        expect(one(element, 'no-cases')).not.toBeNull();
        expect(one(element, 'total').textContent).toBe('₹0.00');
    });
});
