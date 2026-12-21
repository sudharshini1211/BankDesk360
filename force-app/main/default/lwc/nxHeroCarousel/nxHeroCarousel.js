// nxHeroCarousel - the 4-slide hero on the Home page (DESIGN-SPEC 2.3).
//
// How the seamless right-to-left loop works (no JS animation library, only a CSS transition):
//   The track holds 5 slides: slide 1, 2, 3, 4 and a COPY of slide 1 at the end.
//   "Next" moves the track one slide to the left (translateX -100%, -200% ...).
//   When we arrive on the copy (position 4) it looks exactly like slide 1, so after the
//   transition ends we jump back to position 0 WITHOUT animation. The visitor never sees the jump,
//   and the movement is always right → left.
//
// Rules: auto-advance every 5 s, 0.7 s ease-in-out slide, pause on hover and on keyboard focus,
// arrow keys work, no auto-play and no slide animation when the visitor prefers reduced motion,
// the timer is cleared when the component is removed.
import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { loadBrand, imageUrl, pageRef, openChat, prefersReducedMotion } from 'c/nxBrand';

const SLIDE_COUNT = 4;

// Copy from docs/design/1-Home.dc.html. "action" = where each button goes (page key or "chat").
const SLIDES = [
    {
        key: 's1', label: 'ZERO-PAPER SAVINGS ACCOUNT', tone: 'warning',
        title: 'Banking that keeps up with you.',
        text: 'Open a savings account online with instant KYC, get your debit card and handle every service request from one portal.',
        primary: { label: 'Open an Account →', action: 'apply' },
        secondary: { label: 'Login to Net Banking', action: 'login' },
        image: 'hero-1.jpg', alt: 'Woman relaxing in an armchair using the Nexora app'
    },
    {
        key: 's2', label: 'DEBIT CARD SAFETY', tone: 'danger',
        title: 'Lost your card? Block it in seconds.',
        text: 'Verify with an OTP on your registered mobile and we raise a replacement card for you.',
        primary: { label: 'Block my card →', action: 'login' },
        secondary: { label: 'Card services', action: 'login' },
        image: 'hero-2.jpg', alt: 'Woman at a café blocking her card on her phone'
    },
    {
        key: 's3', label: 'SERVICE REQUESTS', tone: 'info',
        title: 'Always know where your request is.',
        text: 'Fee dispute, address change or statement – see the status and due time of every request in your portal.',
        primary: { label: 'Track my request →', action: 'login' },
        secondary: { label: 'All services', action: 'login' },
        image: 'hero-3.jpg', alt: 'Family on a sofa checking a request on a phone'
    },
    {
        key: 's4', label: 'NEXORA ASSIST · 24 × 7', tone: 'success',
        title: 'Just ask. Nexora Assist is here.',
        text: 'Ask “where is my request?” or raise a new one in chat on our site or on WhatsApp.',
        primary: { label: 'Chat now →', action: 'chat' },
        secondary: { label: 'WhatsApp us', action: 'chat' },
        image: 'hero-4.jpg', alt: 'Young man on a train chatting with Nexora Assist'
    }
];

export default class NxHeroCarousel extends NavigationMixin(LightningElement) {
    /** Seconds between slides (Experience Builder property). */
    @api intervalSeconds = 5;

    position = 0;          // 0..4 (4 = the copy of slide 1)
    animate = true;        // false while we jump back from the copy to slide 1
    pausedByHover = false;
    pausedByFocus = false;
    reducedMotion = false;
    timerId;
    pendingTarget;         // set while a jump-then-move is waiting for the next render

    connectedCallback() {
        loadBrand(this);
        this.reducedMotion = prefersReducedMotion();
        this.animate = !this.reducedMotion; // reduced motion: slides change without the slide animation
        this.startTimer();
    }

    disconnectedCallback() {
        this.stopTimer();
    }

    // ---------- timer

    startTimer() {
        this.stopTimer();
        if (this.reducedMotion) {
            return; // no auto-play for visitors who asked for less motion
        }
        const delay = Math.max(Number(this.intervalSeconds) || 5, 2) * 1000;
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.timerId = setInterval(() => {
            if (!this.isPaused) {
                this.next();
            }
        }, delay);
    }

    stopTimer() {
        if (this.timerId) {
            clearInterval(this.timerId);
            this.timerId = undefined;
        }
    }

    get isPaused() {
        return this.pausedByHover || this.pausedByFocus;
    }

    // ---------- moving

    /** One slide to the left (always right → left, also from slide 4 to slide 1). */
    next() {
        if (this.reducedMotion) {
            this.position = (this.activeIndex + 1) % SLIDE_COUNT; // no animation: just show the next slide
            return;
        }
        if (this.position >= SLIDE_COUNT) {
            this.jumpThenMove(0, 1); // we are still on the copy: jump to the real slide 1 first
            return;
        }
        this.animate = true;
        this.position += 1;
    }

