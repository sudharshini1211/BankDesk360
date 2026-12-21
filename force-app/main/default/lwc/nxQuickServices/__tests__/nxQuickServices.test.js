// nxQuickServices: 6 services; a guest is sent to Login; Report fraud opens the chat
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
jest.mock('@salesforce/user/isGuest', () => ({ default: true }), { virtual: true });

describe('c-nx-quick-services', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        delete window.embeddedservice_bootstrap;
    });

    it('lists 6 services, sends a guest to Login and opens chat for fraud', () => {
        const launchChat = jest.fn();
        window.embeddedservice_bootstrap = { utilAPI: { launchChat } };
        const element = createElement('c-nx-quick-services', { is: NxQuickServices });
        document.body.appendChild(element);
        const chips = element.shadowRoot.querySelectorAll('.chip');
        expect(chips.length).toBe(6);
        expect(chips[0].className).toContain('chip_navy');
        chips[0].click();
        expect(NavigationMixin.calls[0].attributes.actionName).toBe('login');
        chips[1].click();
        expect(NavigationMixin.calls[1].attributes.name).toBe('Track_Application__c'); // no login needed to track
        chips[5].click();
        expect(launchChat).toHaveBeenCalled();
    });
});
