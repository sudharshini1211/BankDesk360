// requestCatalog: the "Card to block" list is a plain <select> filled with the customer's active cards
import { createElement } from 'lwc';
import RequestCatalog, { buildStreet } from 'c/requestCatalog';
import getRequestTypes from '@salesforce/apex/ServiceRequestService.getRequestTypes';
import getMySummary from '@salesforce/apex/PortalDataController.getMySummary';
import getMyFeeTransactions from '@salesforce/apex/ServiceRequestService.getMyFeeTransactions';
import raiseServiceRequestJson from '@salesforce/apex/NexoraPortalController.raiseServiceRequestJson';
import { CurrentPageReference } from 'lightning/navigation';
import getStatement from '@salesforce/apex/StatementService.getStatement';
import { loadJsPdf, buildStatementPdf } from 'c/nexoraStatementPdf';

jest.mock('@salesforce/apex/ServiceRequestService.getRequestTypes', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });
jest.mock('@salesforce/apex/PortalDataController.getMySummary', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });
jest.mock('@salesforce/apex/ServiceRequestService.getMyFeeTransactions', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });
jest.mock('@salesforce/apex/NexoraPortalController.raiseServiceRequestJson', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/StepUpVerificationService.sendOtp', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/StepUpVerificationService.verifyOtp', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/StatementService.getStatement', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('c/nexoraStatementPdf', () => ({ loadJsPdf: jest.fn(), buildStatementPdf: jest.fn() }));

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

describe('c-request-catalog', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        jest.clearAllMocks(); // each test counts its own Apex calls
    });

    it('loads cards, accounts and fees on the portal page, where there is no recordId (issue #76)', async () => {
        const element = createElement('c-request-catalog', { is: RequestCatalog });
        document.body.appendChild(element);
        await flush();
        expect(getMySummary.getLastConfig()).toEqual({ previewAccountId: null });
        expect(getMyFeeTransactions.getLastConfig()).toEqual({ previewAccountId: null });
    });

    it('lists only active cards in the card list and stores the choice', async () => {
        const element = createElement('c-request-catalog', { is: RequestCatalog });
        document.body.appendChild(element);
        getRequestTypes.emit([{ developerName: 'Card_Block', label: 'Block a card', needsOtp: true }]);
        getMySummary.emit({
            accounts: [{ id: 'fa1', name: 'Savings', accountNumber: 'NXB-1' }],
            cards: [
                { id: 'c1', maskedNumber: 'XXXX XXXX XXXX 9422', status: 'Issued' },
                { id: 'c2', maskedNumber: 'XXXX XXXX XXXX 1111', status: 'Blocked' }
            ]
        });
        await flush();
        const tile = element.shadowRoot.querySelector('button[data-type="Card_Block"]');
        expect(tile.querySelector('strong').className).toContain('tile-title_danger');
        tile.click();
        await flush();

        const select = element.shadowRoot.querySelector('select[data-field="cardId"]');
        const labels = [...select.querySelectorAll('option')].map((o) => o.textContent);
        expect(labels).toEqual(['Choose...', 'XXXX XXXX XXXX 9422']);
        select.value = 'c1';
        select.dispatchEvent(new CustomEvent('change'));
        await flush();
        expect(element.shadowRoot.textContent).not.toContain('You have no active card');
    });

    it('opens the form named in the link and submits through the flow-backed controller', async () => {
        raiseServiceRequestJson.mockResolvedValue('00001500');
        const element = createElement('c-request-catalog', { is: RequestCatalog });
        document.body.appendChild(element);
        CurrentPageReference.emit({ type: 'standard__webPage', attributes: {}, state: { request: 'Debit_Card_Request' } });
        getRequestTypes.emit([
            { developerName: 'Card_Block', label: 'Block a card', needsOtp: true },
            { developerName: 'Debit_Card_Request', label: 'Request a debit card', needsOtp: false }
        ]);
        getMySummary.emit({ accounts: [{ id: 'fa1', name: 'Savings', accountNumber: 'NXB-1' }], cards: [] });
        await flush();
        expect(element.shadowRoot.querySelector('h3').textContent).toBe('Request a debit card');

        const account = element.shadowRoot.querySelector('select[data-field="financialAccountId"]');
        if (account) {
            account.value = 'fa1';
            account.dispatchEvent(new CustomEvent('change'));
            await flush();
        }
        const submit = element.shadowRoot.querySelector('button.submit');
        submit.click();
        await flush();
        expect(raiseServiceRequestJson).toHaveBeenCalled();
        const sent = JSON.parse(raiseServiceRequestJson.mock.calls[0][0].requestJson);
        expect(sent.requestType).toBe('Debit_Card_Request');
        expect(sent).not.toHaveProperty('previewAccountId'); // nulls are not sent
        expect(element.shadowRoot.textContent).toContain('00001500');
    });

    it('statement: downloads a password-protected PDF straight away and opens no case', async () => {
        // jsdom has no blob URLs: fake them
        URL.createObjectURL = jest.fn(() => 'blob:statement-1');
        URL.revokeObjectURL = jest.fn();
        const clicks = jest.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(() => {});
        getStatement.mockResolvedValue({ fileName: 'Nexora-Statement-0012.pdf', password: '19960001', lines: [] });
        loadJsPdf.mockResolvedValue(function FakeJsPdf() {});
        buildStatementPdf.mockReturnValue(new Blob(['%PDF']));

        const element = createElement('c-request-catalog', { is: RequestCatalog });
        document.body.appendChild(element);
        CurrentPageReference.emit({ type: 'standard__webPage', attributes: {}, state: { request: 'Statement_Request' } });
        getRequestTypes.emit([{ developerName: 'Statement_Request', label: 'Download statement', needsOtp: false }]);
        getMySummary.emit({ accounts: [{ id: 'fa1', name: 'Savings', accountNumber: 'NXB-1' }], cards: [] });
        await flush();

        // Without an account the customer is told what is missing
        element.shadowRoot.querySelector('button.download').click();
        await flush();
        expect(element.shadowRoot.querySelector('.msg_error').textContent).toContain('Choose an account');
        expect(getStatement).not.toHaveBeenCalled();

        const account = element.shadowRoot.querySelector('select[data-field="financialAccountId"]');
        account.value = 'fa1';
        account.dispatchEvent(new CustomEvent('change'));
        element.shadowRoot.querySelector('button[data-months="3"]').click();   // "Last 3 months"
        await flush();
        expect(element.shadowRoot.querySelector('button[data-months="3"]').className).toContain('pill_on');
        expect(element.shadowRoot.querySelector('button.submit')).toBeNull(); // no "Submit request" for statements

        element.shadowRoot.querySelector('button.download').click();
        await flush();
        await flush();

        const call = getStatement.mock.calls[0][0];
        expect(call.financialAccountId).toBe('fa1');
        expect(call.fromDate).toMatch(/^\d{4}-\d{2}-\d{2}$/);
        expect(call.toDate).toMatch(/^\d{4}-\d{2}-\d{2}$/);
        expect(call.fromDate < call.toDate).toBe(true);
        expect(buildStatementPdf).toHaveBeenCalled();
        expect(raiseServiceRequestJson).not.toHaveBeenCalled();
        const link = element.shadowRoot.querySelector('a.download-link');
        expect(link.getAttribute('href')).toBe('blob:statement-1');
        expect(link.getAttribute('download')).toBe('Nexora-Statement-0012.pdf');
        expect(clicks).toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('.msg_success').textContent).toContain('birth year');
        clicks.mockRestore();
    });

    it('statement: longer than 12 months shows the message and asks; Yes creates the case and shows its number', async () => {
        raiseServiceRequestJson.mockResolvedValue('00001099');
        const element = createElement('c-request-catalog', { is: RequestCatalog });
        document.body.appendChild(element);
        CurrentPageReference.emit({ type: 'standard__webPage', attributes: {}, state: { request: 'Statement_Request' } });
        getRequestTypes.emit([{ developerName: 'Statement_Request', label: 'Download statement', needsOtp: false }]);
        getMySummary.emit({ accounts: [{ id: 'fa1', name: 'Savings', accountNumber: 'NXB-1' }], cards: [] });
        await flush();
        const account = element.shadowRoot.querySelector('select[data-field="financialAccountId"]');
        account.value = 'fa1';
        account.dispatchEvent(new CustomEvent('change'));
        element.shadowRoot.querySelector('button[data-months="24"]').click();   // "Last 2 years"
        await flush();
        element.shadowRoot.querySelector('button.download').click();
        await flush();

        // The 12-month message and the question are shown; nothing is created yet
        const confirm = element.shadowRoot.querySelector('.confirm-long');
        expect(confirm.textContent).toContain('at most 12 months');
        expect(confirm.textContent).toContain('Shall we create a request');
        expect(element.shadowRoot.querySelector('button.download')).toBeNull();
        expect(raiseServiceRequestJson).not.toHaveBeenCalled();
        expect(getStatement).not.toHaveBeenCalled();

        element.shadowRoot.querySelector('button.confirm-yes').click();
        await flush();
        await flush();

        const sent = JSON.parse(raiseServiceRequestJson.mock.calls[0][0].requestJson);
        expect(sent.requestType).toBe('Statement_Request');
        expect(sent.financialAccountId).toBe('fa1');
        expect(sent.statementFrom < sent.statementTo).toBe(true);
        expect(element.shadowRoot.querySelector('.msg_success').textContent).toContain('case number is 00001099');
    });

    it('statement: longer than 12 months, No creates nothing and keeps the form', async () => {
        const element = createElement('c-request-catalog', { is: RequestCatalog });
        document.body.appendChild(element);
        CurrentPageReference.emit({ type: 'standard__webPage', attributes: {}, state: { request: 'Statement_Request' } });
        getRequestTypes.emit([{ developerName: 'Statement_Request', label: 'Download statement', needsOtp: false }]);
        getMySummary.emit({ accounts: [{ id: 'fa1', name: 'Savings', accountNumber: 'NXB-1' }], cards: [] });
        await flush();
        const account = element.shadowRoot.querySelector('select[data-field="financialAccountId"]');
        account.value = 'fa1';
        account.dispatchEvent(new CustomEvent('change'));
        element.shadowRoot.querySelector('button[data-months="24"]').click();   // "Last 2 years"
        await flush();
        element.shadowRoot.querySelector('button.download').click();
        await flush();

        element.shadowRoot.querySelector('button.confirm-no').click();
        await flush();
        expect(element.shadowRoot.querySelector('.confirm-long')).toBeNull();
        expect(element.shadowRoot.querySelector('button.download')).not.toBeNull();
        expect(raiseServiceRequestJson).not.toHaveBeenCalled();
    });

    it('statement: the Apex 12-month message also asks the question', async () => {
        getStatement.mockRejectedValue({ body: { message: 'A statement can cover at most 12 months. For a longer period (up to 5 years), request it by email: it is sent after our team approves it.' } });
        loadJsPdf.mockResolvedValue(function FakeJsPdf() {});
        const element = createElement('c-request-catalog', { is: RequestCatalog });
        document.body.appendChild(element);
        CurrentPageReference.emit({ type: 'standard__webPage', attributes: {}, state: { request: 'Statement_Request' } });
        getRequestTypes.emit([{ developerName: 'Statement_Request', label: 'Download statement', needsOtp: false }]);
        getMySummary.emit({ accounts: [{ id: 'fa1', name: 'Savings', accountNumber: 'NXB-1' }], cards: [] });
        await flush();
        const account = element.shadowRoot.querySelector('select[data-field="financialAccountId"]');
        account.value = 'fa1';
        account.dispatchEvent(new CustomEvent('change'));
        element.shadowRoot.querySelector('button[data-months="6"]').click();
        await flush();
        element.shadowRoot.querySelector('button.download').click();
        await flush();
        await flush();
        expect(element.shadowRoot.querySelector('.confirm-long')).not.toBeNull();
        expect(raiseServiceRequestJson).not.toHaveBeenCalled();
    });

    it('statement: shows the Apex message when the statement cannot be made', async () => {
        getStatement.mockRejectedValue({ body: { message: 'Choose one of your accounts.' } });
        loadJsPdf.mockResolvedValue(function FakeJsPdf() {});
        const element = createElement('c-request-catalog', { is: RequestCatalog });
        document.body.appendChild(element);
        CurrentPageReference.emit({ type: 'standard__webPage', attributes: {}, state: { request: 'Statement_Request' } });
        getRequestTypes.emit([{ developerName: 'Statement_Request', label: 'Download statement', needsOtp: false }]);
        getMySummary.emit({ accounts: [{ id: 'fa1', name: 'Savings', accountNumber: 'NXB-1' }], cards: [] });
        await flush();
        const account = element.shadowRoot.querySelector('select[data-field="financialAccountId"]');
        account.value = 'fa1';
        account.dispatchEvent(new CustomEvent('change'));
        element.shadowRoot.querySelector('button[data-months="6"]').click();
        await flush();
        element.shadowRoot.querySelector('button.download').click();
        await flush();
        await flush();
        expect(element.shadowRoot.querySelector('.msg_error').textContent).toContain('Choose one of your accounts');
    });

    it('address change: shows line 1, line 2, landmark and PIN boxes', async () => {
        const element = createElement('c-request-catalog', { is: RequestCatalog });
        document.body.appendChild(element);
        CurrentPageReference.emit({ type: 'standard__webPage', attributes: {}, state: { request: 'Address_Change' } });
        getRequestTypes.emit([{ developerName: 'Address_Change', label: 'Change my address', needsOtp: true }]);
        await flush();
        const fields = [...element.shadowRoot.querySelectorAll('lightning-input[data-field]')].map((input) => input.dataset.field);
        expect(fields).toEqual(['addressLine1', 'addressLine2', 'landmark', 'postalCode']);

        // State and City (issue #94): city list waits for the state, then shows that state's cities
        const state = element.shadowRoot.querySelector('lightning-combobox[data-place="state"]');
        const city = element.shadowRoot.querySelector('lightning-combobox[data-place="city"]');
        expect(state.options.length).toBeGreaterThan(30);
        expect(city.disabled).toBe(true);
        state.dispatchEvent(new CustomEvent('change', { detail: { value: 'Karnataka' } }));
        await flush();
        expect(city.disabled).toBe(false);
        expect(city.options.map((option) => option.value)).toContain('Bengaluru');
    });

    it('buildStreet joins the address lines and adds the landmark only when given', () => {
        expect(buildStreet({ addressLine1: ' Flat 4B, Lotus Towers ', addressLine2: 'MG Road, Indiranagar', landmark: 'City Park' }))
            .toBe('Flat 4B, Lotus Towers, MG Road, Indiranagar, Near City Park');
        expect(buildStreet({ addressLine1: '12 Synthetic Lane', addressLine2: 'Sector 5', landmark: '  ' }))
            .toBe('12 Synthetic Lane, Sector 5');
    });
});
