import { createElement } from 'lwc';
import NxPortalHome from 'c/nxPortalHome';
import getMyProfile from '@salesforce/apex/PortalDataController.getMyProfile';
import getMySummary from '@salesforce/apex/PortalDataController.getMySummary';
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
jest.mock('@salesforce/apex/PortalDataController.getMyProfile', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });
jest.mock('@salesforce/apex/PortalDataController.getMySummary', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });
// the children are tested on their own; here they are simple stubs
jest.mock('c/requestCatalog', () => require('../../../../../../jest-stubs/requestCatalog/requestCatalog'));
jest.mock('c/nxTransactionList', () => require('../../../../../../jest-stubs/nxTransactionList/nxTransactionList'));
jest.mock('c/requestStatus', () => require('../../../../../../jest-stubs/requestStatus/requestStatus'));

const flush = () => Promise.resolve();
const ACCOUNT = { id: 'fa1', accountType: 'Savings', accountNumber: 'NXB-1', balance: 5000, status: 'Active' };

function make(page) {
    const element = createElement('c-nx-portal-home', { is: NxPortalHome });
    if (page) {
        element.page = page;
    }
    document.body.appendChild(element);
    return element;
}

describe('c-nx-portal-home', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        delete window.embeddedservice_bootstrap;
    });

    it('shows skeletons first, then the greeting, the promo and the account', async () => {
        const element = make();
        expect(element.shadowRoot.querySelectorAll('.skeleton').length).toBe(2);
        getMyProfile.emit({ firstName: 'Priya', gender: 'Female', lastLogin: null });
        getMySummary.emit({ customerName: 'Priya Sharma', accounts: [ACCOUNT], cards: [] });
        await flush();
        expect(element.shadowRoot.querySelector('.skeleton')).toBeNull();
        const greeting = element.shadowRoot.querySelector('c-nx-greeting-avatar');
        expect(greeting.firstName).toBe('Priya');
        expect(greeting.gender).toBe('Female');
        expect(element.shadowRoot.querySelector('c-nx-card-promo')).not.toBeNull();
        expect(element.shadowRoot.querySelector('c-portal-account-summary').summary.accounts.length).toBe(1);
    });

    it('hides the promo when an active card exists or no account is active', async () => {
        const element = make();
        getMySummary.emit({ accounts: [ACCOUNT], cards: [{ id: 'c1', status: 'Issued' }] });
        await flush();
        expect(element.shadowRoot.querySelector('c-nx-card-promo')).toBeNull();
        getMySummary.emit({ accounts: [{ ...ACCOUNT, status: 'Closed' }], cards: [] });
        await flush();
        expect(element.shadowRoot.querySelector('c-nx-card-promo')).toBeNull();
    });

    it('dashboard: quick actions and child buttons go to the Service Requests page', async () => {
        const element = make();
        getMySummary.emit({ accounts: [ACCOUNT], cards: [] });
        await flush();
        expect(element.shadowRoot.querySelectorAll('.quick-btn').length).toBe(5);
        expect(element.shadowRoot.querySelector('c-nx-transaction-list').maxRows).toBe('10');
        expect(element.shadowRoot.querySelector('c-portal-account-summary').show).toBe('all');
        NavigationMixin.calls.length = 0;
        element.shadowRoot.querySelector('[data-request="Card_Block"]').click();
        element.shadowRoot.querySelector('c-nx-card-promo').shadowRoot.querySelector('.request').click();
        expect(NavigationMixin.calls).toEqual([
            { type: 'comm__namedPage', attributes: { name: 'Portal_Requests__c' }, state: { request: 'Card_Block' } },
            { type: 'comm__namedPage', attributes: { name: 'Portal_Requests__c' }, state: { request: 'Debit_Card_Request' } }
        ]);
    });

    it('requests page: opens the asked form in place and scrolls to it', async () => {
        const element = make('requests');
        await flush();
        expect(element.shadowRoot.querySelector('.heading').textContent).toBe('Service Requests');
        const section = element.shadowRoot.querySelector('[data-section="requests"]');
        let scrolled = false;
        section.scrollIntoView = () => { scrolled = true; };
        section.dispatchEvent(new CustomEvent('request', { detail: { requestType: 'Fee_Dispute' }, bubbles: true }));
        expect(element.shadowRoot.querySelector('c-request-catalog').opened).toBe('Fee_Dispute');
        expect(scrolled).toBe(true);
        section.dispatchEvent(new CustomEvent('request', { detail: {}, bubbles: true }));
        expect(element.shadowRoot.querySelector('c-portal-account-summary')).toBeNull();
    });

    it('accounts, cards and profile pages show only their own parts', async () => {
        let element = make('accounts');
        getMySummary.emit({ accounts: [ACCOUNT], cards: [] });
        await flush();
        expect(element.shadowRoot.querySelector('c-portal-account-summary').show).toBe('accounts');
        expect(element.shadowRoot.querySelector('c-nx-transaction-list').showFilters).toBe(true);
        expect(element.shadowRoot.querySelector('c-nx-greeting-avatar')).toBeNull();
        document.body.removeChild(element);

        element = make('cards');
        getMySummary.emit({ accounts: [ACCOUNT], cards: [] });
        await flush();
        expect(element.shadowRoot.querySelector('c-portal-account-summary').show).toBe('cards');
        expect(element.shadowRoot.querySelector('c-nx-transaction-list')).toBeNull();
        document.body.removeChild(element);

        element = make('profile');
        getMyProfile.emit({ fullName: 'Priya Sharma' });
        await flush();
        expect(element.shadowRoot.querySelector('c-nx-portal-profile').profile.fullName).toBe('Priya Sharma');
        expect(element.shadowRoot.querySelector('c-portal-account-summary')).toBeNull();
    });

    it('shows a friendly error when the data cannot load', async () => {
        const element = make();
        getMyProfile.error();
        getMySummary.error();
        await flush();
        expect(element.shadowRoot.querySelector('.error').textContent).toContain('could not load');
        expect(element.shadowRoot.querySelector('.skeleton')).toBeNull();
    });
});
