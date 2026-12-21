// nxSiteHeader: guest sees Open an Account + Login; menu toggles on mobile; links navigate
import { createElement } from 'lwc';
import NxSiteHeader from 'c/nxSiteHeader';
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

const flush = () => Promise.resolve();

describe('c-nx-site-header (guest)', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        NavigationMixin.calls.length = 0;
        delete window.embeddedservice_bootstrap;
    });

    it('shows the utility bar, Open an Account and Login for a guest', () => {
        const element = createElement('c-nx-site-header', { is: NxSiteHeader });
        element.showUtilityBar = true;
        document.body.appendChild(element);
        const root = element.shadowRoot;
        expect(root.querySelector('.utility').textContent).toContain('never asks for your OTP or PIN');
        const labels = [...root.querySelectorAll('.actions .nx-btn')].map((b) => b.textContent);
        expect(labels).toEqual(['Open an Account', 'Login']);
        expect(root.querySelector('.initials')).toBeNull();
    });

    it('toggles the mobile menu and navigates from menu items', async () => {
        const element = createElement('c-nx-site-header', { is: NxSiteHeader });
        document.body.appendChild(element);
        const root = element.shadowRoot;
        const menuButton = root.querySelector('.menu-button');
        expect(menuButton.getAttribute('aria-expanded')).toBe('false');
        menuButton.click();
        await flush();
        expect(menuButton.getAttribute('aria-expanded')).toBe('true');
        expect(root.querySelector('nav').className).toContain('nav_open');

        root.querySelector('.nav__link[data-target="apply"]').click();
        await flush();
        expect(NavigationMixin.calls[0].attributes.name).toBe('Open_an_Account__c');
        expect(root.querySelector('nav').className).not.toContain('nav_open');

        root.querySelector('.nx-btn_primary').click();
        expect(NavigationMixin.calls[1]).toEqual({ type: 'comm__loginPage', attributes: { actionName: 'login' } });
    });

    it('goes to the Help page from Help & Support and opens the chat from the search box', () => {
        const launchChat = jest.fn();
        window.embeddedservice_bootstrap = { utilAPI: { launchChat } };
        const element = createElement('c-nx-site-header', { is: NxSiteHeader });
        document.body.appendChild(element);
        element.shadowRoot.querySelector('.nav__link[data-target="help"]').click();
        expect(NavigationMixin.calls[0].attributes.name).toBe('Help__c');
        const input = element.shadowRoot.querySelector('input');
        input.dispatchEvent(new KeyboardEvent('keydown', { key: 'a' }));
        input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter' }));
        expect(launchChat).toHaveBeenCalledTimes(1);
    });
});
