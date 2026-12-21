// nxQuickServices for a logged-in customer: straight to the portal form for that request type
import { createElement } from 'lwc';
import NxQuickServices from 'c/nxQuickServices';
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

describe('c-nx-quick-services (logged in)', () => {
    it('opens the portal with the request type, and the tracking page for Track my application', () => {
        const element = createElement('c-nx-quick-services', { is: NxQuickServices });
        document.body.appendChild(element);
        const chips = element.shadowRoot.querySelectorAll('.chip');
        chips[0].click();
        expect(NavigationMixin.calls[0].state).toEqual({ request: 'Card_Block' });
        chips[1].click();
        expect(chips[1].textContent).toBe('Track my application');
        expect(NavigationMixin.calls[1].attributes.name).toBe('Track_Application__c');
        chips[2].click();
        expect(NavigationMixin.calls[2].state).toEqual({ request: 'Fee_Dispute' });
    });
});
