import { createElement } from 'lwc';
import NxPortalHeader from 'c/nxPortalHeader';
import { getRecord } from 'lightning/uiRecordApi';
import { NavigationMixin, CurrentPageReference } from 'lightning/navigation';
import { startChatIdentity, clearChatIdentity } from 'c/nexoraChatIdentity';

// The chat identity module calls Apex; here we only check that the header uses it
jest.mock('c/nexoraChatIdentity', () => ({ startChatIdentity: jest.fn(), clearChatIdentity: jest.fn() }));
jest.mock('c/nxIdleTimeout', () => require('../../../../../../jest-stubs/nxIdleTimeout/nxIdleTimeout'));
jest.mock('c/nxPasswordGate', () => require('../../../../../../jest-stubs/nxPasswordGate/nxPasswordGate'));
jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('lightning/navigation', () => {
    const Navigate = Symbol('Navigate');
    const Mixin = (Base) => class extends Base {
        [Navigate](reference) { Mixin.calls.push(reference); }
    };
    Mixin.Navigate = Navigate;
    Mixin.calls = [];
    const { createTestWireAdapter } = require('@salesforce/wire-service-jest-util');
    return { NavigationMixin: Mixin, CurrentPageReference: createTestWireAdapter(jest.fn()) };
}, { virtual: true });

describe('c-nx-portal-header', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        delete window.embeddedservice_bootstrap;
    });

    it('shows the initials, marks the current page and goes to each page', async () => {
        const element = createElement('c-nx-portal-header', { is: NxPortalHeader });
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('.initials').textContent).toBe('•');
        getRecord.emit({ fields: { FirstName: { value: 'Priya' }, LastName: { value: 'Sharma' } } });
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('.initials').textContent).toBe('PS');
        expect(element.shadowRoot.querySelector('.initials').title).toBe('Priya Sharma');
        expect(element.shadowRoot.querySelectorAll('.tab').length).toBe(6);

        CurrentPageReference.emit({ type: 'comm__namedPage', attributes: { name: 'Portal_Cards__c' } });
        await Promise.resolve();
        const active = element.shadowRoot.querySelector('.tab_active');
        expect(active.dataset.key).toBe('portalCards');
        expect(active.getAttribute('aria-current')).toBe('page');

        NavigationMixin.calls.length = 0;
        element.shadowRoot.querySelector('[data-key="portalAccounts"]').click();
        element.shadowRoot.querySelector('.bell').click();
        element.shadowRoot.querySelector('.logo').click();
        expect(NavigationMixin.calls.map((call) => call.attributes.name)).toEqual(['Portal_Accounts__c', 'Portal_Requests__c', 'Portal_Home__c']);

        CurrentPageReference.emit({ type: 'comm__namedPage', attributes: { name: 'Unknown' } });
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('.tab_active').dataset.key).toBe('portal');
    });

    it('has the idle timer and the first-login password screen', () => {
        const element = createElement('c-nx-portal-header', { is: NxPortalHeader });
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('c-nx-idle-timeout')).not.toBeNull();
        expect(element.shadowRoot.querySelector('c-nx-password-gate')).not.toBeNull();
    });

    it('toggles the mobile menu and logs out', async () => {
        const element = createElement('c-nx-portal-header', { is: NxPortalHeader });
        document.body.appendChild(element);
        const menu = element.shadowRoot.querySelector('.menu');
        menu.click();
        await Promise.resolve();
        expect(menu.getAttribute('aria-expanded')).toBe('true');
        expect(element.shadowRoot.querySelector('nav').className).toContain('tabs_open');
        element.shadowRoot.querySelector('[data-key="portalHelp"]').click();
        await Promise.resolve();
        expect(menu.getAttribute('aria-expanded')).toBe('false');
        element.shadowRoot.querySelector('.logout').click();
        expect(NavigationMixin.calls.pop().attributes.actionName).toBe('logout');
    });

    it('sends the chat identity on load and clears it on logout', () => {
        const element = createElement('c-nx-portal-header', { is: NxPortalHeader });
        document.body.appendChild(element);
        expect(startChatIdentity).toHaveBeenCalled();
        element.shadowRoot.querySelector('.logout').click();
        expect(clearChatIdentity).toHaveBeenCalled();
    });
});
