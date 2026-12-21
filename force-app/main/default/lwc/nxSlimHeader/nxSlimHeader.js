// nxSlimHeader - the slim white header of the Login and Open an Account pages (design files 2 and 4).
//   variant "login": logo, text-size control (A · A+ · A++), helpline, "← Back to home"
//   variant "apply": logo, "Already a customer? Login"
//   Hidden when the mobile app opened the login page (app mode, see nxBrand.isAppLogin).
// The text-size buttons send a window event "nxtextsize"; nxLoginPanel listens and scales its form.
import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin, CurrentPageReference } from 'lightning/navigation';
import { loadBrand, goTo, isAppLogin } from 'c/nxBrand';

const TEXT_SIZE_EVENT = 'nxtextsize';

export default class NxSlimHeader extends NavigationMixin(LightningElement) {
    @api variant = 'login';
    @api helpline = '1800-000-0000';

    textSize = 'normal';
    appMode = false;

    @wire(CurrentPageReference)
    wiredPage(pageRef) {
        this.appMode = isAppLogin(pageRef && pageRef.state ? pageRef.state.startURL : undefined);
    }

    get showHeader() {
        return !this.appMode;
    }

    connectedCallback() {
        loadBrand(this);
    }

    get isLogin() {
        return this.variant !== 'apply';
    }

    get sizes() {
        return [
            { key: 'normal', label: 'A', ariaLabel: 'Normal text size' },
            { key: 'large', label: 'A+', ariaLabel: 'Large text size' },
            { key: 'larger', label: 'A++', ariaLabel: 'Larger text size' }
        ].map((size) => ({
            ...size,
            pressed: size.key === this.textSize ? 'true' : 'false',
            className: size.key === this.textSize ? 'size size_active' : 'size'
        }));
    }

    handleSize(event) {
        this.textSize = event.currentTarget.dataset.size;
        window.dispatchEvent(new CustomEvent(TEXT_SIZE_EVENT, { detail: { size: this.textSize } }));
    }

    handleAction(event) {
        goTo(this, event.currentTarget.dataset.target);
    }
}
