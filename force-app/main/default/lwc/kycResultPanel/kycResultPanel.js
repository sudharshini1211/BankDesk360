// kycResultPanel - BBB-19 / BBB-20, plus KYC via TruID OCR
// Shows the KYC result and the risk rating at the top of an Application Form record page,
// and below it the latest TruID document check (reuses the truIdKycResult component).
// No Apex needed: @wire(getRecord) reads the fields directly, and it respects field-level
// security, so a user without access to Risk Rating simply sees it empty.
// The TruID fields are "optional fields": a user without access to them still sees the panel.
import { LightningElement, api, wire } from 'lwc';
import { getRecord, getFieldValue } from 'lightning/uiRecordApi';

import STATUS from '@salesforce/schema/ApplicationForm.Status__c';
import KYC_STATUS from '@salesforce/schema/ApplicationForm.KYC_Status__c';
import KYC_RESULT from '@salesforce/schema/ApplicationForm.KYC_Result__c';
import KYC_SCORE from '@salesforce/schema/ApplicationForm.KYC_Score__c';
import PEP_FLAG from '@salesforce/schema/ApplicationForm.PEP_Flag__c';
import RISK_RATING from '@salesforce/schema/ApplicationForm.Risk_Rating__c';
import RISK_POINTS from '@salesforce/schema/ApplicationForm.Risk_Points__c';
import RISK_REASON from '@salesforce/schema/ApplicationForm.Risk_Reason__c';
// KYC via TruID OCR
import PAN_OCR_STATUS from '@salesforce/schema/ApplicationForm.PAN_OCR_Status__c';
import AADHAAR_OCR_STATUS from '@salesforce/schema/ApplicationForm.Aadhaar_OCR_Status__c';
import OCR_NAME from '@salesforce/schema/ApplicationForm.OCR_Name__c';
import OCR_PAN from '@salesforce/schema/ApplicationForm.OCR_PAN_Number__c';
import OCR_AADHAAR_LAST4 from '@salesforce/schema/ApplicationForm.OCR_Aadhaar_Last4__c';
import OCR_NAME_MATCH from '@salesforce/schema/ApplicationForm.OCR_Name_Match__c';
import OCR_CHECKED_ON from '@salesforce/schema/ApplicationForm.OCR_Checked_On__c';
import OCR_RETRY_COUNT from '@salesforce/schema/ApplicationForm.OCR_Retry_Count__c';
import OCR_ERROR from '@salesforce/schema/ApplicationForm.OCR_Error__c';
// KYC via DigiLocker
import KYC_METHOD from '@salesforce/schema/ApplicationForm.KYC_Method__c';
import OCR_DOB_MATCH from '@salesforce/schema/ApplicationForm.OCR_DOB_Match__c';

const FIELDS = [STATUS, KYC_STATUS, KYC_RESULT, KYC_SCORE, PEP_FLAG, RISK_RATING, RISK_POINTS, RISK_REASON];
const OCR_FIELDS = [PAN_OCR_STATUS, AADHAAR_OCR_STATUS, OCR_NAME, OCR_PAN, OCR_AADHAAR_LAST4, OCR_NAME_MATCH,
    OCR_CHECKED_ON, OCR_RETRY_COUNT, OCR_ERROR, KYC_METHOD, OCR_DOB_MATCH];

// Decision step colour. A rejected application uses Neutral, never red (Nexora design rules).
const DECISION_TONE = {
    Approved: 'nxp-step_good',
    Rejected: 'nxp-step_neutral',
    'Documents Requested': 'nxp-step_wait'
};

// Customer level from the opening deposit (10 Dec): Personal < Priority < Premium (Premium goes to L2 review)
const RISK_ORDER = ['Personal', 'Priority', 'Premium'];

export default class KycResultPanel extends LightningElement {
    @api recordId; // given automatically by the record page

    @wire(getRecord, { recordId: '$recordId', fields: FIELDS, optionalFields: OCR_FIELDS })
    application;

    get hasData() {
        return this.application && this.application.data;
    }

    get errorMessage() {
        return this.application && this.application.error ? 'Could not load the KYC result.' : null;
    }

    value(field) {
        return getFieldValue(this.application.data, field);
    }

