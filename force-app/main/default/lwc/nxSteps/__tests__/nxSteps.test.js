import { createElement } from 'lwc';
import NxSteps from 'c/nxSteps';

jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });

describe('c-nx-steps', () => {
    it('shows the 4 numbered steps and mentions the 18+ rule', () => {
        const element = createElement('c-nx-steps', { is: NxSteps });
        document.body.appendChild(element);
        const numbers = [...element.shadowRoot.querySelectorAll('.number')].map((n) => n.textContent);
        expect(numbers).toEqual(['01', '02', '03', '04']);
        expect(element.shadowRoot.textContent).toContain('18 or older');
    });
});
