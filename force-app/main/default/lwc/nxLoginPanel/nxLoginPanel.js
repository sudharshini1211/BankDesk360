// nxLoginPanel - the Login page body (design file 2-Login): photo with headline on the left,
// "Welcome to Nexora" login card on the right, small footer at the bottom.
//
// Login flow: Apex NexoraLoginController.login → Site.login → returns a URL that finishes the login.
// We open that URL with lightning/navigation (standard__webPage), never with window.location.
// "Remember me" only keeps the USERNAME in this browser (never the password).
// App mode (11 Dec): when the Nexora Bank mobile app opens this page for its OAuth login, a compact
// phone-style layout is shown instead of the website layout (nxBrand.isAppLogin).
import { LightningElement, wire } from 'lwc';
import { NavigationMixin, CurrentPageReference } from 'lightning/navigation';
import login from '@salesforce/apex/NexoraLoginController.login';
import { loadBrand, imageUrl, goTo, isAppLogin } from 'c/nxBrand';

const REMEMBER_KEY = 'nexoraRememberedUsername';
const LOGOUT_REASON_KEY = 'nexoraLogoutReason'; // set by nxIdleTimeout before an automatic logout
const TEXT_SIZE_EVENT = 'nxtextsize';

export default class NxLoginPanel extends NavigationMixin(LightningElement) {
    username = '';
    password = '';
    rememberMe = false;
    startUrl;
    errorMessage;
    idleMessage;
    isWorking = false;
    textSize = 'normal';
    appMode = false;
    showPassword = false;
    photoUrl = imageUrl('login.jpg');
    year = new Date().getFullYear();

    connectedCallback() {
        loadBrand(this);
        this.readRememberedUsername();
        this.readLogoutReason();
        this.sizeListener = (event) => {
            this.textSize = event.detail && event.detail.size ? event.detail.size : 'normal';
        };
        window.addEventListener(TEXT_SIZE_EVENT, this.sizeListener);
    }

    disconnectedCallback() {
        window.removeEventListener(TEXT_SIZE_EVENT, this.sizeListener);
    }

    // Salesforce adds ?startURL=/... when a logged-out visitor opened a private page
    @wire(CurrentPageReference)
    wiredPage(pageRef) {
        this.startUrl = pageRef && pageRef.state ? pageRef.state.startURL : undefined;
        this.appMode = isAppLogin(this.startUrl);
    }

    /** After an automatic logout (3 minutes idle) explain why, once. */
    readLogoutReason() {
        try {
            if (window.sessionStorage.getItem(LOGOUT_REASON_KEY) === 'idle') {
                this.idleMessage = 'For your safety you were logged out after 3 minutes without activity. Please log in again.';
                window.sessionStorage.removeItem(LOGOUT_REASON_KEY);
            }
        } catch {
            // storage blocked: no message, the login still works
        }
    }

    readRememberedUsername() {
        try {
            const saved = window.localStorage.getItem(REMEMBER_KEY);
            if (saved) {
                this.username = saved;
                this.rememberMe = true;
            }
        } catch {
            // storage blocked (private mode): the form simply starts empty
        }
    }

    saveRememberedUsername() {
        try {
            if (this.rememberMe) {
                window.localStorage.setItem(REMEMBER_KEY, this.username.trim());
            } else {
                window.localStorage.removeItem(REMEMBER_KEY);
            }
        } catch {
            // storage blocked: nothing to do
        }
    }

    get cardClass() {
        return 'card card_' + this.textSize + (this.errorMessage ? ' card_shake' : '');
    }

    get appSheetClass() {
        return 'appview__sheet' + (this.errorMessage ? ' card_shake' : '');
    }

    get passwordType() {
        return this.showPassword ? 'text' : 'password';
    }

    get passwordToggleText() {
        return this.showPassword ? 'Hide' : 'Show';
    }

    get passwordToggleLabel() {
        return this.showPassword ? 'Hide password' : 'Show password';
    }

    togglePassword() {
        this.showPassword = !this.showPassword;
    }

    get buttonLabel() {
        return this.isWorking ? 'Logging in…' : 'Login';
    }

    // ---------- events

    handleUsername(event) {
        this.username = event.target.value;
    }

    handlePassword(event) {
        this.password = event.target.value;
    }

    handleRemember(event) {
        this.rememberMe = event.target.checked;
    }

    handleAction(event) {
        goTo(this, event.currentTarget.dataset.target);
    }

    async handleSubmit(event) {
        event.preventDefault();
        this.errorMessage = undefined;
        if (!this.username.trim() || !this.password) {
            this.errorMessage = 'Please enter your username and password.';
            return;
        }
        this.isWorking = true;
        try {
            const url = await login({ username: this.username.trim(), password: this.password, startUrl: this.startUrl });
            this.saveRememberedUsername();
            this.password = '';
            this[NavigationMixin.Navigate]({ type: 'standard__webPage', attributes: { url } }, true);
        } catch (error) {
            this.errorMessage = error && error.body && error.body.message
                ? error.body.message
                : 'We could not log you in. Please try again.';
            this.password = '';
        } finally {
            this.isWorking = false;
        }
    }
}
