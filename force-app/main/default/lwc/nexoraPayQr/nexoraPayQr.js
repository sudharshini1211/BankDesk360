import { LightningElement } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getMyPayInfo from '@salesforce/apex/NexoraPayController.getMyPayInfo';
import findPayee from '@salesforce/apex/NexoraPayController.findPayee';
import sendMoney from '@salesforce/apex/NexoraPayController.sendMoney';
import { qrSvgPath } from 'c/nexoraQrLib';
import { formatInr, parseAmount } from 'c/nexoraFormat';

const STEPS = [
    { key: 'find', number: 1, label: 'Pay ID' },
    { key: 'amount', number: 2, label: 'Amount' },
    { key: 'confirm', number: 3, label: 'Confirm' },
    { key: 'done', number: 4, label: 'Done' }
];
const KNOB = 52; // swipe knob width in px (keep in step with the CSS)

/**
 * nexoraPayQr - Nexora Pay on the Net Banking portal (plan story PAY-QR, 11 Dec 2026).
 *   Receive: the QR code of each of my accounts (it holds only the account's Pay ID), Copy and Download.
 *   Send:    type the Pay ID from another Nexora customer's QR -> check who it is -> amount -> swipe to pay.
 * The mobile app (Nexora Pay) scans the same QR with the camera. Every check is repeated in Apex (NexoraPayService).
 */
export default class NexoraPayQr extends LightningElement {
    // ---- my accounts and QR codes ----
    info;
    isLoading = true;
    loadError;
    selectedId;
    copied = false;

    // ---- send money ----
    step = 'find';
    payIdInput = '';
    payee;
    amountInput = '';
    note = '';
    formError;
    busy = false;
    shake = false;
    result;

    // ---- swipe to pay ----
    swipeX = 0;
    dragging = false;
    swipeDone = false;
    dragStart = 0;
    moved = false; // true when the knob was dragged (then a click is not a tap)

    connectedCallback() {
        this.load();
    }

    /** Loads my accounts (each gets a Pay ID the first time) and my transfer limit. */
    async load() {
        try {
            this.info = await getMyPayInfo();
            this.loadError = undefined;
            const ids = this.info.accounts.map((a) => a.financialAccountId);
            if (!ids.includes(this.selectedId)) {
                this.selectedId = ids[0];
            }
        } catch (error) {
            this.loadError = this.errorText(error);
        } finally {
            this.isLoading = false;
        }
    }

    // =====================================================================
    // Getters for the template
    // =====================================================================
    get accounts() {
        return this.info ? this.info.accounts : [];
    }
    get hasAccounts() {
        return this.accounts.length > 0;
    }
    get noAccounts() {
        return !this.isLoading && !this.loadError && !this.hasAccounts;
    }
    get hasManyAccounts() {
        return this.accounts.length > 1;
    }
    get selected() {
        return this.accounts.find((a) => a.financialAccountId === this.selectedId);
    }

    /** Account pills (only shown when the customer has more than one account). */
    get accountPills() {
        return this.accounts.map((a) => {
            const on = a.financialAccountId === this.selectedId;
            return {
                id: a.financialAccountId,
                label: a.name + ' ' + a.maskedNumber,
                balanceText: formatInr(a.balance),
                checked: on ? 'true' : 'false',
                className: on ? 'pill pill_on' : 'pill'
            };
        });
    }

    /** The QR code of the selected account, drawn as one SVG path (cached per text). */
    get qr() {
        const text = this.selected ? this.selected.qrText : '';
        if (!text) {
            return null;
        }
        if (!this._qr || this._qrText !== text) {
            this._qrText = text;
            this._qr = qrSvgPath(text, 'H');
        }
        return this._qr;
    }
    get qrViewBox() {
        return this.qr ? '0 0 ' + this.qr.size + ' ' + this.qr.size : '0 0 1 1';
    }
    // Nexora mark in the middle of the QR (error level H still reads with it covered)
    get logoBox() {
        const size = this.qr ? this.qr.size : 0;
        const box = Math.round(size * 0.22);
        const start = (size - box) / 2;
        return { x: start, y: start, size: box, textX: size / 2, textY: size / 2 + box * 0.28, font: box * 0.75 };
    }
    get qrLabel() {
        return this.selected ? 'Nexora Pay QR code for ' + this.selected.name + ' ' + this.selected.maskedNumber : '';
    }
    get selectedBalanceText() {
        return this.selected ? formatInr(this.selected.balance) : '';
    }
    get copyLabel() {
        return this.copied ? 'Copied' : 'Copy Pay ID';
    }
    get limitText() {
        return this.info ? this.info.transferLimitText : '';
    }