    get status() { return this.value(STATUS); }
    get kycStatus() { return this.value(KYC_STATUS) || 'Not started'; }
    get kycResult() { return this.value(KYC_RESULT) || '-'; }
    get kycScore() { return this.value(KYC_SCORE); }
    get isPep() { return this.value(PEP_FLAG) === true; }
    get riskRating() { return this.value(RISK_RATING) || 'Not rated yet'; }
    get riskPoints() { return this.value(RISK_POINTS); }
    get riskReason() { return this.value(RISK_REASON); }
    get kycFailed() { return this.value(KYC_STATUS) === 'Failed'; }

    // ---- KYC via TruID OCR (latest result saved on the application)
    get panStatus() { return this.value(PAN_OCR_STATUS); }
    get aadhaarStatus() { return this.value(AADHAAR_OCR_STATUS); }
    get ocrName() { return this.value(OCR_NAME); }
    get maskedPan() { return this.value(OCR_PAN); }
    get aadhaarLast4() { return this.value(OCR_AADHAAR_LAST4); }
    get nameMatch() { return this.value(OCR_NAME_MATCH) === true; }
    get checkedOn() { return this.value(OCR_CHECKED_ON); }
    get retryCount() { return this.value(OCR_RETRY_COUNT); }
    get ocrError() { return this.value(OCR_ERROR); }
    get kycMethod() { return this.value(KYC_METHOD); }
    get dobMatch() { return this.value(OCR_DOB_MATCH) === true; }
    get hasOcrResult() { return Boolean(this.panStatus || this.aadhaarStatus || this.ocrError); }

    // The failed-KYC warning: the TruID error when there is one, otherwise the simulator message
    get failedMessage() {
        return this.ocrError || 'The KYC service did not answer. Use the "Retry KYC" button.';
    }

    // ---- Application journey (Draft -> Submitted -> Under Review -> Decision) ----
    // The last step shows the real outcome: Approved (green), Rejected (neutral grey, never red)
    // or Documents Requested (amber).
    get journey() {
        const status = this.status || 'Draft';
        const order = ['Draft', 'Submitted', 'Under Review'];
        const isDecision = !order.includes(status);
        const position = isDecision ? 3 : order.indexOf(status);
        const names = ['Draft', 'Submitted', 'Under review', isDecision ? status : 'Decision'];
        return names.map((name, index) => {
            let state = 'todo';
            if (index < position) {
                state = 'done';
            } else if (index === position) {
                state = 'current';
            }
            let tone = '';
            if (index === 3 && isDecision) {
                tone = DECISION_TONE[status] || '';
            }
            return {
                key: 'j-' + index,
                name,
                number: index + 1,
                isDone: state === 'done',
                css: 'nxp-step nxp-step_' + state + ' ' + tone,
                ariaCurrent: state === 'current' ? 'step' : null
            };
        });
    }

    // KYC status tile colour
    get kycStatusClass() {
        const tones = { Completed: 'nxp-tile nxp-tile_good', Failed: 'nxp-tile nxp-tile_bad', Pending: 'nxp-tile nxp-tile_wait' };
        return tones[this.value(KYC_STATUS)] || 'nxp-tile';
    }

    // KYC result tile colour
    get kycResultClass() {
        const tones = { Match: 'nxp-tile nxp-tile_good', 'No Match': 'nxp-tile nxp-tile_bad', 'Manual Review': 'nxp-tile nxp-tile_wait' };
        return tones[this.value(KYC_RESULT)] || 'nxp-tile';
    }

    get pepClass() {
        return this.isPep ? 'nxp-tile nxp-tile_bad' : 'nxp-tile nxp-tile_good';
    }

    // Risk scale: the four categories in order, the current one highlighted
    get riskScale() {
        const current = this.value(RISK_RATING);
        return RISK_ORDER.map((name, index) => ({
            key: name,
            name,
            css: 'nxp-risk-seg nxp-risk_' + index + (name === current ? ' nxp-risk-seg_on' : ''),
            ariaCurrent: name === current ? 'true' : null
        }));
    }

    // Colour of the level badge: Personal green, Priority amber, Premium red (L2 Compliance review)
    get ratingClass() {
        const colours = {
            Personal: 'slds-badge slds-theme_success',
            Priority: 'slds-badge slds-theme_warning',
            Premium: 'slds-badge slds-theme_error'
        };
        return colours[this.value(RISK_RATING)] || 'slds-badge';
    }
}
