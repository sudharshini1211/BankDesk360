import { createElement } from 'lwc';
import NxChatButton from 'c/nxChatButton';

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

describe('c-nx-chat-button', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        delete window.embeddedservice_bootstrap;
    });

    it('opens the chat when available', async () => {
        const launchChat = jest.fn();
        window.embeddedservice_bootstrap = { utilAPI: { launchChat } };
        const element = createElement('c-nx-chat-button', { is: NxChatButton });
        document.body.appendChild(element);
        element.shadowRoot.querySelector('.chat').click();
        await Promise.resolve();
        expect(launchChat).toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('.note')).toBeNull();
    });

    it('shows a short note that closes itself when chat is not set up', async () => {
        jest.useFakeTimers();
        const element = createElement('c-nx-chat-button', { is: NxChatButton });
        document.body.appendChild(element);
        element.shadowRoot.querySelector('.chat').click();
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('.note').textContent).toContain('coming soon');
        jest.advanceTimersByTime(4000);
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('.note')).toBeNull();
        jest.useRealTimers();
    });
});
