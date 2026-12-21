import { LightningElement, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getMyAccounts from '@salesforce/apex/PaymentController.getMyAccounts';
import makePayment from '@salesforce/apex/PaymentController.makePayment';

const MAX_AMOUNT = 100000; // keep in step with PaymentService.MAX_AMOUNT
const inr = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' });

export default class Bd360MakePayment extends LightningElement {
    step = 'form'; // form -> confirm -> done
    accounts = [];
    wiredAccountsResult;
    loadError;
    formError;
    isPaying = false;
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
            this.loadError = undefined;
            if (!this.financialAccountId && this.accounts.length === 1) {
                this.financialAccountId = this.accounts[0].financialAccountId;
            }
        } else if (value.error) {
            this.loadError = this.errorText(value.error);
        }
    }

    // ---------- getters for the template ----------
    get isFormStep() { return this.step === 'form'; }
    get isConfirmStep() { return this.step === 'confirm'; }
    get isDoneStep() { return this.step === 'done'; }

    get accountOptions() {
        return this.accounts.map((a) => ({ label: a.name, value: a.financialAccountId }));
    }
    get selectedAccount() {
        return this.accounts.find((a) => a.financialAccountId === this.financialAccountId);
    }
    get selectedAccountName() { return this.selectedAccount ? this.selectedAccount.name : ''; }
    get selectedBalanceText() {
        return this.selectedAccount ? inr.format(this.selectedAccount.balance) : '';
    }
    get amountText() { return inr.format(Number(this.amount || 0)); }
    get newBalanceText() { return this.result ? inr.format(this.result.newBalance) : ''; }
    get payButtonLabel() { return this.isPaying ? 'Paying...' : 'Pay ' + this.amountText; }

    // ---------- input handlers ----------
    handleAccountChange(e) { this.financialAccountId = e.detail.value; this.formError = undefined; }
    handlePayeeChange(e) { this.payee = e.target.value; this.formError = undefined; }
    handleAmountChange(e) { this.amount = e.target.value; this.formError = undefined; }
    handleNoteChange(e) { this.note = e.target.value; }

    // ---------- step 1 -> 2 ----------
    handleReview() {
        const inputs = [...this.template.querySelectorAll('lightning-combobox, lightning-input')];
        const allValid = inputs.every((input) => input.reportValidity());
        if (!allValid) return;

        const value = Number(this.amount);
        if (this.selectedAccount && value > this.selectedAccount.balance) {
            this.formError = 'Amount is more than your available balance.';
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
            this.formError = this.errorText(error);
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

    errorText(error) {
        if (error && error.body && error.body.message) return error.body.message;
        return 'Something went wrong. Please try again.';
    }
}
