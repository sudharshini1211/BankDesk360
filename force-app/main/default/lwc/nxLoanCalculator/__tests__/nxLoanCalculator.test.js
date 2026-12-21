// nxLoanCalculator: EMI maths, loan-type pills, typed amount accepted loosely, chat button. Front end only.
import { createElement } from 'lwc';
import NxLoanCalculator, { calculateEmi } from 'c/nxLoanCalculator';

jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('lightning/navigation', () => {
    const Navigate = Symbol('Navigate');
    const Mixin = (Base) => class extends Base { [Navigate]() {} };
    Mixin.Navigate = Navigate;
    return { NavigationMixin: Mixin };
}, { virtual: true });

const flush = () => Promise.resolve();
const text = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`).textContent;

function build() {
    const element = createElement('c-nx-loan-calculator', { is: NxLoanCalculator });
    document.body.appendChild(element);
    return element;
}

describe('c-nx-loan-calculator', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        delete window.embeddedservice_bootstrap;
    });

    it('calculates the EMI with the standard formula', () => {
        expect(Math.round(calculateEmi(500000, 11.5, 60))).toBe(10996);
        expect(calculateEmi(120000, 0, 12)).toBe(10000);
        expect(calculateEmi(0, 10, 12)).toBe(0);
    });

    it('starts with a personal loan and shows Indian-format amounts', () => {
        const element = build();
        expect(element.shadowRoot.querySelector('.title').textContent).toBe('Plan your loan');
        expect(text(element, 'emi').replace(/\s/g, '')).toBe('₹10,996');
        expect(element.shadowRoot.querySelector('[data-id="amount-text"]').value.replace(/\s/g, '')).toBe('5,00,000');
    });

    it('switches loan type and updates the result when sliders move', async () => {
        const element = build();
        const pills = element.shadowRoot.querySelectorAll('.pill');
        pills[1].click(); // Home loan: 40 lakh, 20 years, 8.6%
        await flush();
        expect(pills[1].getAttribute('aria-checked')).toBe('true');
        expect(text(element, 'emi').replace(/\s/g, '')).toBe('₹34,967');
        const years = element.shadowRoot.querySelector('[data-id="years"]');
        years.value = '10';
        years.dispatchEvent(new CustomEvent('input'));
        const rate = element.shadowRoot.querySelector('[data-id="rate"]');
        rate.value = '9';
        rate.dispatchEvent(new CustomEvent('input'));
        await flush();
        expect(text(element, 'emi').replace(/\s/g, '')).toBe('₹50,670');
        const slider = element.shadowRoot.querySelector('[data-id="amount-slider"]');
        slider.value = '1000000';
        slider.dispatchEvent(new CustomEvent('input'));
        await flush();
        expect(text(element, 'emi').replace(/\s/g, '')).toBe('₹12,668');
    });

    it('accepts a typed amount loosely, keeps it within the limits and explains a bad value', async () => {
        const element = build();
        const field = element.shadowRoot.querySelector('[data-id="amount-text"]');
        field.value = '₹ 1,00,00,000'; // above the personal-loan limit of 25 lakh
        field.dispatchEvent(new CustomEvent('change'));
        await flush();
        expect(field.value.replace(/\s/g, '')).toBe('25,00,000');
        field.value = 'five lakh';
        field.dispatchEvent(new CustomEvent('change'));
        await flush();
        expect(element.shadowRoot.querySelector('.error').textContent).toContain('for example 5,00,000');
    });

    it('opens the chat from "Talk to us about a loan"', () => {
        const launchChat = jest.fn();
        window.embeddedservice_bootstrap = { utilAPI: { launchChat } };
        const element = build();
        element.shadowRoot.querySelector('.talk').click();
        expect(launchChat).toHaveBeenCalled();
    });
});
