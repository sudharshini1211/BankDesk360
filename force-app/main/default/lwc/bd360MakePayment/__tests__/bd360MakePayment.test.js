/**
 * Jest tests for bd360MakePayment (plan story PAY-1012).
 * Steps: enter details -> review -> pay -> done. Apex is mocked; synthetic data only.
 */
import { createElement } from 'lwc';
import Bd360MakePayment from 'c/bd360MakePayment';
import getMyAccounts from '@salesforce/apex/PaymentController.getMyAccounts';
import makePayment from '@salesforce/apex/PaymentController.makePayment';
import { refreshApex } from '@salesforce/apex';

jest.mock('@salesforce/apex/PaymentController.getMyAccounts', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });
jest.mock('@salesforce/apex/PaymentController.makePayment', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex', () => ({ refreshApex: jest.fn(() => Promise.resolve()) }), { virtual: true });

const ONE_ACCOUNT = [{ financialAccountId: 'a0F000000000001', name: 'Nexora Savings Account - Sharma', balance: 10000 }];
const TWO_ACCOUNTS = [
    ...ONE_ACCOUNT,
    { financialAccountId: 'a0F000000000002', name: 'Nexora Current Account - Sharma', balance: 2500 }
];

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

function build() {
    const element = createElement('c-bd360-make-payment', { is: Bd360MakePayment });
    document.body.appendChild(element);
    return element;
}

// ---------- small helpers to find things in the template ----------
const one = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);
const tiles = (element) => [...element.shadowRoot.querySelectorAll('[data-id="account"]')];
const input = (element, label) =>
    [...element.shadowRoot.querySelectorAll('lightning-input')].find((el) => el.label.startsWith(label));

/** The base-component stubs return undefined from reportValidity, so each test says if the form is valid. */
function setValidity(element, valid) {
    element.shadowRoot.querySelectorAll('lightning-input').forEach((el) => {
        el.reportValidity = jest.fn(() => valid);
    });
}

function type(element, label, value) {
    const field = input(element, label);
    field.value = value;
    field.dispatchEvent(new CustomEvent('change'));
}

/** Loads one account, fills the form and clicks Review. */
async function fillAndReview(element, amount = '500') {
    getMyAccounts.emit(ONE_ACCOUNT);
    await flush();
    type(element, 'Pay to', 'BESCOM');
    type(element, 'Amount', amount);
    type(element, 'Note', 'Dec bill');
    await flush();
    setValidity(element, true);
    one(element, 'review').click();
    await flush();
}