    // ---- send steps ----
    get isFindStep() { return this.step === 'find'; }
    get isAmountStep() { return this.step === 'amount'; }
    get isConfirmStep() { return this.step === 'confirm'; }
    get isDoneStep() { return this.step === 'done'; }
    get sendCardClass() { return this.shake ? 'card card_shake' : 'card'; }

    get steps() {
        const current = STEPS.findIndex((s) => s.key === this.step);
        return STEPS.map((s, index) => {
            let className = 'step';
            if (index === current) className += ' step_current';
            else if (index < current) className += ' step_done';
            return { ...s, className, current: index === current ? 'step' : null };
        });
    }

    get payeeInitials() {
        if (!this.payee) return '';
        return this.payee.displayName.split(/\s+/).slice(0, 2).map((w) => w.charAt(0)).join('').toUpperCase();
    }
    get amountValue() {
        return parseAmount(this.amountInput);
    }
    get amountText() {
        const value = this.amountValue;
        return Number.isNaN(value) ? formatInr(0) : formatInr(value);
    }
    get balanceAfterText() {
        return this.selected ? formatInr(this.selected.balance - (this.amountValue || 0)) : '';
    }
    get newBalanceText() {
        return this.result ? formatInr(this.result.newBalance) : '';
    }
    get findLabel() {
        return this.busy ? 'Checking…' : 'Find account';
    }

    // ---- swipe to pay ----
    get swipeLabel() {
        return this.busy ? 'Sending…' : 'Swipe to pay ' + this.amountText;
    }
    get swipeClass() {
        return 'swipe' + (this.swipeDone ? ' swipe_done' : '');
    }
    get knobClass() {
        return 'swipe-knob' + (this.dragging ? ' swipe-knob_drag' : '');
    }
    get knobStyle() {
        return 'transform: translateX(' + this.swipeX + 'px)';
    }
    get fillStyle() {
        return 'width: ' + (this.swipeX + KNOB + 4) + 'px';
    }
    get swipeTextStyle() {
        return 'opacity: ' + Math.max(0, 1 - this.swipeX / 160);
    }
    get knobSymbol() {
        return this.swipeDone ? '✓' : '»';
    }

    // =====================================================================
    // Receive: choose account, copy, download
    // =====================================================================
    handleAccountPick(event) {
        this.selectedId = event.currentTarget.dataset.id;
        this.copied = false;
    }

    async handleCopy() {
        try {
            await navigator.clipboard.writeText(this.selected.payId);
            this.copied = true;
        } catch {
            // Clipboard not allowed in this browser: the Pay ID is on screen to copy by hand
            this.toast('Copy the Pay ID by hand', this.selected.payId, 'info');
        }
    }

    /** Saves the QR as a PNG picture (drawn on a canvas from the same modules). */
    handleDownload() {
        const qr = this.qr;
        if (!qr) return;
        const scale = 12;
        const canvas = document.createElement('canvas');
        canvas.width = qr.size * scale;
        canvas.height = qr.size * scale;
        const ctx = canvas.getContext('2d');
        if (!ctx) return;
        // A canvas cannot read CSS variables: brand White and Nexora Navy as plain values
        ctx.fillStyle = '#FFFFFF';
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        ctx.fillStyle = '#0A2540';
        ctx.scale(scale, scale);
        ctx.fill(new Path2D(qr.path));
        const link = this.template.querySelector('[data-id="download"]');
        link.href = canvas.toDataURL('image/png');
        link.download = 'Nexora-Pay-' + this.selected.payId + '.png';
        link.click();
    }

    // =====================================================================
    // Send: step 1 - who am I paying?
    // =====================================================================
    handlePayIdChange(event) {
        this.payIdInput = event.target.value;
        this.formError = undefined;
    }

    handlePayIdKey(event) {
        if (event.key === 'Enter') {
            this.handleFind();
        }
    }

    async handleFind() {
        if (!this.payIdInput || !this.payIdInput.trim()) {
            this.showError('Enter the Pay ID shown under the other person’s QR code.');
            return;
        }
        this.busy = true;
        this.formError = undefined;
        try {
            this.payee = await findPayee({ payId: this.payIdInput });
            this.step = 'amount';
        } catch (error) {
            this.showError(this.errorText(error));
        } finally {
            this.busy = false;
        }
    }

