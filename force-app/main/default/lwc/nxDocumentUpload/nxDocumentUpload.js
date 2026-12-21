// nxDocumentUpload - flow screen component for step 3 ("KYC documents") of the website form
// (screen flow BD360_Open_Account_Guest on the Open an Account page).
//
// Two upload slots: PAN card and Aadhaar card. Each file is checked in the browser first
// (PDF / JPG / PNG, max 3 MB) for quick feedback, then sent to PortalApplicationService.uploadDocument,
// which checks everything again on the server and attaches the file to the visitor's own Draft application
// (only with the one-time upload token from the flow).
// The flow cannot go to the next screen until both files are uploaded (validate()).
import { LightningElement, api } from 'lwc';
import { FlowAttributeChangeEvent } from 'lightning/flowSupport';
import uploadDocument from '@salesforce/apex/PortalApplicationService.uploadDocument';

const MAX_BYTES = 3 * 1024 * 1024;
const ALLOWED = ['pdf', 'jpg', 'jpeg', 'png'];

export default class NxDocumentUpload extends LightningElement {
    // ---------- from the flow
    @api applicationId;
    @api uploadToken;

    // ---------- back to the flow (output). The flow is told with FlowAttributeChangeEvent.
    pan = false;
    aadhaar = false;

    @api
    get panUploaded() {
        return this.pan;
    }
    set panUploaded(value) {
        this.pan = value === true;
    }

    @api
    get aadhaarUploaded() {
        return this.aadhaar;
    }
    set aadhaarUploaded(value) {
        this.aadhaar = value === true;
    }

    slots = {
        PAN: { fileName: '', status: 'empty', message: '' },
        Aadhaar: { fileName: '', status: 'empty', message: '' }
    };

    get panSlot() {
        return this.view('PAN', 'PAN card', 'Front side, all 10 characters clearly visible');
    }

    get aadhaarSlot() {
        return this.view('Aadhaar', 'Aadhaar card', 'Front side; we keep only the last 4 digits of the number');
    }

    /** What the template needs for one slot. */
    view(type, title, hint) {
        const slot = this.slots[type];
        return {
            type,
            title,
            hint,
            inputId: 'nx-file-' + type,
            fileName: slot.fileName,
            message: slot.message,
            isUploading: slot.status === 'uploading',
            isDone: slot.status === 'done',
            hasError: slot.status === 'error',
            className: 'slot slot_' + slot.status
        };
    }

    /** Flow calls this when the visitor clicks Next. */
    @api
    validate() {
        if (this.pan && this.aadhaar) {
            return { isValid: true };
        }
        return { isValid: false, errorMessage: 'Please upload both your PAN card and your Aadhaar card.' };
    }

    async handleFile(event) {
        const type = event.target.dataset.type;
        const file = event.target.files && event.target.files[0];
        if (!file) {
            return;
        }
        const problem = this.checkFile(file);
        if (problem) {
            this.setSlot(type, file.name, 'error', problem);
            return;
        }
        this.setSlot(type, file.name, 'uploading', 'Uploading…');
        try {
            const base64Data = await this.readAsBase64(file);
            await uploadDocument({
                applicationId: this.applicationId,
                uploadToken: this.uploadToken,
                documentType: type,
                fileName: file.name,
                base64Data
            });
            this.setSlot(type, file.name, 'done', 'Uploaded');
            this.markUploaded(type, true);
        } catch (error) {
            const message = error && error.body && error.body.message ? error.body.message : 'Upload failed. Please try again.';
            this.setSlot(type, file.name, 'error', message);
            this.markUploaded(type, false);
        }
    }

    /** Quick browser check (the server checks again). Returns an error text or undefined. */
    checkFile(file) {
        const extension = file.name.includes('.') ? file.name.split('.').pop().toLowerCase() : '';
        if (!ALLOWED.includes(extension)) {
            return 'Only PDF, JPG or PNG files can be uploaded.';
        }
        if (file.size > MAX_BYTES) {
            return 'Each file must be 3 MB or smaller.';
        }
        return undefined;
    }

    /** Reads the file and returns only the base64 part ("data:...;base64," is removed). */
    readAsBase64(file) {
        return new Promise((resolve, reject) => {
            const reader = new FileReader();
            reader.onload = () => resolve(String(reader.result).split(',')[1] || '');
            reader.onerror = () => reject(new Error('read failed'));
            reader.readAsDataURL(file);
        });
    }

    setSlot(type, fileName, status, message) {
        this.slots = { ...this.slots, [type]: { fileName, status, message } };
    }

    /** Remembers the result and tells the flow (output variable panUploaded / aadhaarUploaded). */
    markUploaded(type, value) {
        const name = type === 'PAN' ? 'panUploaded' : 'aadhaarUploaded';
        if (type === 'PAN') {
            this.pan = value;
        } else {
            this.aadhaar = value;
        }
        this.dispatchEvent(new FlowAttributeChangeEvent(name, value));
    }
}
