import { createElement } from 'lwc';
import NxApplyPage from 'c/nxApplyPage';
import { NavigationMixin } from 'lightning/navigation';

jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('lightning/navigation', () => {
    const Navigate = Symbol('Navigate');
    const Mixin = (Base) => class extends Base {
        [Navigate](reference) { Mixin.calls.push(reference); }
    };
    Mixin.Navigate = Navigate;
    Mixin.calls = [];
    return { NavigationMixin: Mixin };
}, { virtual: true });

function flush() {
    return Promise.resolve();
}

function sendStatus(element, detail) {
    const flow = element.shadowRoot.querySelector('lightning-flow');
    flow.dispatchEvent(new CustomEvent('statuschange', { detail }));
    return flush();
}

describe('c-nx-apply-page', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        NavigationMixin.calls.length = 0;
    });

    it('embeds the guest flow and starts on step 1', () => {
        const element = createElement('c-nx-apply-page', { is: NxApplyPage });
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('lightning-flow').flowApiName).toBe('BD360_Open_Account_Guest');
        const pills = element.shadowRoot.querySelectorAll('.step');
        expect(pills.length).toBe(4);
        expect(pills[0].className).toContain('step_current');
        expect(pills[0].getAttribute('aria-current')).toBe('step');
        expect(pills[1].className).toContain('step_upcoming');
        expect(element.shadowRoot.querySelector('.banner-photo').src).toContain('apply-banner.jpg');
    });

    it('moves the pills with the flow output currentStep', async () => {
        const element = createElement('c-nx-apply-page', { is: NxApplyPage });
        document.body.appendChild(element);
        await sendStatus(element, { status: 'STARTED', outputVariables: [{ name: 'currentStep', value: 3 }] });
        const pills = element.shadowRoot.querySelectorAll('.step');
        expect(pills[0].className).toContain('step_done');
        expect(pills[1].className).toContain('step_done');
        expect(pills[2].className).toContain('step_current');
        expect(element.shadowRoot.querySelector('.nx-sr-only').textContent).toBe('Step 3 of 4: KYC documents');

        // after submit the flow reports 5: every pill is done
        await sendStatus(element, { status: 'STARTED', outputVariables: [{ name: 'currentStep', value: 5 }] });
        const done = element.shadowRoot.querySelectorAll('.step_done');
        expect(done.length).toBe(4);
        expect(element.shadowRoot.querySelector('.nx-sr-only').textContent).toBe('Application submitted');
    });

    it('ignores unknown step values and goes home when the flow finishes', async () => {
        const element = createElement('c-nx-apply-page', { is: NxApplyPage });
        document.body.appendChild(element);
        await sendStatus(element, { status: 'STARTED', outputVariables: [{ name: 'currentStep', value: 9 }] });
        expect(element.shadowRoot.querySelectorAll('.step')[0].className).toContain('step_current');
        await sendStatus(element, {});
        expect(NavigationMixin.calls.length).toBe(0);
        await sendStatus(element, { status: 'FINISHED', outputVariables: [] });
        expect(NavigationMixin.calls[0].attributes.name).toBe('Home');
    });

    it('opens the Track my application page from the side note', () => {
        const element = createElement('c-nx-apply-page', { is: NxApplyPage });
        document.body.appendChild(element);
        const link = element.shadowRoot.querySelector('.note-link');
        expect(link.textContent).toBe('Track my application');
        link.click();
        expect(NavigationMixin.calls[NavigationMixin.calls.length - 1].attributes.name).toBe('Track_Application__c');
    });
});