    /** One slide back. From slide 1 we jump to the copy at the end, then move onto slide 4. */
    previous() {
        if (this.reducedMotion) {
            this.position = (this.activeIndex + SLIDE_COUNT - 1) % SLIDE_COUNT;
            return;
        }
        if (this.position <= 0) {
            this.jumpThenMove(SLIDE_COUNT, SLIDE_COUNT - 1);
            return;
        }
        this.animate = true;
        this.position -= 1;
    }

    goTo(index) {
        this.animate = !this.reducedMotion;
        this.position = index;
    }

    /**
     * Two steps in two renders: (1) jump without animation, (2) animate to the target.
     * Step 2 runs in renderedCallback, after the browser has drawn step 1.
     */
    jumpThenMove(jumpIndex, targetIndex) {
        this.animate = false;
        this.position = jumpIndex;
        this.pendingTarget = targetIndex;
    }

    renderedCallback() {
        if (this.pendingTarget === undefined) {
            return;
        }
        this.forceReflow(); // makes the browser apply the jump before the animated move starts
        const target = this.pendingTarget;
        this.pendingTarget = undefined;
        this.animate = true;
        this.position = target;
    }

    /** Reading the size of the track makes the browser apply the styles set so far. */
    forceReflow() {
        const track = this.template.querySelector('.track');
        return track ? track.offsetWidth : 0;
    }

    /** After the slide animation: if we are on the copy of slide 1, jump back to the real slide 1. */
    handleTransitionEnd(event) {
        if (event.target !== event.currentTarget) {
            return; // a transition inside a slide (button hover), not the track
        }
        if (this.position >= SLIDE_COUNT) {
            this.animate = false;
            this.position = 0;
        }
    }

    // ---------- what the template shows

    get activeIndex() {
        return this.position % SLIDE_COUNT;
    }

    get trackStyle() {
        const transition = this.animate ? 'transform var(--nx-slide, 700ms) ease-in-out' : 'none';
        return `transform: translateX(-${this.position * 100}%); transition: ${transition};`;
    }

    /** 4 real slides + the copy of slide 1 (hidden from screen readers and from the keyboard). */
    get slides() {
        const list = SLIDES.map((slide, index) => this.toView(slide, index, false));
        list.push(this.toView(SLIDES[0], 0, true));
        return list;
    }

    toView(slide, index, isCopy) {
        const isActive = !isCopy && index === this.activeIndex && this.position < SLIDE_COUNT;
        return {
            ...slide,
            viewKey: isCopy ? 'copy' : slide.key,
            isFirst: index === 0 && !isCopy,      // only slide 1 uses <h1>
            isCopy,
            imageUrl: imageUrl(slide.image),
            alt: isCopy ? '' : slide.alt,
            pillClass: 'nx-pill nx-pill_' + slide.tone,
            ariaLabel: (index + 1) + ' of ' + SLIDE_COUNT,
            ariaHidden: isActive ? 'false' : 'true',
            tabIndex: isActive ? '0' : '-1'
        };
    }

    get dots() {
        return SLIDES.map((slide, index) => ({
            key: slide.key,
            label: 'Go to slide ' + (index + 1),
            current: index === this.activeIndex ? 'true' : 'false',
            className: index === this.activeIndex ? 'dot dot_active' : 'dot',
            index
        }));
    }

    /** Screen readers announce slide changes only when the carousel is not moving by itself. */
    get liveMode() {
        return this.isPaused || this.reducedMotion ? 'polite' : 'off';
    }

    // ---------- events

    handleNext() {
        this.next();
    }

    handlePrevious() {
        this.previous();
    }

    handleDot(event) {
        this.goTo(Number(event.currentTarget.dataset.index));
    }

    handleMouseEnter() {
        this.pausedByHover = true;
    }

    handleMouseLeave() {
        this.pausedByHover = false;
    }

    handleFocusIn() {
        this.pausedByFocus = true;
    }

    handleFocusOut(event) {
        // still paused if focus only moved to another element inside the carousel
        const section = this.template.querySelector('section');
        this.pausedByFocus = Boolean(section && event.relatedTarget && section.contains(event.relatedTarget));
    }

    handleKeyDown(event) {
        if (event.key === 'ArrowRight') {
            event.preventDefault();
            this.next();
        } else if (event.key === 'ArrowLeft') {
            event.preventDefault();
            this.previous();
        }
    }

    handleAction(event) {
        const action = event.currentTarget.dataset.action;
        if (action === 'chat') {
            openChat();
            return;
        }
        this[NavigationMixin.Navigate](pageRef(action));
    }
}
