// digiLockerLink - KYC via DigiLocker (TruID)
// Flow screen component used by "Verify with DigiLocker": shows the DigiLocker link returned by
// TruIdDigiLockerService.startSession, with an Open button and a Copy button, and tells the officer
// what to do next (customer signs in, gives consent, then the officer pastes the address the
// browser lands on and clicks "Complete DigiLocker"). It only displays values; no Apex.
import { LightningElement, api } from 'lwc';

export default class DigiLockerLink extends LightningElement {
    @api url;              // DigiLocker authorization link
    @api linkValidMinutes; // how long the link works (TruID: 10 minutes)
    @api applicationName;

    copied = false;
    copyFailed = false;

    get hasUrl() {
        return Boolean(this.url);
    }

    get validText() {
        return this.linkValidMinutes ? 'The link works for ' + this.linkValidMinutes + ' minutes.' : '';
    }

    // Copies the link to the clipboard (falls back to selecting the text box if the browser blocks it)
    async handleCopy() {
        this.copied = false;
        this.copyFailed = false;
        try {
            await navigator.clipboard.writeText(this.url);
            this.copied = true;
        } catch {
            this.copyFailed = true;
            const box = this.template.querySelector('[data-id="link-text"]');
            if (box) {
                box.select();
            }
        }
    }
}
