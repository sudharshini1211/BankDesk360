// nxIdleTimeout - logs the customer out of Nexora Net Banking after 3 minutes without any activity
// (user decision, 10 Dec: "idle for 3 minutes it should auto logout, like real banks").
//
// How it works (simple on purpose):
//   1. Every click, key press, touch or scroll saves "last activity time" in localStorage.
//      localStorage is shared by all tabs of the same site, so working in one tab keeps the other tabs alive too.
//   2. A timer checks once a second how long the customer has been idle.
//   3. After 2 min 30 s a warning box counts down the last 30 seconds: "Stay logged in" or "Log out now".
//      While the box is open, moving the mouse does NOT cancel it - the customer must press a button (as real banks do).
//   4. At 3 minutes we remember the reason in sessionStorage (the login page shows "you were logged out...")
//      and log out with lightning/navigation.
// Salesforce's own session timeout (profile / org setting) stays as the server-side backstop.
import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { goTo } from 'c/nxBrand';
import { clearChatIdentity } from 'c/nexoraChatIdentity';

export const LAST_ACTIVITY_KEY = 'nexoraLastActivity';
export const LOGOUT_REASON_KEY = 'nexoraLogoutReason';
const ACTIVITY_EVENTS = ['click', 'keydown', 'touchstart', 'scroll', 'mousemove'];
const SAVE_EVERY_MS = 5000; // mousemove fires a lot: save at most every 5 seconds

export default class NxIdleTimeout extends NavigationMixin(LightningElement) {
    /** Idle time before logout, in seconds (3 minutes). */
    @api idleSeconds = 180;
    /** How long the warning counts down before logout, in seconds. */
    @api warningSeconds = 30;

    showWarning = false;
    secondsLeft = 0;
    lastSaved = 0;
    loggingOut = false;

    // one bound function so the listeners can be removed again
    activityListener = () => this.recordActivity(false);

    connectedCallback() {
        this.recordActivity(true);
        ACTIVITY_EVENTS.forEach((name) => window.addEventListener(name, this.activityListener, { passive: true }));
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.timer = setInterval(() => this.checkIdle(), 1000);
    }

    disconnectedCallback() {
        ACTIVITY_EVENTS.forEach((name) => window.removeEventListener(name, this.activityListener));
        clearInterval(this.timer);
    }

    /** Save "now" as the last activity time. force = true saves even if we saved a moment ago. */
    recordActivity(force) {
        if (this.showWarning && !force) {
            return; // the warning needs a real button press
        }
        const now = Date.now();
        if (!force && now - this.lastSaved < SAVE_EVERY_MS) {
            return;
        }
        this.lastSaved = now;
        writeStorage(window.localStorage, LAST_ACTIVITY_KEY, String(now));
    }

    /** Last activity in any tab (falls back to this tab's own value when storage is blocked). */
    lastActivity() {
        const saved = Number(readStorage(window.localStorage, LAST_ACTIVITY_KEY));
        return Math.max(saved || 0, this.lastSaved);
    }

    checkIdle() {
        if (this.loggingOut) {
            return;
        }
        const idleSeconds = Math.floor((Date.now() - this.lastActivity()) / 1000);
        if (idleSeconds >= this.idleSeconds) {
            this.logout('idle');
            return;
        }
        const warnFrom = this.idleSeconds - this.warningSeconds;
        if (idleSeconds >= warnFrom) {
            this.secondsLeft = this.idleSeconds - idleSeconds;
            if (!this.showWarning) {
                this.showWarning = true;
                this.focusStayButton();
            }
        } else if (this.showWarning) {
            // the customer was active in another tab: close the warning here too
            this.showWarning = false;
        }
    }

    focusStayButton() {
        // staging the focus: move keyboard focus into the dialog once it is drawn
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        setTimeout(() => {
            const button = this.template.querySelector('[data-id="stay"]');
            if (button) {
                button.focus();
            }
        }, 0);
    }

    handleStay() {
        this.showWarning = false;
        this.recordActivity(true);
    }

    handleLogoutNow() {
        this.logout('manual');
    }

    logout(reason) {
        this.loggingOut = true;
        this.showWarning = false;
        clearInterval(this.timer);
        if (reason === 'idle') {
            writeStorage(window.sessionStorage, LOGOUT_REASON_KEY, 'idle');
        }
        clearChatIdentity(); // end the verified chat on this browser too
        goTo(this, 'logout');
    }

    get countdownText() {
        return this.secondsLeft === 1 ? '1 second' : this.secondsLeft + ' seconds';
    }
}

/** Storage can be blocked (private mode): never let that break the page. */
function readStorage(storage, key) {
    try {
        return storage.getItem(key);
    } catch {
        return null;
    }
}

function writeStorage(storage, key, value) {
    try {
        storage.setItem(key, value);
    } catch {
        // ignore: this tab still keeps its own timer
    }
}
