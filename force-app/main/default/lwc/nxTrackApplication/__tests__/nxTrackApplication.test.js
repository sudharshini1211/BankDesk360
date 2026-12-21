// nxTrackApplication: application number + email OR date of birth -> one status sentence. Synthetic data only.
import { createElement } from 'lwc';
import NxTrackApplication from 'c/nxTrackApplication';
import trackApplication from '@salesforce/apex/PortalApplicationService.trackApplication';
import { NavigationMixin, CurrentPageReference } from 'lightning/navigation';

jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('@salesforce/apex/PortalApplicationService.trackApplication', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('lightning/navigation', () => {
    const { createTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    const Navigate = Symbol('Navigate');
    const Mixin = (Base) => class extends Base {
        [Navigate](reference) { Mixin.calls.push(reference); }
    };
    Mixin.Navigate = Navigate;
    Mixin.calls = [];
    return { NavigationMixin: Mixin, CurrentPageReference: createTestWireAdapter(jest.fn()) };
}, { virtual: true });

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

function build() {
    const element = createElement('c-nx-track-application', { is: NxTrackApplication });
    document.body.appendChild(element);
    return element;
}

/** Sets a lightning-input value (the stub has no real input) and fires change. */
function type(element, field, value, valid = true) {
    const input = element.shadowRoot.querySelector(`lightning-input[data-field="${field}"]`);
    input.value = value;
    input.reportValidity = jest.fn(() => valid);
    input.dispatchEvent(new CustomEvent('change', { detail: { value } }));
    return input;
}

function submit(element) {
    element.shadowRoot.querySelector('form').dispatchEvent(new CustomEvent('submit', { cancelable: true }));
    return flush();
}

describe('c-nx-track-application', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        jest.clearAllMocks();
        NavigationMixin.calls.length = 0;
    });

    it('shows the status for the application number + email', async () => {
        trackApplication.mockResolvedValue('Your application is under review. We will email you when there is an update.');
        const element = build();
        type(element, 'reference', ' af-00000070 ');
        type(element, 'email', 'asha.visitor@nexorabank.example');
        await submit(element);
        expect(trackApplication).toHaveBeenCalledWith({ reference: 'AF-00000070', email: 'asha.visitor@nexorabank.example', birthDate: null });
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="status"]').textContent).toContain('under review');
        expect(element.shadowRoot.querySelector('.result-ref').textContent).toBe('Application AF-00000070');
    });

    it('can confirm with the date of birth instead', async () => {
        trackApplication.mockResolvedValue('Your application is approved. Check your email to set up Nexora Net Banking.');
        const element = build();
        const pills = element.shadowRoot.querySelectorAll('.pill');
        expect(pills[0].getAttribute('aria-checked')).toBe('true');
        pills[1].click();
        await flush();
        expect(element.shadowRoot.querySelector('lightning-input[data-field="email"]')).toBeNull();
        type(element, 'reference', 'AF-00000070');
        type(element, 'birthDate', '1995-06-15');
        await submit(element);
        expect(trackApplication).toHaveBeenCalledWith({ reference: 'AF-00000070', email: null, birthDate: '1995-06-15' });
    });

    it('does not call Apex when a field is missing', async () => {
        const element = build();
        type(element, 'reference', '', false);
        await submit(element);
        expect(trackApplication).not.toHaveBeenCalled();
    });

    it('shows the friendly error from Apex, or a general one', async () => {
        trackApplication.mockRejectedValueOnce({ body: { message: 'We could not find an application with these details.' } });
        const element = build();
        type(element, 'reference', 'AF-00000001');
        type(element, 'email', 'nobody@nexorabank.example');
        await submit(element);
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="error"]').textContent).toContain('could not find');
        trackApplication.mockRejectedValueOnce(new Error('network'));
        await submit(element);
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="error"]').textContent).toContain('something went wrong');
    });

    it('fills the application number from ?ref= and links to Open an Account', async () => {
        const element = build();
        CurrentPageReference.emit({ state: { ref: 'AF-00000123' } });
        await flush();
        expect(element.shadowRoot.querySelector('lightning-input[data-field="reference"]').value).toBe('AF-00000123');
        element.shadowRoot.querySelector('[data-target="apply"]').click();
        expect(NavigationMixin.calls[0].attributes.name).toBe('Open_an_Account__c');
    });
});