describe('c-bd360-make-payment', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('shows a loading skeleton until the accounts arrive', async () => {
        const element = build();
        await flush();
        expect(element.shadowRoot.querySelector('.skeleton')).toBeTruthy();
        getMyAccounts.emit(ONE_ACCOUNT);
        await flush();
        expect(element.shadowRoot.querySelector('.skeleton')).toBeNull();
    });

    it('selects the only account and shows its balance', async () => {
        const element = build();
        getMyAccounts.emit(ONE_ACCOUNT);
        await flush();
        expect(tiles(element).length).toBe(1);
        expect(tiles(element)[0].getAttribute('aria-checked')).toBe('true');
        expect(tiles(element)[0].className).toContain('tile_on');
        expect(tiles(element)[0].textContent).toContain('Nexora Savings Account - Sharma');
        expect(tiles(element)[0].textContent).toContain('10,000.00');
        // step pill 1 is the current one
        expect(element.shadowRoot.querySelector('.step_current').textContent).toContain('Details');
    });

    it('lets the customer choose when there are two accounts', async () => {
        const element = build();
        getMyAccounts.emit(TWO_ACCOUNTS);
        await flush();
        expect(tiles(element).map((t) => t.getAttribute('aria-checked'))).toEqual(['false', 'false']);

        tiles(element)[1].click();
        await flush();
        expect(tiles(element).map((t) => t.getAttribute('aria-checked'))).toEqual(['false', 'true']);
        expect(tiles(element)[1].textContent).toContain('2,500.00');
    });

    it('asks for an account when none is chosen and shakes the card', async () => {
        const element = build();
        getMyAccounts.emit(TWO_ACCOUNTS);
        await flush();
        setValidity(element, true);
        one(element, 'review').click();
        await flush();
        expect(one(element, 'form-error').textContent).toBe('Please choose an account to pay from.');
        expect(one(element, 'card').className).toContain('card_shake');
        one(element, 'card').dispatchEvent(new CustomEvent('animationend'));
        await flush();
        expect(one(element, 'card').className).not.toContain('card_shake');
    });

    it('shows the server message when accounts cannot be loaded', async () => {
        const element = build();
        getMyAccounts.error({ message: 'Only Nexora Bank customers can make payments.' });
        await flush();
        expect(one(element, 'load-error').textContent).toBe('Only Nexora Bank customers can make payments.');
    });

    it('stays on the form when a field is invalid', async () => {
        const element = build();
        getMyAccounts.emit(ONE_ACCOUNT);
        await flush();
        setValidity(element, false);
        one(element, 'review').click();
        await flush();
        expect(one(element, 'review')).toBeTruthy();
        expect(one(element, 'summary')).toBeNull();
        expect(one(element, 'card').className).toContain('card_shake');
    });

    it('blocks an amount above the available balance', async () => {
        const element = build();
        await fillAndReview(element, '20000');
        expect(one(element, 'form-error').textContent).toBe('Amount is more than your available balance.');
        expect(one(element, 'summary')).toBeNull();
        expect(makePayment).not.toHaveBeenCalled();
    });

    it('shows the review step and can go back', async () => {
        const element = build();
        await fillAndReview(element);
        const summary = one(element, 'summary').textContent;
        expect(summary).toContain('Nexora Savings Account - Sharma');
        expect(summary).toContain('BESCOM');
        expect(summary).toContain('500.00');
        expect(summary).toContain('Dec bill');
        expect(summary).toContain('9,500.00'); // balance after
        expect(one(element, 'pay').textContent).toContain('Pay ₹500.00');
        expect(element.shadowRoot.querySelector('.step_current').textContent).toContain('Review');
        expect(element.shadowRoot.querySelector('.step_done').textContent).toContain('Details');

        one(element, 'back').click();
        await flush();
        expect(one(element, 'review')).toBeTruthy();
    });

    it('pays, shows success, tells other components and reloads the balances', async () => {
        makePayment.mockResolvedValue({
            transactionId: 'a0T000000000001',
            amount: 500,
            newBalance: 9500,
            message: 'Payment of INR 500.00 to BESCOM was successful.'
        });
        const element = build();
        const toast = jest.fn();
        const completed = jest.fn();
        element.addEventListener('lightning__showtoast', toast);
        element.addEventListener('paymentcomplete', completed);

        await fillAndReview(element);
        one(element, 'pay').click();
        await flush();

        expect(makePayment).toHaveBeenCalledWith({
            financialAccountId: 'a0F000000000001',
            amount: 500,
            payee: 'BESCOM',
            note: 'Dec bill'
        });
        const done = one(element, 'done').textContent;
        expect(done).toContain('Payment successful');
        expect(done).toContain('Payment of INR 500.00 to BESCOM was successful.');
        expect(done).toContain('9,500.00');
        expect(done).toContain('a0T000000000001');
        expect(element.shadowRoot.querySelector('.tick')).toBeTruthy();
        expect(toast).toHaveBeenCalled();
        expect(completed.mock.calls[0][0].detail).toEqual({ transactionId: 'a0T000000000001' });
        expect(refreshApex).toHaveBeenCalled();

        // "Make another payment" clears the form
        one(element, 'again').click();
        await flush();
        expect(input(element, 'Pay to').value).toBe('');
        expect(input(element, 'Amount').value).toBeUndefined();
    });

    it('shows the server error and stays on the review step', async () => {
        makePayment.mockRejectedValue({ body: { message: 'Insufficient balance. Available: INR 100' } });
        const element = build();
        await fillAndReview(element);
        one(element, 'pay').click();
        await flush();
        expect(one(element, 'form-error').textContent).toBe('Insufficient balance. Available: INR 100');
        expect(one(element, 'summary')).toBeTruthy();
        expect(one(element, 'pay').disabled).toBe(false);
    });

    it('shows a general message for an error without details', async () => {
        makePayment.mockRejectedValue(new Error('network'));
        const element = build();
        await fillAndReview(element);
        one(element, 'pay').click();
        await flush();
        expect(one(element, 'form-error').textContent).toBe('Something went wrong. Please try again.');
    });
});
