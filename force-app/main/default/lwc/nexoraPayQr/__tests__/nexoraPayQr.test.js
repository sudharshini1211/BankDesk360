/**
 * Jest tests for nexoraPayQr (Nexora Pay, plan story PAY-QR).
 * Receive (QR, copy) and Send (Pay ID -> amount -> swipe -> done). Apex is mocked; synthetic data only.
 */
import { createElement } from 'lwc';
import NexoraPayQr from 'c/nexoraPayQr';
import getMyPayInfo from '@salesforce/apex/NexoraPayController.getMyPayInfo';
import findPayee from '@salesforce/apex/NexoraPayController.findPayee';
import sendMoney from '@salesforce/apex/NexoraPayController.sendMoney';

jest.mock('@salesforce/apex/NexoraPayController.getMyPayInfo', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/NexoraPayController.findPayee', () => ({ default: jest.fn() }), { virtual: true });
jest.mock('@salesforce/apex/NexoraPayController.sendMoney', () => ({ default: jest.fn() }), { virtual: true });

const PRIYA = {
    financialAccountId: 'a0F000000000001', name: 'Nexora Savings Account - Sharma', accountType: 'Savings',
    maskedNumber: '•••• 0077', payId: 'NXPAY-H9S6GZ5A', qrText: 'nexorapay://pay?id=NXPAY-H9S6GZ5A', balance: 10000
};
const SECOND = {
    financialAccountId: 'a0F000000000002', name: 'Nexora Current Account - Sharma', accountType: 'Current',
    maskedNumber: '•••• 0099', payId: 'NXPAY-ABCDEFGH', qrText: 'nexorapay://pay?id=NXPAY-ABCDEFGH', balance: 2500
};
const INFO = { accounts: [PRIYA], transferLimit: 100000, transferLimitText: '₹1,00,000' };
const KAVYA = { payId: 'NXPAY-TSHXHMYA', displayName: 'Kavya M.', maskedNumber: '•••• 0081', accountType: 'Savings' };

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
const one = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);

async function build(info = INFO) {
    getMyPayInfo.mockResolvedValue(info);
    const element = createElement('c-nexora-pay-qr', { is: NexoraPayQr });
    document.body.appendChild(element);
    await flush();
    await flush();
    return element;
}

async function type(element, id, value) {
    const field = one(element, id);
    field.value = value;
    field.dispatchEvent(new CustomEvent('input'));
    await flush();
}

/** Finds Kavya by Pay ID and types an amount, then clicks Continue. */
async function toConfirm(element, amount = '1,500') {
    findPayee.mockResolvedValue(KAVYA);
    await type(element, 'pay-id-input', 'nxpay-tshx hmya');
    one(element, 'find').click();
    await flush();
    await type(element, 'amount', amount);
    await type(element, 'note', 'Lunch');
    one(element, 'continue').click();
    await flush();
}

