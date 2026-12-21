// nxBrand: photo URLs, page references, chat slot and navigation helper
import { imageUrl, pageRef, openChat, goTo, loadBrand, prefersReducedMotion, isAppLogin } from 'c/nxBrand';
import { NavigationMixin } from 'lightning/navigation';
import { loadStyle } from 'lightning/platformResourceLoader';

jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });

describe('c-nx-brand', () => {
    afterEach(() => {
        delete window.embeddedservice_bootstrap;
        jest.clearAllMocks();
    });

    it('builds photo URLs inside the static resource', () => {
        expect(imageUrl('hero-1.jpg')).toMatch(/NexoraSiteAssets\/images\/hero-1\.jpg$/);
    });

    it('returns page references and falls back to Home', () => {
        expect(pageRef('apply').attributes.name).toBe('Open_an_Account__c');
        expect(pageRef('login')).toEqual({ type: 'comm__loginPage', attributes: { actionName: 'login' } });
        expect(pageRef('nope').attributes.name).toBe('Home');
    });

    it('opens the chat only when Embedded Messaging is on the page', () => {
        expect(openChat()).toBe(false);
        const launchChat = jest.fn();
        window.embeddedservice_bootstrap = { utilAPI: { launchChat } };
        expect(openChat()).toBe(true);
        expect(launchChat).toHaveBeenCalled();
    });

    it('goTo navigates with optional URL state, or opens the chat', () => {
        const navigate = jest.fn();
        const component = { [NavigationMixin.Navigate]: navigate };
        goTo(component, 'portal', { request: 'Card_Block' });
        expect(navigate).toHaveBeenCalledWith({ type: 'comm__namedPage', attributes: { name: 'Portal_Home__c' }, state: { request: 'Card_Block' } });
        goTo(component, 'home');
        expect(navigate).toHaveBeenLastCalledWith(pageRef('home'));
        expect(goTo(component, 'chat')).toBe(false);
        expect(navigate).toHaveBeenCalledTimes(2);
    });

    it('loads the tokens CSS and ignores load errors', async () => {
        loadStyle.mockReturnValueOnce(Promise.reject(new Error('offline')));
        await expect(loadBrand({})).resolves.toBeUndefined();
        expect(loadStyle.mock.calls[0][1]).toMatch(/nexora-tokens\.css$/);
    });

    it('reads the reduced-motion preference', () => {
        window.matchMedia = jest.fn(() => ({ matches: true }));
        expect(prefersReducedMotion()).toBe(true);
        delete window.matchMedia;
        expect(prefersReducedMotion()).toBe(false);
    });

    it('recognises a login opened by the mobile app (OAuth)', () => {
        expect(isAppLogin('/nexorabankvforcesite/setup/secur/RemoteAccessAuthorizationPage.apexp?source=synthetic')).toBe(true);
        expect(isAppLogin('/nexorabank/services/oauth2/authorize?client_id=x')).toBe(true);
        expect(isAppLogin('/nexorabank/portal-home')).toBe(false);
        expect(isAppLogin(undefined)).toBe(false);
    });
});
