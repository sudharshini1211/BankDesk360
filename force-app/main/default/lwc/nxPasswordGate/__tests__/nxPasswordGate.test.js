import { createElement } from 'lwc';
import NxPasswordGate from 'c/nxPasswordGate';
import mustChangePassword from '@salesforce/apex/PortalPasswordService.mustChangePassword';
import changeMyPassword from '@salesforce/apex/PortalPasswordService.changeMyPassword';
import { NavigationMixin } from 'lightning/navigation';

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
jest.mock('@salesforce/apex/PortalPasswordService.mustChangePassword', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/PortalPasswordService.changeMyPassword', () => ({ default: jest.fn() }), { virtual: true });

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

function make(mustChange = true) {
    mustChangePassword.mockResolvedValue(mustChange);
    const element = createElement('c-nx-password-gate', { is: NxPasswordGate });
    document.body.appendChild(element);
    return element;
}

function type(element, field, value) {
    const input = element.shadowRoot.querySelector('[data-field="' + field + '"]');
    input.value = value;
    input.dispatchEvent(new CustomEvent('change'));
}

describe('c-nx-password-gate', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        jest.clearAllMocks();
        NavigationMixin.calls.length = 0;
    });

    it('stays hidden when the customer already has their own password', async () => {
        const element = make(false);
        await flush();
        expect(element.shadowRoot.querySelector('[role="dialog"]')).toBeNull();
    });

    it('checks the rules in the browser before calling Apex', async () => {
        const element = make();
        await flush();
        type(element, 'newPassword', 'abc');
        type(element, 'confirmPassword', 'xyz');
        element.shadowRoot.querySelector('[data-id="save"]').click();
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="error"]').textContent).toBe('The two passwords do not match.');
        type(element, 'newPassword', 'short1');
        type(element, 'confirmPassword', 'short1');
        element.shadowRoot.querySelector('[data-id="save"]').click();
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="error"]').textContent).toBe('Use at least 8 characters with letters and numbers.');
        expect(changeMyPassword).not.toHaveBeenCalled();
    });

    it('saves the new password and then lets the customer continue', async () => {
        changeMyPassword.mockResolvedValue(undefined);
        const element = make();
        await flush();
        type(element, 'newPassword', 'MyOwnPass99');
        type(element, 'confirmPassword', 'MyOwnPass99');
        element.shadowRoot.querySelector('[data-id="save"]').click();
        await flush();
        expect(changeMyPassword).toHaveBeenCalledWith({ newPassword: 'MyOwnPass99', confirmPassword: 'MyOwnPass99' });
        element.shadowRoot.querySelector('[data-id="continue"]').click();
        await flush();
        expect(element.shadowRoot.querySelector('[role="dialog"]')).toBeNull();
    });

    it('shows the Apex message when Salesforce refuses the password', async () => {
        changeMyPassword.mockRejectedValue({ body: { message: 'Choose a new password that is different from your first password.' } });
        const element = make();
        await flush();
        type(element, 'newPassword', 'priya010119909876');
        type(element, 'confirmPassword', 'priya010119909876');
        element.shadowRoot.querySelector('[data-id="save"]').click();
        await flush();
        expect(element.shadowRoot.querySelector('[data-id="error"]').textContent).toContain('different from your first password');
    });

    it('a load error never locks the customer out', async () => {
        mustChangePassword.mockRejectedValue(new Error('offline'));
        const element = createElement('c-nx-password-gate', { is: NxPasswordGate });
        document.body.appendChild(element);
        await flush();
        expect(element.shadowRoot.querySelector('[role="dialog"]')).toBeNull();
    });

    it('"Not now" logs the customer out', async () => {
        const element = make();
        await flush();
        element.shadowRoot.querySelector('[data-id="logout"]').click();
        expect(NavigationMixin.calls[0]).toEqual({ type: 'comm__loginPage', attributes: { actionName: 'logout' } });
    });
});
