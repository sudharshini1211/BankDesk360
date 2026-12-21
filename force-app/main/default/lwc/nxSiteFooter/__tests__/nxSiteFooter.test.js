import { createElement } from 'lwc';
import NxSiteFooter from 'c/nxSiteFooter';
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

describe('c-nx-site-footer', () => {
    it('shows the fictional-bank disclaimer and the helpline, and links navigate', () => {
        const element = createElement('c-nx-site-footer', { is: NxSiteFooter });
        element.helpline = '1800-111-2222';
        document.body.appendChild(element);
        const text = element.shadowRoot.textContent;
        expect(text).toContain('Nexora Bank is a fictional bank');
        expect(text).toContain('1800-111-2222');
        element.shadowRoot.querySelector('.link[data-target="apply"]').click();
        expect(NavigationMixin.calls[0].attributes.name).toBe('Open_an_Account__c');
    });
});
