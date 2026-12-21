import getChatIdentityToken from '@salesforce/apex/ChatTokenService.getChatIdentityToken';
import { sendIdentityToken, startChatIdentity, clearChatIdentity } from 'c/nexoraChatIdentity';

jest.mock('@salesforce/apex/ChatTokenService.getChatIdentityToken', () => ({ default: jest.fn() }), { virtual: true });

function fakeChat() {
    const api = { setIdentityToken: jest.fn(), clearSession: jest.fn() };
    window.embeddedservice_bootstrap = { userVerificationAPI: api };
    return api;
}

describe('c-nexora-chat-identity', () => {
    afterEach(() => {
        clearChatIdentity();
        delete window.embeddedservice_bootstrap;
        jest.clearAllMocks();
    });

    it('sends the signed token of the logged-in customer to the chat', async () => {
        const api = fakeChat();
        getChatIdentityToken.mockResolvedValue('aaa.bbb.ccc');
        expect(await sendIdentityToken()).toBe(true);
        expect(api.setIdentityToken).toHaveBeenCalledWith({ identityTokenType: 'JWT', identityToken: 'aaa.bbb.ccc' });
    });

    it('sends nothing for a visitor (no token) or when the chat is not loaded', async () => {
        const api = fakeChat();
        getChatIdentityToken.mockResolvedValue(null);
        expect(await sendIdentityToken()).toBe(false);
        expect(api.setIdentityToken).not.toHaveBeenCalled();
        delete window.embeddedservice_bootstrap;
        expect(await sendIdentityToken()).toBe(false);
    });

    it('never throws when the server call fails', async () => {
        fakeChat();
        getChatIdentityToken.mockRejectedValue(new Error('offline'));
        expect(await sendIdentityToken()).toBe(false);
    });

    it('sends a fresh token when the chat becomes ready or the token expires, and clears on logout', async () => {
        const api = fakeChat();
        getChatIdentityToken.mockResolvedValue('t1.t1.t1');
        startChatIdentity();
        startChatIdentity(); // second call is ignored
        window.dispatchEvent(new CustomEvent('onEmbeddedMessagingIdentityTokenExpired'));
        await Promise.resolve();
        await Promise.resolve();
        expect(getChatIdentityToken).toHaveBeenCalledTimes(2); // start + expired
        clearChatIdentity();
        expect(api.clearSession).toHaveBeenCalledWith(true);
        window.dispatchEvent(new CustomEvent('onEmbeddedMessagingReady'));
        expect(getChatIdentityToken).toHaveBeenCalledTimes(2); // no longer listening
    });
});
