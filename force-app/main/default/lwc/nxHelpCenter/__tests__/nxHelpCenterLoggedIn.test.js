import { createElement } from 'lwc';
import NxHelpCenter from 'c/nxHelpCenter';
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

jest.mock('@salesforce/user/isGuest', () => ({ default: false }), { virtual: true });

function make() {
    const element = createElement('c-nx-help-center', { is: NxHelpCenter });
    document.body.appendChild(element);
    return element;
}

describe('c-nx-help-center (logged in)', () => {
    it('shows the chat banner and the Service Requests link', () => {
        const element = make();
        expect(element.shadowRoot.querySelector('c-nx-assist-banner')).not.toBeNull();
        expect(element.shadowRoot.querySelector('[data-target="track"]')).toBeNull();
        element.shadowRoot.querySelector('[data-target="portalRequests"]').click();
        expect(NavigationMixin.calls[0].attributes.name).toBe('Portal_Requests__c');
    });
});