describe('c-nexora-pay-qr', () => {
    afterEach(() => {
        while (document.body.firstChild) document.body.removeChild(document.body.firstChild);
        jest.clearAllMocks();
    });

    it('shows my QR code, Pay ID and masked number', async () => {
        const element = await build();
        const svg = one(element, 'qr');
        expect(svg).not.toBeNull();
        expect(svg.getAttribute('aria-label')).toContain('•••• 0077');
        expect(svg.querySelector('.qr-dots').getAttribute('d')).toMatch(/^M\d+ \d+h1v1h-1z/);
        expect(one(element, 'pay-id').textContent).toBe('NXPAY-H9S6GZ5A');
        expect(one(element, 'receive').textContent).toContain('Nexora Savings Account - Sharma');
    });

    it('downloads the QR as a PNG picture', async () => {
        const ctx = { fillRect: jest.fn(), scale: jest.fn(), fill: jest.fn(), fillStyle: '' };
        const getContext = jest.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(ctx);
        const toDataURL = jest.spyOn(HTMLCanvasElement.prototype, 'toDataURL').mockReturnValue('data:image/png;base64,AAAA');
        global.Path2D = jest.fn();
        const element = await build();
        const link = one(element, 'download');
        link.click = jest.fn();
        one(element, 'download-btn').click();
        expect(ctx.fill).toHaveBeenCalled();
        expect(link.click).toHaveBeenCalled();
        expect(link.download).toBe('Nexora-Pay-NXPAY-H9S6GZ5A.png');
        getContext.mockRestore();
        toDataURL.mockRestore();
    });

    it('does nothing on Download when the browser has no canvas drawing', async () => {
        const getContext = jest.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(null);
        const element = await build();
        const link = one(element, 'download');
        link.click = jest.fn();
        one(element, 'download-btn').click();
        expect(link.click).not.toHaveBeenCalled();
        getContext.mockRestore();
    });

    it('shows the Pay ID in a toast when copying is not allowed', async () => {
        Object.defineProperty(navigator, 'clipboard', { value: { writeText: () => Promise.reject(new Error('blocked')) }, configurable: true });
        const element = await build();
        const toast = jest.fn();
        element.addEventListener('lightning__showtoast', toast);
        one(element, 'copy').click();
        await flush();
        expect(toast).toHaveBeenCalled();
        expect(one(element, 'copy').textContent).toBe('Copy Pay ID');
    });

    it('finds the payee when Enter is pressed and goes back with Change', async () => {
        const element = await build();
        findPayee.mockResolvedValue(KAVYA);
        await type(element, 'pay-id-input', 'NXPAY-TSHXHMYA');
        one(element, 'pay-id-input').dispatchEvent(Object.assign(new CustomEvent('keydown'), { key: 'Enter' }));
        await flush();
        expect(one(element, 'payee')).not.toBeNull();
        element.shadowRoot.querySelector('.change').click();
        await flush();
        expect(one(element, 'pay-id-input')).not.toBeNull();
    });

    it('lets a customer with two accounts choose the account to pay from', async () => {
        const element = await build({ ...INFO, accounts: [PRIYA, SECOND] });
        findPayee.mockResolvedValue(KAVYA);
        await type(element, 'pay-id-input', 'NXPAY-TSHXHMYA');
        one(element, 'find').click();
        await flush();
        const fromPills = [...one(element, 'send').querySelectorAll('.pill')];
        expect(fromPills).toHaveLength(2);
        fromPills[1].click();
        await flush();
        await type(element, 'amount', '3000');
        one(element, 'continue').click();
        await flush();
        expect(one(element, 'form-error').textContent).toContain('₹2,500.00');
    });

    it('shows a message when loading fails', async () => {
        getMyPayInfo.mockRejectedValue({ body: { message: 'Only Nexora Bank customers can make payments.' } });
        const element = createElement('c-nexora-pay-qr', { is: NexoraPayQr });
        document.body.appendChild(element);
        await flush();
        await flush();
        expect(one(element, 'load-error').textContent).toBe('Only Nexora Bank customers can make payments.');
        expect(one(element, 'qr')).toBeNull();
    });

    it('says so when the customer has no active account', async () => {
        const element = await build({ accounts: [], transferLimit: 100000, transferLimitText: '₹1,00,000' });
        expect(one(element, 'no-accounts')).not.toBeNull();
    });

    it('copies the Pay ID', async () => {
        const writeText = jest.fn(() => Promise.resolve());
        Object.defineProperty(navigator, 'clipboard', { value: { writeText }, configurable: true });
        const element = await build();
        one(element, 'copy').click();
        await flush();
        expect(writeText).toHaveBeenCalledWith('NXPAY-H9S6GZ5A');
        expect(one(element, 'copy').textContent).toBe('Copied');
    });

    it('switches the QR when another account is picked', async () => {
        const element = await build({ ...INFO, accounts: [PRIYA, SECOND] });
        const pills = [...element.shadowRoot.querySelectorAll('.pill')];
        expect(pills).toHaveLength(2);
        pills[1].click();
        await flush();
        expect(one(element, 'pay-id').textContent).toBe('NXPAY-ABCDEFGH');
    });

    it('asks for a Pay ID and shows lookup errors', async () => {
        const element = await build();
        one(element, 'find').click();
        await flush();
        expect(one(element, 'form-error').textContent).toContain('Enter the Pay ID');

        findPayee.mockRejectedValue({ body: { message: 'No active Nexora Bank account was found for this QR code.' } });
        await type(element, 'pay-id-input', 'NXPAY-ZZZZZZZZ');
        one(element, 'find').click();
        await flush();
        await flush();
        expect(one(element, 'form-error').textContent).toContain('No active Nexora Bank account');
        expect(one(element, 'payee')).toBeNull();
    });

    it('checks the amount before the confirm step', async () => {
        const element = await build();
        findPayee.mockResolvedValue(KAVYA);
        await type(element, 'pay-id-input', 'NXPAY-TSHXHMYA');
        one(element, 'find').click();
        await flush();
        expect(one(element, 'payee').textContent).toContain('Kavya M.');
        expect(findPayee).toHaveBeenCalledWith({ payId: 'NXPAY-TSHXHMYA' });

        await type(element, 'amount', 'abc');
        one(element, 'continue').click();
        await flush();
        expect(one(element, 'form-error').textContent).toContain('more than zero');

        await type(element, 'amount', '1,50,000');
        one(element, 'continue').click();
        await flush();
        expect(one(element, 'form-error').textContent).toContain('₹1,00,000');

        await type(element, 'amount', '20000');
        one(element, 'continue').click();
        await flush();
        expect(one(element, 'form-error').textContent).toContain('available balance');
        expect(one(element, 'review')).toBeNull();
    });

    it('sends money after the knob is tapped and shows the receipt', async () => {
        const element = await build();
        await toConfirm(element);
        expect(one(element, 'review').textContent).toContain('Kavya M.');

        sendMoney.mockResolvedValue({
            reference: 'NXP2612111430551234', debitTransactionId: 'a1X000000000001', amount: 1500,
            newBalance: 8500, payeeName: 'Kavya M.', payeeMaskedNumber: '•••• 0081',
            message: '₹1,500 sent to Kavya M. (•••• 0081).'
        });
        const completed = jest.fn();
        element.addEventListener('paymentcomplete', completed);
        one(element, 'knob').click();
        await flush();
        await flush();
        await flush();

        expect(sendMoney).toHaveBeenCalledWith({
            fromAccountId: 'a0F000000000001', payId: 'NXPAY-TSHXHMYA', amount: 1500, note: 'Lunch'
        });
        expect(one(element, 'done').textContent).toContain('NXP2612111430551234');
        expect(completed).toHaveBeenCalled();
        expect(getMyPayInfo).toHaveBeenCalledTimes(2); // balances reloaded

        one(element, 'again').click();
        await flush();
        expect(one(element, 'pay-id-input')).not.toBeNull();
    });

    it('pays after a full swipe and stays on confirm when the server refuses', async () => {
        const element = await build();
        await toConfirm(element, '500');
        sendMoney.mockRejectedValue({ body: { message: 'Insufficient balance. Available: ₹100' } });

        const knob = one(element, 'knob');
        one(element, 'swipe').getBoundingClientRect = () => ({ width: 300 });
        knob.dispatchEvent(Object.assign(new CustomEvent('pointerdown'), { clientX: 0, pointerId: 1 }));
        knob.dispatchEvent(Object.assign(new CustomEvent('pointermove'), { clientX: 280 }));
        knob.dispatchEvent(new CustomEvent('pointerup'));
        await flush();
        await flush();

        expect(sendMoney).toHaveBeenCalled();
        expect(one(element, 'form-error').textContent).toContain('Insufficient balance');
        expect(one(element, 'review')).not.toBeNull();

        one(element, 'back').click();
        await flush();
        expect(one(element, 'amount')).not.toBeNull();
    });

    it('springs back when the swipe is too short', async () => {
        const element = await build();
        await toConfirm(element, '500');
        const knob = one(element, 'knob');
        one(element, 'swipe').getBoundingClientRect = () => ({ width: 300 });
        knob.dispatchEvent(Object.assign(new CustomEvent('pointerdown'), { clientX: 0, pointerId: 1 }));
        knob.dispatchEvent(Object.assign(new CustomEvent('pointermove'), { clientX: 60 }));
        knob.dispatchEvent(new CustomEvent('pointerup'));
        knob.click(); // the click that follows a drag must not pay
        await flush();
        expect(sendMoney).not.toHaveBeenCalled();
        expect(knob.getAttribute('style')).toContain('translateX(0px)');
    });
});
