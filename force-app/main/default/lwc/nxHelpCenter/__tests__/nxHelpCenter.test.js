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

jest.mock('@salesforce/user/isGuest', () => ({ default: true }), { virtual: true });

function make() {
    const element = createElement('c-nx-help-center', { is: NxHelpCenter });
    document.body.appendChild(element);
    return element;
}

describe('c-nx-help-center (guest)', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        NavigationMixin.calls.length = 0;
    });

    it('shows the FAQ and public links', () => {
        const element = make();
        expect(element.shadowRoot.querySelectorAll('details').length).toBe(8);
        expect(element.shadowRoot.querySelector('c-nx-assist-banner')).toBeNull();
        element.shadowRoot.querySelector('[data-target="track"]').click();
        element.shadowRoot.querySelector('[data-target="terms"]').click();
        expect(NavigationMixin.calls.map((call) => call.attributes.name)).toEqual(['Track_Application__c', 'Terms__c']);
    });
});
