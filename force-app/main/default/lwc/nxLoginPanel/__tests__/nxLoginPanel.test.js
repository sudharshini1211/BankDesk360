// nxLoginPanel: validation, successful login navigates to the URL from Apex, friendly error, remember me, text size
import { createElement } from 'lwc';
import NxLoginPanel from 'c/nxLoginPanel';
import login from '@salesforce/apex/NexoraLoginController.login';
import { NavigationMixin, CurrentPageReference } from 'lightning/navigation';

jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('@salesforce/apex/NexoraLoginController.login', () => ({ default: jest.fn() }), { virtual: true });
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

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

function create() {
    const element = createElement('c-nx-login-panel', { is: NxLoginPanel });
    document.body.appendChild(element);
    return element;
}
function type(element, name, value) {
    const input = element.shadowRoot.querySelector(`input[name="${name}"]`);
    input.value = value;
    input.dispatchEvent(new CustomEvent('input'));
}
const submit = (element) => element.shadowRoot.querySelector('form').dispatchEvent(new CustomEvent('submit', { cancelable: true }));

describe('c-nx-login-panel', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        NavigationMixin.calls.length = 0;
        window.localStorage.clear();
        jest.clearAllMocks();
    });

    it('asks for both fields before calling Apex', async () => {
        const element = create();
        submit(element);
        await flush();
        expect(element.shadowRoot.querySelector('.error').textContent).toContain('enter your username and password');
        expect(element.shadowRoot.querySelector('form').className).toContain('card_shake');
        expect(login).not.toHaveBeenCalled();
    });

    it('logs in, passes the start URL and opens the URL from Apex; remembers only the username', async () => {
        login.mockResolvedValue('/secur/frontdoor.jsp?sid=x');
        const element = create();
        CurrentPageReference.emit({ state: { startURL: '/nexorabank/portal-home' } });
        type(element, 'username', ' priya.customer@nexorabank.example.bd360 ');
        type(element, 'password', 'Synthetic#1');
        const remember = element.shadowRoot.querySelector('input[type="checkbox"]');
        remember.checked = true;
        remember.dispatchEvent(new CustomEvent('change'));
        submit(element);
        await flush();
        expect(login).toHaveBeenCalledWith({
            username: 'priya.customer@nexorabank.example.bd360', password: 'Synthetic#1', startUrl: '/nexorabank/portal-home'
        });
        expect(NavigationMixin.calls[0]).toEqual({ type: 'standard__webPage', attributes: { url: '/secur/frontdoor.jsp?sid=x' } });
        expect(window.localStorage.getItem('nexoraRememberedUsername')).toBe('priya.customer@nexorabank.example.bd360');
        expect(JSON.stringify(window.localStorage)).not.toContain('Synthetic');
    });

    it('shows the friendly message from Apex and clears the password', async () => {
        login.mockRejectedValue({ body: { message: 'The username or password is not correct.' } });
        const element = create();
        type(element, 'username', 'someone');
        type(element, 'password', 'wrong');
        submit(element);
        await flush();
        expect(element.shadowRoot.querySelector('.error').textContent).toBe('The username or password is not correct.');
        expect(element.shadowRoot.querySelector('input[name="password"]').value).toBe('');
        expect(NavigationMixin.calls.length).toBe(0);
    });

    it('uses a general message when the error has no text, and forgets the username when unticked', async () => {
        window.localStorage.setItem('nexoraRememberedUsername', 'old.user');
        login.mockRejectedValueOnce(new Error('network'));
        const element = create();
        expect(element.shadowRoot.querySelector('input[name="username"]').value).toBe('old.user');
        type(element, 'password', 'x');
        submit(element);
        await flush();
        expect(element.shadowRoot.querySelector('.error').textContent).toContain('could not log you in');

        login.mockResolvedValueOnce('/done');
        const remember = element.shadowRoot.querySelector('input[type="checkbox"]');
        remember.checked = false;
        remember.dispatchEvent(new CustomEvent('change'));
        type(element, 'password', 'x');
        submit(element);
        await flush();
        expect(window.localStorage.getItem('nexoraRememberedUsername')).toBeNull();
    });

    it('scales the card when the slim header changes the text size, and links navigate', async () => {
        const element = create();
        window.dispatchEvent(new CustomEvent('nxtextsize', { detail: { size: 'larger' } }));
        await flush();
        expect(element.shadowRoot.querySelector('form').className).toContain('card_larger');
        element.shadowRoot.querySelector('.toggle__item[data-target="apply"]').click();
        element.shadowRoot.querySelector('button[data-target="forgotPassword"]').click();
        expect(NavigationMixin.calls[0].attributes.name).toBe('Open_an_Account__c');
        expect(NavigationMixin.calls[1].attributes.name).toBe('Forgot_Password');
        expect(element.shadowRoot.querySelector('.visual__photo').src).toContain('login.jpg');
    });

    it('explains an automatic logout after 3 idle minutes, only once', async () => {
        window.sessionStorage.setItem('nexoraLogoutReason', 'idle');
        let element = create();
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="idle"]').textContent).toContain('3 minutes');
        expect(window.sessionStorage.getItem('nexoraLogoutReason')).toBeNull();
        document.body.removeChild(element);
        element = create();
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="idle"]')).toBeNull();
    });

    it('app mode: the mobile app login shows the compact layout, password toggle, and still logs in', async () => {
        login.mockResolvedValue('/secur/frontdoor.jsp?sid=x');
        const element = create();
        expect(element.shadowRoot.querySelector('.appview')).toBeNull();
        CurrentPageReference.emit({ state: { startURL: '/nexorabankvforcesite/setup/secur/RemoteAccessAuthorizationPage.apexp?source=synthetic' } });
        await flush();
        expect(element.shadowRoot.querySelector('.appview')).not.toBeNull();
        expect(element.shadowRoot.querySelector('.visual')).toBeNull();
        expect(element.shadowRoot.querySelector('.footer')).toBeNull();

        const pw = () => element.shadowRoot.querySelector('input[name="password"]');
        expect(pw().type).toBe('password');
        element.shadowRoot.querySelector('.pw__toggle').click();
        await flush();
        expect(pw().type).toBe('text');
        expect(element.shadowRoot.querySelector('.pw__toggle').getAttribute('aria-label')).toBe('Hide password');
        element.shadowRoot.querySelector('.pw__toggle').click();
        await flush();
        expect(pw().type).toBe('password');

        submit(element);
        await flush();
        expect(element.shadowRoot.querySelector('form').className).toContain('card_shake');

        type(element, 'username', 'priya.customer@nexorabank.example.bd360');
        type(element, 'password', 'Synthetic#1');
        submit(element);
        await flush();
        expect(login.mock.calls[0][0].startUrl).toBe('/nexorabankvforcesite/setup/secur/RemoteAccessAuthorizationPage.apexp?source=synthetic');
        expect(NavigationMixin.calls[0].attributes.url).toBe('/secur/frontdoor.jsp?sid=x');
    });
});
