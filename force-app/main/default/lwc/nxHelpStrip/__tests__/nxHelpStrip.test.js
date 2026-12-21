import { createElement } from 'lwc';
import NxHelpStrip from 'c/nxHelpStrip';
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
jest.mock('@salesforce/user/isGuest', () => ({ default: true }), { virtual: true });

describe('c-nx-help-strip', () => {
    afterEach(() => { delete window.embeddedservice_bootstrap; });

    it('shows 5 tiles; fraud sends a guest to Login, chat tiles open the chat', () => {
        const launchChat = jest.fn();
        window.embeddedservice_bootstrap = { utilAPI: { launchChat } };
        const element = createElement('c-nx-help-strip', { is: NxHelpStrip });
        document.body.appendChild(element);
        const tiles = element.shadowRoot.querySelectorAll('.tile');
        expect(tiles.length).toBe(5);
        expect(tiles[3].className).toContain('tile_danger');
        tiles[3].click();
        expect(NavigationMixin.calls[0].attributes.actionName).toBe('login');
        tiles[1].click();
        expect(launchChat).toHaveBeenCalled();
    });
});
