// Jest tests for truIdKycResult (KYC via TruID OCR). Run with: npm run test:unit
import { createElement } from 'lwc';
import TruIdKycResult from 'c/truIdKycResult';

// Builds the component with the given values and adds it to the page
function render(values) {
    const element = createElement('c-tru-id-kyc-result', { is: TruIdKycResult });
    Object.assign(element, values);
    document.body.appendChild(element);
    return element;
}

const all = (element, id) => element.shadowRoot.querySelectorAll(`[data-id="${id}"]`);
const one = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);

describe('c-tru-id-kyc-result', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('shows green badges, name match and retries for a verified check', () => {
        const element = render({
            applicationName: 'AF-00000020',
            panStatus: 'Verified',
            aadhaarStatus: 'Verified',
            ocrName: 'Priya Sharma',
            maskedPan: 'XXXXXX234A',
            aadhaarLast4: '9012',
            nameMatch: true,
            retryCount: 1,
            maxRetries: 3
        });
        const badges = all(element, 'badge');
        expect(badges).toHaveLength(2);
        expect(badges[0].className).toContain('slds-theme_success');
        expect(badges[0].textContent).toBe('Verified');
        expect(one(element, 'name-match').textContent).toBe('Yes');
        expect(one(element, 'retries').textContent).toBe('1 of 3');
        expect(element.shadowRoot.textContent).toContain('XXXX XXXX 9012');
        expect(element.shadowRoot.textContent).toContain('XXXXXX234A');
        expect(one(element, 'error')).toBeNull();
    });

    it('shows red and amber badges, the error and the retry note', () => {
        const element = render({
            panStatus: 'Mismatch',
            aadhaarStatus: 'Retrying',
            ocrName: 'Rohan Gupta',
            nameMatch: false,
            errorMessage: 'PAN: name does not match the application.',
            retryScheduled: true
        });
        const badges = all(element, 'badge');
        expect(badges[0].className).toContain('slds-theme_error');
        expect(badges[1].className).toContain('slds-theme_warning');
        expect(one(element, 'name-match').textContent).toBe('No');
        expect(one(element, 'retries').textContent).toBe('0 of 3');
        expect(one(element, 'error').textContent).toContain('name does not match');
        expect(one(element, 'retry-note')).not.toBeNull();
    });

    it('shows a plain badge for a document that was not checked and a missing document in red', () => {
        const element = render({ aadhaarStatus: 'Document Missing', errorMessage: 'Aadhaar file not found.' });
        const badges = all(element, 'badge');
        expect(badges[0].textContent).toBe('Not checked');
        expect(badges[0].className).toBe('slds-badge');
        expect(badges[1].className).toContain('slds-theme_error');
        expect(one(element, 'name-match').textContent).toBe('-');
    });

    it('shows the DigiLocker method, title and date-of-birth match', () => {
        const element = render({ kycMethod: 'DigiLocker', panStatus: 'Verified', aadhaarStatus: 'Mismatch', ocrName: 'Priya Sharma',
            nameMatch: true, dobMatch: false });
        expect(element.shadowRoot.querySelector('h2').textContent).toContain('DigiLocker document check');
        expect(one(element, 'method').textContent).toBe('DigiLocker');
        expect(one(element, 'dob-match').textContent).toBe('No');
        expect(one(element, 'dob-match').className).toContain('slds-text-color_error');
    });

    it('shows the Aadhaar OKYC method, title and date-of-birth match', () => {
        const element = render({ kycMethod: 'OKYC', aadhaarStatus: 'Verified', aadhaarLast4: '9012', ocrName: 'PRIYA SHARMA',
            nameMatch: true, dobMatch: true });
        expect(element.shadowRoot.querySelector('h2').textContent).toContain('Aadhaar OTP check');
        expect(one(element, 'method').textContent).toBe('Aadhaar OKYC');
        expect(one(element, 'dob-match').textContent).toBe('Yes');
    });

    it('hides the date-of-birth row for OCR results', () => {
        const element = render({ kycMethod: 'OCR', panStatus: 'Verified', dobMatch: true });
        expect(one(element, 'dob-match')).toBeNull();
        expect(one(element, 'method').textContent).toBe('OCR');
        element.kycMethod = 'DigiLocker';
        return Promise.resolve().then(() => {
            expect(one(element, 'dob-match').textContent).toBe('Yes');
        });
    });

    it('shows an empty message before any check and can hide its title', () => {
        const element = render({ hideTitle: true });
        expect(one(element, 'empty')).not.toBeNull();
        expect(element.shadowRoot.querySelector('h2')).toBeNull();
    });
});
