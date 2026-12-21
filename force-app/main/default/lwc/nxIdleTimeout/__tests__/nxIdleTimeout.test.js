import { createElement } from 'lwc';
import NxIdleTimeout from 'c/nxIdleTimeout';
import { NavigationMixin } from 'lightning/navigation';
import { clearChatIdentity } from 'c/nexoraChatIdentity';

jest.mock('c/nexoraChatIdentity', () => ({ startChatIdentity: jest.fn(), clearChatIdentity: jest.fn() }));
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

const LOGOUT = { type: 'comm__loginPage', attributes: { actionName: 'logout' } };

function make() {
    const element = createElement('c-nx-idle-timeout', { is: NxIdleTimeout });
    document.body.appendChild(element);
    return element;
}

/** Move the fake clock on and let the component re-render. */
async function wait(seconds) {
    jest.advanceTimersByTime(seconds * 1000);
    await Promise.resolve();
}

describe('c-nx-idle-timeout', () => {
    beforeEach(() => {
        jest.useFakeTimers();
        window.localStorage.clear();
        window.sessionStorage.clear();
        NavigationMixin.calls.length = 0;
        clearChatIdentity.mockClear();
    });
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        jest.useRealTimers();
    });

    it('stays quiet while the customer is active', async () => {
        const element = make();
        await wait(100);
        window.dispatchEvent(new CustomEvent('click'));
        await wait(100);
        expect(element.shadowRoot.querySelector('[role="alertdialog"]')).toBeNull();
        expect(NavigationMixin.calls.length).toBe(0);
    });

    it('warns at 2 min 30 s and "Stay logged in" keeps the session', async () => {
        const element = make();
        await wait(151);
        const dialog = element.shadowRoot.querySelector('[role="alertdialog"]');
        expect(dialog).not.toBeNull();
        expect(element.shadowRoot.querySelector('[data-id="count"]').textContent).toBe('29 seconds');
        // moving the mouse does not close the warning: a button press is needed
        window.dispatchEvent(new CustomEvent('mousemove'));
        await wait(1);
        expect(element.shadowRoot.querySelector('[role="alertdialog"]')).not.toBeNull();
        element.shadowRoot.querySelector('[data-id="stay"]').click();
        await wait(1);
        expect(element.shadowRoot.querySelector('[role="alertdialog"]')).toBeNull();
        await wait(100);
        expect(NavigationMixin.calls.length).toBe(0);
    });

    it('logs out after 3 minutes idle and tells the login page why', async () => {
        make();
        await wait(181);
        expect(NavigationMixin.calls).toEqual([LOGOUT]);
        expect(window.sessionStorage.getItem('nexoraLogoutReason')).toBe('idle');
        expect(clearChatIdentity).toHaveBeenCalled();
        await wait(10);
        expect(NavigationMixin.calls.length).toBe(1); // only once
    });

    it('"Log out now" logs out without the idle message', async () => {
        const element = make();
        await wait(155);
        element.shadowRoot.querySelector('[data-id="logout"]').click();
        expect(NavigationMixin.calls).toEqual([LOGOUT]);
        expect(window.sessionStorage.getItem('nexoraLogoutReason')).toBeNull();
    });

    it('activity in another tab closes the warning here too', async () => {
        const element = make();
        await wait(152);
        expect(element.shadowRoot.querySelector('[role="alertdialog"]')).not.toBeNull();
        window.localStorage.setItem('nexoraLastActivity', String(Date.now()));
        await wait(1);
        expect(element.shadowRoot.querySelector('[role="alertdialog"]')).toBeNull();
    });
});
