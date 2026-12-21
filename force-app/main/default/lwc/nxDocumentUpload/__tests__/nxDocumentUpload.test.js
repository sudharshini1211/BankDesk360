// nxDocumentUpload: browser checks, upload through Apex, flow validation and output events
import { createElement } from 'lwc';
import NxDocumentUpload from 'c/nxDocumentUpload';
import uploadDocument from '@salesforce/apex/PortalApplicationService.uploadDocument';

jest.mock('@salesforce/apex/PortalApplicationService.uploadDocument', () => ({ default: jest.fn() }), { virtual: true });

// FileReader in jsdom finishes on a later tick, so wait a little longer than one tick
const flush = () => new Promise((resolve) => setTimeout(resolve, 30));

function create() {
    const element = createElement('c-nx-document-upload', { is: NxDocumentUpload });
    element.applicationId = 'a0X000000000001';
    element.uploadToken = 'token-123';
    document.body.appendChild(element);
    return element;
}

/** Puts a fake file into the file input and fires "change". */
function pick(element, type, name, size, content = 'hello') {
    const input = element.shadowRoot.querySelector(`input[data-type="${type}"]`);
    const file = new File([content], name, { type: 'application/pdf' });
    Object.defineProperty(file, 'size', { value: size });
    Object.defineProperty(input, 'files', { value: [file], configurable: true });
    input.dispatchEvent(new CustomEvent('change'));
}

describe('c-nx-document-upload', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        jest.clearAllMocks();
    });

    it('blocks Next until both files are uploaded, then tells the flow', async () => {
        uploadDocument.mockResolvedValue();
        const element = create();
        const changes = [];
        element.addEventListener('lightning__flowattributechange', (event) => changes.push(event.detail));
        expect(element.validate().isValid).toBe(false);

        pick(element, 'PAN', 'pan.pdf', 1000);
        await flush();
        expect(uploadDocument).toHaveBeenCalledWith(expect.objectContaining({
            applicationId: 'a0X000000000001', uploadToken: 'token-123', documentType: 'PAN', fileName: 'pan.pdf'
        }));
        expect(uploadDocument.mock.calls[0][0].base64Data).toBe(btoa('hello'));
        expect(element.validate().isValid).toBe(false);

        pick(element, 'Aadhaar', 'aadhaar.png', 1000);
        await flush();
        expect(element.validate()).toEqual({ isValid: true });
        expect(element.panUploaded).toBe(true);
        expect(element.aadhaarUploaded).toBe(true);
        expect(changes.length).toBe(2); // one flow attribute change per uploaded document
        expect(element.shadowRoot.querySelector('.slot_done')).not.toBeNull();
    });

    it('rejects wrong file types and big files in the browser', async () => {
        const element = create();
        pick(element, 'PAN', 'virus.exe', 100);
        await flush();
        expect(element.shadowRoot.querySelector('.status').textContent).toContain('PDF, JPG or PNG');
        pick(element, 'PAN', 'huge.jpg', 4 * 1024 * 1024);
        await flush();
        expect(element.shadowRoot.querySelector('.status').textContent).toContain('3 MB');
        expect(uploadDocument).not.toHaveBeenCalled();
    });

    it('shows the server message when the upload fails and keeps Next blocked', async () => {
        uploadDocument.mockRejectedValueOnce({ body: { message: 'Your session has ended. Please start the application again.' } });
        uploadDocument.mockRejectedValueOnce(new Error('offline'));
        const element = create();
        pick(element, 'Aadhaar', 'a.pdf', 10);
        await flush();
        expect(element.shadowRoot.querySelector('.slot_error .status').textContent).toContain('session has ended');
        pick(element, 'Aadhaar', 'a.pdf', 10);
        await flush();
        expect(element.shadowRoot.querySelector('.slot_error .status').textContent).toContain('Upload failed');
        expect(element.validate().isValid).toBe(false);
    });

    it('ignores an empty file choice and accepts preset flow values', () => {
        const element = create();
        element.panUploaded = true;
        element.aadhaarUploaded = true;
        const input = element.shadowRoot.querySelector('input[data-type="PAN"]');
        Object.defineProperty(input, 'files', { value: [], configurable: true });
        input.dispatchEvent(new CustomEvent('change'));
        expect(uploadDocument).not.toHaveBeenCalled();
        expect(element.validate().isValid).toBe(true);
    });
});
