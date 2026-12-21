import { createElement } from 'lwc';
import NexoraRecordSummary, { toneFor } from 'c/nexoraRecordSummary';
import { getRecord } from 'lightning/uiRecordApi';
import { getObjectInfo } from 'lightning/uiObjectInfoApi';

const one = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);
const all = (el, id) => el.shadowRoot.querySelectorAll(`[data-id="${id}"]`);
const flush = () => Promise.resolve();

function build(props) {
    const element = createElement('c-nexora-record-summary', { is: NexoraRecordSummary });
    Object.assign(element, { recordId: 'a01000000000001', objectApiName: 'IssuedCard' }, props);
    document.body.appendChild(element);
    return element;
}

const field = (value, displayValue = null) => ({ value, displayValue });

describe('c-nexora-record-summary', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('maps status words to tones', () => {
        expect(toneFor('Active')).toBe('good');
        expect(toneFor('Pending')).toBe('wait');
        expect(toneFor('Blocked')).toBe('bad');
        expect(toneFor(false)).toBe('bad');
        expect(toneFor(null)).toBe('neutral');
        expect(toneFor('Something')).toBe('neutral');
    });

    it('shows title, status pill and key field tiles with labels', async () => {
        const element = build({ eyebrow: 'Debit card', statusField: 'Card_Status__c', fieldList: 'Masked_Card_Number__c, ExpiryDate,IsVirtual__c,Missing__c,Note__c,NameOnCard,A,B' });
        expect(one(element, 'eyebrow').textContent).toBe('Debit card');
        expect(element.shadowRoot.querySelector('.nxs-skel-title')).not.toBeNull();
        getObjectInfo.emit({ label: 'Issued Card', fields: { Masked_Card_Number__c: { label: 'Masked Card Number' }, ExpiryDate: { label: 'Expiry Date' } } });
        getRecord.emit({ fields: {
            Name: field('Card 1'), Card_Status__c: field('Blocked'), Masked_Card_Number__c: field('XXXX-1234'),
            ExpiryDate: field('2030-12-31', '31/12/2030'), IsVirtual__c: field(true), Note__c: field(null), NameOnCard: field(false)
        } });
        await flush();
        expect(one(element, 'title').textContent).toBe('Card 1');
        expect(one(element, 'status').textContent).toBe('Blocked');
        expect(one(element, 'status').className).toContain('nxs-pill_bad');
        const tiles = all(element, 'tile');
        expect(tiles).toHaveLength(5);
        expect(tiles[0].textContent).toContain('Masked Card Number');
        expect(tiles[1].textContent).toContain('31/12/2030');
        expect(tiles[2].textContent).toContain('Yes');
        expect(tiles[3].textContent).toContain('—');
        expect(tiles[4].textContent).toContain('No');
    });

    it('uses the object label, no status and an empty title dash', async () => {
        const element = build({ fieldList: '' });
        getObjectInfo.emit({ label: 'Issued Card', fields: {} });
        getRecord.emit({ fields: { Name: field(null) } });
        await flush();
        expect(one(element, 'eyebrow').textContent).toBe('Issued Card');
        expect(one(element, 'title').textContent).toBe('—');
        expect(one(element, 'status')).toBeNull();
        expect(all(element, 'tile')).toHaveLength(0);
    });

    it('shows an error', async () => {
        const element = build();
        getRecord.error();
        await flush();
        expect(one(element, 'error')).not.toBeNull();
    });
});
