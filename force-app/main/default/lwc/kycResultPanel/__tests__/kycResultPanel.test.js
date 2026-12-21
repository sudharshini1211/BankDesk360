import { createElement } from 'lwc';
import KycResultPanel from 'c/kycResultPanel';
import { getRecord } from 'lightning/uiRecordApi';

const one = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);
const all = (el, id) => el.shadowRoot.querySelectorAll(`[data-id="${id}"]`);
const flush = () => Promise.resolve();

// Builds a getRecord-style response from simple field values
function record(values) {
    const fields = {};
    Object.keys(values).forEach((name) => {
        fields[name] = { value: values[name], displayValue: null };
    });
    return { apiName: 'ApplicationForm', id: 'a0X000000000001', fields };
}

function build() {
    const element = createElement('c-kyc-result-panel', { is: KycResultPanel });
    element.recordId = 'a0X000000000001';
    document.body.appendChild(element);
    return element;
}

describe('c-kyc-result-panel', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('shows a skeleton while loading', () => {
        const element = build();
        expect(element.shadowRoot.querySelector('.nxp-skel')).not.toBeNull();
    });

    it('shows journey, tiles and risk scale for an application under review', async () => {
        const element = build();
        getRecord.emit(record({ Status__c: 'Under Review', KYC_Status__c: 'Completed', KYC_Result__c: 'Match', KYC_Score__c: 92, PEP_Flag__c: false, Risk_Rating__c: 'Premium', Risk_Points__c: 40, Risk_Reason__c: 'High deposit' }));
        await flush();
        expect(one(element, 'status').textContent).toBe('Under Review');
        const steps = all(element, 'journey-step');
        expect(steps).toHaveLength(4);
        expect(steps[1].className).toContain('nxp-step_done');
        expect(steps[2].className).toContain('nxp-step_current');
        expect(one(element, 'kyc-result').textContent).toBe('Match');
        expect(one(element, 'pep').textContent).toBe('No');
        expect(one(element, 'rating').className).toContain('slds-theme_error');
        expect(element.shadowRoot.querySelector('.nxp-risk-seg_on').textContent).toBe('Premium');
        expect(one(element, 'reason').textContent).toBe('High deposit');
        expect(one(element, 'failed')).toBeNull();
        expect(element.shadowRoot.querySelector('c-tru-id-kyc-result')).toBeNull();
    });

    it('shows the decision tone, KYC failure and the TruID result', async () => {
        const element = build();
        getRecord.emit(record({ Status__c: 'Rejected', KYC_Status__c: 'Failed', PEP_Flag__c: true, PAN_OCR_Status__c: 'Error', OCR_Error__c: 'TruID 503' }));
        await flush();
        const steps = all(element, 'journey-step');
        expect(steps[3].className).toContain('nxp-step_neutral');
        expect(steps[3].textContent).toContain('Rejected');
        expect(one(element, 'failed').textContent).toContain('TruID 503');
        expect(one(element, 'pep').textContent).toBe('PEP');
        expect(one(element, 'rating').textContent).toBe('Not rated yet');
        expect(element.shadowRoot.querySelector('c-tru-id-kyc-result')).not.toBeNull();
    });

    it('shows a simulator message when KYC failed without a TruID error, and Draft as first step', async () => {
        const element = build();
        getRecord.emit(record({ Status__c: null, KYC_Status__c: 'Failed', Risk_Rating__c: 'Personal' }));
        await flush();
        expect(one(element, 'failed').textContent).toContain('Retry KYC');
        expect(all(element, 'journey-step')[0].className).toContain('nxp-step_current');
        expect(one(element, 'rating').className).toContain('slds-theme_success');
        expect(one(element, 'kyc-status').textContent).toBe('Failed');
    });

    it('shows an error when the record cannot be read', async () => {
        const element = build();
        getRecord.error();
        await flush();
        expect(one(element, 'error')).not.toBeNull();
    });
});
