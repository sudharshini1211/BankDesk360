import { createElement } from 'lwc';
import NxSafetyBanner from 'c/nxSafetyBanner';

jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });

describe('c-nx-safety-banner', () => {
    it('shows the safety message, the photo and opens the chat for tips', () => {
        const launchChat = jest.fn();
        window.embeddedservice_bootstrap = { utilAPI: { launchChat } };
        const element = createElement('c-nx-safety-banner', { is: NxSafetyBanner });
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('h2').textContent).toContain('never ask for your OTP');
        expect(element.shadowRoot.querySelector('img').src).toContain('safety.jpg');
        element.shadowRoot.querySelector('button').click();
        expect(launchChat).toHaveBeenCalled();
        delete window.embeddedservice_bootstrap;
    });
});
