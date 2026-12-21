// nxSlimHeader: login variant (text size + back to home) and apply variant (Already a customer? Login)
import { createElement } from 'lwc';
import NxSlimHeader from 'c/nxSlimHeader';
import { NavigationMixin, CurrentPageReference } from 'lightning/navigation';

jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('lightning/navigation', () => {
    const { createTestWireAdapter } = require('@salesforce/wire-service-jest-util');
    const Navigate = Symbol('Navigate');
    const Mixin = (Base) => class extends Base {
        [Navigate](reference) { Mixin.calls.push(reference); }
    };
    Mixin.Navigate = Navigate;
    Mixin.calls = [];
    return { NavigationMixin: Mixin, CurrentPageReference: createTestWireAdapter(jest.fn()) };
}, { virtual: true });

const flush = () => Promise.resolve();

describe('c-nx-slim-header', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        NavigationMixin.calls.length = 0;
    });

    it('login variant: text size buttons send the nxtextsize event', async () => {
        const listener = jest.fn();
        window.addEventListener('nxtextsize', listener);
        const element = createElement('c-nx-slim-header', { is: NxSlimHeader });
        document.body.appendChild(element);
        const sizes = element.shadowRoot.querySelectorAll('.size');
        expect(sizes.length).toBe(3);
        sizes[1].click();
        await flush();
        expect(listener.mock.calls[0][0].detail.size).toBe('large');
        expect(sizes[1].getAttribute('aria-pressed')).toBe('true');
        element.shadowRoot.querySelector('.tools .nx-link').click();
        expect(NavigationMixin.calls[0].attributes.name).toBe('Home');
        window.removeEventListener('nxtextsize', listener);
    });

    it('apply variant: shows "Already a customer?" with a Login link', () => {
        const element = createElement('c-nx-slim-header', { is: NxSlimHeader });
        element.variant = 'apply';
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('.sizes')).toBeNull();
        expect(element.shadowRoot.querySelector('.already').textContent).toContain('Already a customer?');
        element.shadowRoot.querySelector('.already .nx-link').click();
        expect(NavigationMixin.calls[0].attributes.actionName).toBe('login');
    });

    it('is hidden when the mobile app opened the login page (app mode)', async () => {
        const element = createElement('c-nx-slim-header', { is: NxSlimHeader });
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('header')).not.toBeNull();
        CurrentPageReference.emit({ state: { startURL: '/nexorabankvforcesite/setup/secur/RemoteAccessAuthorizationPage.apexp?source=synthetic' } });
        await flush();
        expect(element.shadowRoot.querySelector('header')).toBeNull();
    });
});
