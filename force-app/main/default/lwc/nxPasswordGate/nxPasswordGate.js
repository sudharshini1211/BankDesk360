// nxPasswordGate - mandatory "Set your own password" screen at the FIRST Net Banking login.
// Every new customer gets a first password built from their own details (PortalPasswordService); until they
// choose a password of their own (User.Must_Change_Password__c = true) this screen covers every portal page.
// It sits inside nxPortalHeader, which is on every Net Banking page, so it cannot be skipped by changing page.
import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import mustChangePassword from '@salesforce/apex/PortalPasswordService.mustChangePassword';
import changeMyPassword from '@salesforce/apex/PortalPasswordService.changeMyPassword';
import { goTo } from 'c/nxBrand';
import { clearChatIdentity } from 'c/nexoraChatIdentity';

export default class NxPasswordGate extends NavigationMixin(LightningElement) {
    isOpen = false;
    done = false;
    saving = false;
    newPassword = '';
    confirmPassword = '';
    errorMessage;

    // Apex reads the logged-in user's own flag; nothing comes from the page.
    // Called (not wired) on purpose: the answer must never come from a cache after the password was changed.
    connectedCallback() {
        mustChangePassword()
            .then((mustChange) => {
                this.isOpen = mustChange === true;
            })
            .catch(() => {
                this.isOpen = false; // never lock the customer out because of a load error
            });
    }

    handleField(event) {
        this[event.target.dataset.field] = event.target.value;
    }

    /** Same rules as the Apex check, so the customer sees a message at once (Doherty threshold). */
    get localError() {
        if (!this.newPassword || this.newPassword !== this.confirmPassword) {
            return 'The two passwords do not match.';
        }
        if (this.newPassword.length < 8 || !/[A-Za-z]/.test(this.newPassword) || !/[0-9]/.test(this.newPassword)) {
            return 'Use at least 8 characters with letters and numbers.';
        }
        return undefined;
    }

    async handleSave() {
        this.errorMessage = this.localError;
        if (this.errorMessage) {
            return;
        }
        this.saving = true;
        try {
            await changeMyPassword({ newPassword: this.newPassword, confirmPassword: this.confirmPassword });
            this.done = true;
        } catch (error) {
            this.errorMessage = (error && error.body && error.body.message) || 'Your password could not be changed. Please try again.';
        } finally {
            // never keep the password in memory longer than needed
            this.newPassword = '';
            this.confirmPassword = '';
            this.saving = false;
        }
    }

    handleContinue() {
        this.isOpen = false;
    }

    handleLogout() {
        clearChatIdentity();
        goTo(this, 'logout');
    }
}
