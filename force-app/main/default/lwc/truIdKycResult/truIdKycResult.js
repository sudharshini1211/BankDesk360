// truIdKycResult - KYC via TruID OCR
// Shows the result of the TruID document check: one row per document (PAN, Aadhaar) with a
// coloured status badge, plus the name read from the card, masked PAN, Aadhaar last 4 digits,
// name match, retry count "x of 3", error message and when it was checked.
//
// Used in two places:
//   1. Screen flow "BD360 TruID KYC Check" - the flow passes the TruIdKycService result in.
//   2. kycResultPanel on the Application Form page - passes the saved OCR fields in.
// It only displays values; it never calls Apex.
import { LightningElement, api } from 'lwc';

// Badge colour per status: green = good, red = problem, amber = not final yet
const BADGE_CLASS = {
    Verified: 'slds-badge slds-theme_success',
    Mismatch: 'slds-badge slds-theme_error',
    Error: 'slds-badge slds-theme_error',
    'Document Missing': 'slds-badge slds-theme_error',
    Unreadable: 'slds-badge slds-theme_warning',
    Retrying: 'slds-badge slds-theme_warning'
};

// Coloured left edge of each document card (same meaning as the badge)
const CARD_TONE = {
    Verified: 'nxk-doc_good',
    Mismatch: 'nxk-doc_bad',
    Error: 'nxk-doc_bad',
    'Document Missing': 'nxk-doc_bad',
    Unreadable: 'nxk-doc_wait',
    Retrying: 'nxk-doc_wait'
};

export default class TruIdKycResult extends LightningElement {
    @api applicationName;
    @api panStatus;
    @api aadhaarStatus;
    @api ocrName;
    @api maskedPan;
    @api aadhaarLast4;
    @api nameMatch;
    @api retryCount;
    @api maxRetries;
    @api errorMessage;
    @api checkedOn;
    @api retryScheduled;
    @api kycMethod;        // OCR / DigiLocker / OKYC / Simulator
    @api dobMatch;         // DigiLocker and OKYC: date of birth on the document matches the applicant
    @api hideTitle = false; // kycResultPanel already has its own card title

    // One row per document, ready for the template
    get documents() {
        return [
            { type: 'PAN card', status: this.panStatus, detail: this.maskedPan },
            { type: 'Aadhaar card', status: this.aadhaarStatus, detail: this.aadhaarLast4 ? 'XXXX XXXX ' + this.aadhaarLast4 : null }
        ].map((row, index) => ({
            ...row,
            key: row.type,
            label: row.status || 'Not checked',
            badgeClass: BADGE_CLASS[row.status] || 'slds-badge',
            cardClass: 'nxk-doc ' + (CARD_TONE[row.status] || ''),
            style: '--i:' + index,
            detail: row.detail || '-'
        }));
    }

    // Fills the small retry meter: 0 of 3 = empty, 3 of 3 = full (scaleX keeps it GPU friendly)
    get retryStyle() {
        const used = this.retryCount ? this.retryCount : 0;
        const limit = this.maxRetries ? this.maxRetries : 3;
        return 'transform: scaleX(' + Math.min(used / limit, 1) + ');';
    }

    get hasResult() {
        return Boolean(this.panStatus || this.aadhaarStatus || this.errorMessage);
    }

    get nameMatchLabel() {
        if (!this.ocrName) {
            return '-';
        }
        return this.nameMatch ? 'Yes' : 'No';
    }

    get nameMatchClass() {
        if (!this.ocrName) {
            return '';
        }
        return this.nameMatch ? 'slds-text-color_success' : 'slds-text-color_error';
    }

    // "1 of 3"
    get retryLabel() {
        const used = this.retryCount ? this.retryCount : 0;
        const limit = this.maxRetries ? this.maxRetries : 3;
        return used + ' of ' + limit;
    }

    get showTitle() {
        return !this.hideTitle;
    }

    // DigiLocker reads documents from the issuer, OKYC reads Aadhaar e-KYC after an OTP, OCR reads an image
    get titleText() {
        if (this.kycMethod === 'DigiLocker') {
            return 'DigiLocker document check';
        }
        return this.kycMethod === 'OKYC' ? 'Aadhaar OTP check' : 'TruID document check';
    }

    get methodLabel() {
        return this.kycMethod === 'OKYC' ? 'Aadhaar OKYC' : this.kycMethod || '-';
    }

    // The date-of-birth row is shown for DigiLocker and OKYC results (OCR does not compare the DOB)
    get showDob() {
        return this.kycMethod === 'DigiLocker' || this.kycMethod === 'OKYC';
    }

    get dobMatchLabel() {
        return this.dobMatch ? 'Yes' : 'No';
    }

    get dobMatchClass() {
        return this.dobMatch ? 'slds-text-color_success' : 'slds-text-color_error';
    }

    get displayName() {
        return this.ocrName || '-';
    }
}