    // =====================================================================
    // Send: step 2 - amount
    // =====================================================================
    handleAmountChange(event) {
        this.amountInput = event.target.value;
        this.formError = undefined;
    }
    handleNoteChange(event) {
        this.note = event.target.value;
    }
    handleChangePayee() {
        this.step = 'find';
        this.formError = undefined;
    }

    handleContinue() {
        const value = this.amountValue;
        if (!this.selected) {
            this.showError('Please choose the account to send money from.');
            return;
        }
        if (Number.isNaN(value) || value <= 0) {
            this.showError('Enter an amount more than zero, e.g. 1,500.');
            return;
        }
        if (value > this.info.transferLimit) {
            this.showError('A single Nexora Pay transfer can be up to ' + this.limitText + '.');
            return;
        }
        if (value > this.selected.balance) {
            this.showError('This is more than your available balance (' + this.selectedBalanceText + ').');
            return;
        }
        this.resetSwipe();
        this.step = 'confirm';
    }

    handleBack() {
        this.step = 'amount';
        this.formError = undefined;
    }

    // =====================================================================
    // Send: step 3 - swipe to pay (tap or Enter on the knob also pays, for keyboard users)
    // =====================================================================
    maxSwipe() {
        const track = this.template.querySelector('[data-id="swipe"]');
        return track ? Math.max(0, track.getBoundingClientRect().width - KNOB - 8) : 240;
    }

    handlePointerDown(event) {
        if (this.swipeDone || this.busy) return;
        this.dragging = true;
        this.moved = false;
        this.dragStart = event.clientX - this.swipeX;
        if (event.currentTarget.setPointerCapture) {
            event.currentTarget.setPointerCapture(event.pointerId);
        }
    }

    handlePointerMove(event) {
        if (!this.dragging) return;
        const x = Math.max(0, Math.min(this.maxSwipe(), event.clientX - this.dragStart));
        if (Math.abs(x - this.swipeX) > 2) this.moved = true;
        this.swipeX = x;
    }

    handlePointerUp() {
        if (!this.dragging) return;
        this.dragging = false;
        if (this.swipeX > this.maxSwipe() * 0.85) {
            this.completeSwipe();
        } else if (this.moved) {
            this.swipeX = 0; // springs back (CSS transition with a small overshoot)
        }
    }

    handleKnobClick() {
        if (!this.moved && !this.swipeDone && !this.busy) {
            this.completeSwipe();
        }
        this.moved = false;
    }

    completeSwipe() {
        this.swipeDone = true;
        this.swipeX = this.maxSwipe();
        this.pay();
    }

    resetSwipe() {
        this.swipeX = 0;
        this.swipeDone = false;
        this.dragging = false;
        this.moved = false;
    }

    async pay() {
        this.busy = true;
        this.formError = undefined;
        try {
            this.result = await sendMoney({
                fromAccountId: this.selectedId,
                payId: this.payee.payId,
                amount: this.amountValue,
                note: this.note
            });
            this.step = 'done';
            this.toast('Money sent', this.result.message, 'success');
            // Let other components (e.g. the transaction feed) refresh themselves
            this.dispatchEvent(new CustomEvent('paymentcomplete', {
                detail: { transactionId: this.result.debitTransactionId }, bubbles: true, composed: true
            }));
            await this.load(); // new balance on the account pills
        } catch (error) {
            this.resetSwipe();
            this.showError(this.errorText(error));
        } finally {
            this.busy = false;
        }
    }

    // =====================================================================
    // Done
    // =====================================================================
    handleSendAgain() {
        this.step = 'find';
        this.payIdInput = '';
        this.payee = undefined;
        this.amountInput = '';
        this.note = '';
        this.result = undefined;
        this.formError = undefined;
        this.resetSwipe();
    }

    // =====================================================================
    // Feedback helpers
    // =====================================================================
    /** Red message plus a short shake of the card (Nexora design rules rule 10). */
    showError(message) {
        this.formError = message;
        this.shake = true;
    }
    handleShakeEnd() {
        this.shake = false;
    }
    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
    errorText(error) {
        if (error && error.body && error.body.message) return error.body.message;
        return 'Something went wrong. Please try again.';
    }
}
