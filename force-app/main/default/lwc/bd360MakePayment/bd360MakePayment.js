import { LightningElement, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getMyAccounts from '@salesforce/apex/PaymentController.getMyAccounts';
import makePayment from '@salesforce/apex/PaymentController.makePayment';

const MAX_AMOUNT = 100000; // keep in step with PaymentService.MAX_AMOUNT
// Indian digit grouping, e.g. ₹1,25,000.00 (Nexora design rules rule 16)
const inr = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' });

const STEPS = [
    { key: 'form', number: 1, label: 'Details' },
    { key: 'confirm', number: 2, label: 'Review' },
    { key: 'done', number: 3, label: 'Done' }
];

/**
 * bd360MakePayment - Nexora Net Banking "Make a payment" (plan story PAY-1012).
 * Steps: enter details -> review -> pay -> done. All checks are repeated in Apex (PaymentService).
 */
export default class Bd360MakePayment extends LightningElement {
    step = 'form'; // form -> confirm -> done
    accounts = [];
    accountsLoaded = false;
    wiredAccountsResult;
    loadError;
    formError;
    isPaying = false;
    shake = false;
    result;
    maxAmount = MAX_AMOUNT;

    financialAccountId;
    payee = '';
    amount;
    note = '';

    // ---------- load the customer's accounts ----------
    @wire(getMyAccounts)
    wiredAccounts(value) {
        this.wiredAccountsResult = value;
        if (value.data) {
            this.accounts = value.data;
            this.accountsLoaded = true;
            this.loadError = undefined;
            if (!this.financialAccountId && this.accounts.length === 1) {
                this.financialAccountId = this.accounts[0].financialAccountId;
            }
        } else if (value.error) {
            this.accountsLoaded = true;
            this.loadError = this.errorText(value.error);
        }
    }

    // ---------- getters for the template ----------
    get isFormStep() { return this.step === 'form'; }
    get isConfirmStep() { return this.step === 'confirm'; }
    get isDoneStep() { return this.step === 'done'; }
    get isLoading() { return !this.accountsLoaded; }

    get cardClass() { return this.shake ? 'card card_shake' : 'card'; }

    /** Step pills: the current one is navy, earlier ones are green. */
    get steps() {
        const currentIndex = STEPS.findIndex((s) => s.key === this.step);
        return STEPS.map((s, index) => {
            let className = 'step';
            if (index === currentIndex) className += ' step_current';
            else if (index < currentIndex) className += ' step_done';
            return { ...s, className, current: index === currentIndex ? 'step' : null };
        });
    }

    /** One tile per account (a big tap target instead of a dropdown). */
    get accountTiles() {
        return this.accounts.map((a) => {
            const checked = a.financialAccountId === this.financialAccountId;
            return {
                financialAccountId: a.financialAccountId,
                name: a.name,
                balanceText: inr.format(a.balance),
                checked: checked ? 'true' : 'false',
                className: checked ? 'tile tile_on' : 'tile'
            };
        });
    }

    get selectedAccount() {
        return this.accounts.find((a) => a.financialAccountId === this.financialAccountId);
    }
    get selectedAccountName() { return this.selectedAccount ? this.selectedAccount.name : ''; }
    get amountText() { return inr.format(Number(this.amount || 0)); }
    get balanceAfterText() {
        return this.selectedAccount ? inr.format(this.selectedAccount.balance - Number(this.amount || 0)) : '';
    }
    get newBalanceText() { return this.result ? inr.format(this.result.newBalance) : ''; }
    get payButtonLabel() { return this.isPaying ? 'Paying...' : 'Pay ' + this.amountText; }
    get isPayingText() { return this.isPaying ? 'true' : 'false'; }

    // ---------- input handlers ----------
    handleAccountPick(e) {
        this.financialAccountId = e.currentTarget.dataset.account;
        this.formError = undefined;
    }
    handlePayeeChange(e) { this.payee = e.target.value; this.formError = undefined; }
    handleAmountChange(e) { this.amount = e.target.value; this.formError = undefined; }
    handleNoteChange(e) { this.note = e.target.value; }

    // ---------- step 1 -> 2 ----------
    handleReview() {
        const inputs = [...this.template.querySelectorAll('lightning-input')];
        const allValid = inputs.every((input) => input.reportValidity());
        if (!this.financialAccountId) {
            this.showError('Please choose an account to pay from.');
            return;
        }
        if (!allValid) {
            this.shakeCard();
            return;
        }
        const value = Number(this.amount);
        if (this.selectedAccount && value > this.selectedAccount.balance) {
            this.showError('Amount is more than your available balance.');
            return;
        }
        this.step = 'confirm';
    }

    handleBack() { this.step = 'form'; this.formError = undefined; }

    // ---------- step 2 -> 3 ----------
    async handlePay() {
        this.isPaying = true;
        this.formError = undefined;
        try {
            this.result = await makePayment({
                financialAccountId: this.financialAccountId,
                amount: Number(this.amount),
                payee: this.payee,
                note: this.note
            });
            this.step = 'done';
            this.dispatchEvent(new ShowToastEvent({
                title: 'Payment successful', message: this.result.message, variant: 'success'
            }));
            // Let other components (e.g. a transactions list) refresh themselves
            this.dispatchEvent(new CustomEvent('paymentcomplete', {
                detail: { transactionId: this.result.transactionId }, bubbles: true, composed: true
            }));
            await refreshApex(this.wiredAccountsResult);
        } catch (error) {
            this.showError(this.errorText(error));
        } finally {
            this.isPaying = false;
        }
    }

    handleReset() {
        this.step = 'form';
        this.payee = '';
        this.amount = undefined;
        this.note = '';
        this.result = undefined;
        this.formError = undefined;
    }

    // ---------- feedback helpers ----------
    /** Red message plus a short shake of the card (Nexora design rules rule 10). */
    showError(message) {
        this.formError = message;
        this.shakeCard();
    }
    shakeCard() { this.shake = true; }
    handleShakeEnd() { this.shake = false; }

    errorText(error) {
        if (error && error.body && error.body.message) return error.body.message;
        return 'Something went wrong. Please try again.';
    }
}
