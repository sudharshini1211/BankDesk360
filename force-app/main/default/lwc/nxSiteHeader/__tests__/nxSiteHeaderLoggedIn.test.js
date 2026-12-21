// nxSiteHeader for a logged-in customer: initials from the User record + Logout
import { createElement } from 'lwc';
import NxSiteHeader from 'c/nxSiteHeader';
import { getRecord } from 'lightning/uiRecordApi';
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

const flush = () => Promise.resolve();

describe('c-nx-site-header (logged in)', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
    });

    it('shows initials and Logout instead of Login', async () => {
        const element = createElement('c-nx-site-header', { is: NxSiteHeader });
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('.initials').textContent).toBe('NB');
        getRecord.emit({ fields: { FirstName: { value: 'Priya' }, LastName: { value: 'Sharma' } } });
        await flush();
        expect(element.shadowRoot.querySelector('.initials').textContent).toBe('PS');
        const logout = element.shadowRoot.querySelector('.nx-btn_light');
        expect(logout.textContent).toBe('Logout');
        logout.click();
        expect(NavigationMixin.calls.pop()).toEqual({ type: 'comm__loginPage', attributes: { actionName: 'logout' } });
    });
});
