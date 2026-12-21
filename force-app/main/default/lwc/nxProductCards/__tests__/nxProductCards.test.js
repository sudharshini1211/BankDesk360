import { createElement } from 'lwc';
import NxProductCards from 'c/nxProductCards';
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

describe('c-nx-product-cards', () => {
    it('shows 4 cards and the Savings link opens the application page', () => {
        const element = createElement('c-nx-product-cards', { is: NxProductCards });
        document.body.appendChild(element);
        const titles = [...element.shadowRoot.querySelectorAll('h3')].map((h) => h.textContent);
        expect(titles).toEqual(['Savings Account', 'Debit Card', 'Service Requests', 'Nexora Assist']);
        element.shadowRoot.querySelector('button[data-target="apply"]').click();
        expect(NavigationMixin.calls[0].attributes.name).toBe('Open_an_Account__c');
    });
});
