import { createElement } from 'lwc';
import NxStoryCards from 'c/nxStoryCards';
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

describe('c-nx-story-cards', () => {
    it('shows 3 stories with photos from the static resource and alt text', () => {
        const element = createElement('c-nx-story-cards', { is: NxStoryCards });
        document.body.appendChild(element);
        const images = element.shadowRoot.querySelectorAll('img');
        expect(images.length).toBe(3);
        expect(images[1].src).toContain('story-2.jpg');
        expect(images[1].alt).toContain('debit card');
        element.shadowRoot.querySelectorAll('.story .nx-link')[1].click();
        expect(NavigationMixin.calls[0].attributes.actionName).toBe('login');
    });
});
