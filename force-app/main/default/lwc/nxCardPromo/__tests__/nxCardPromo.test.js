import { createElement } from 'lwc';
import NxCardPromo from 'c/nxCardPromo';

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

describe('c-nx-card-promo', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        delete window.embeddedservice_bootstrap;
    });

    it('asks the parent to open the debit card request', () => {
        const element = createElement('c-nx-card-promo', { is: NxCardPromo });
        const handler = jest.fn();
        element.addEventListener('request', handler);
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('img').src).toContain('portal-card.jpg');
        element.shadowRoot.querySelector('.request').click();
        expect(handler.mock.calls[0][0].detail.requestType).toBe('Debit_Card_Request');
    });
});
