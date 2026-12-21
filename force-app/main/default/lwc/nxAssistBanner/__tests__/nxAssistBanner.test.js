import { createElement } from 'lwc';
import NxAssistBanner from 'c/nxAssistBanner';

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

describe('c-nx-assist-banner', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        delete window.embeddedservice_bootstrap;
    });

    it('opens the Agentforce chat when it is on the page', async () => {
        const launchChat = jest.fn();
        window.embeddedservice_bootstrap = { utilAPI: { launchChat } };
        const element = createElement('c-nx-assist-banner', { is: NxAssistBanner });
        document.body.appendChild(element);
        element.shadowRoot.querySelector('.start').click();
        await Promise.resolve();
        expect(launchChat).toHaveBeenCalled();
        expect(element.shadowRoot.querySelector('.note')).toBeNull();
    });

    it('explains that chat is being set up when it is not on the page', async () => {
        const element = createElement('c-nx-assist-banner', { is: NxAssistBanner });
        document.body.appendChild(element);
        element.shadowRoot.querySelector('.start').click();
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('.note').textContent).toContain('being set up');
    });
});
