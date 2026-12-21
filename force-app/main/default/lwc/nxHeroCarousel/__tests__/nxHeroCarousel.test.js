// nxHeroCarousel: auto-advance every 5 s right-to-left, seamless loop through the copy of slide 1,
// pause on hover/focus, arrow keys, dots, reduced motion, timer cleared on removal.
import { createElement } from 'lwc';
import NxHeroCarousel from 'c/nxHeroCarousel';

jest.mock('lightning/platformResourceLoader', () => ({ loadStyle: jest.fn(() => Promise.resolve()) }), { virtual: true });
jest.mock('lightning/navigation', () => {
    const Navigate = Symbol('Navigate');
    const Mixin = (Base) => class extends Base {
        [Navigate](reference) { Mixin.calls.push(reference); }
    };
    Mixin.Navigate = Navigate;
    Mixin.calls = [];
    return { NavigationMixin: Mixin };
}, { virtual: true });

const flush = () => Promise.resolve();

function create(props = {}) {
    const element = createElement('c-nx-hero-carousel', { is: NxHeroCarousel });
    Object.assign(element, props);
    document.body.appendChild(element);
    return element;
}
const activeDot = (element) => [...element.shadowRoot.querySelectorAll('.dot')].findIndex((d) => d.getAttribute('aria-current') === 'true');
const trackStyle = (element) => element.shadowRoot.querySelector('.track').getAttribute('style');
const endTransition = (element) => {
    const track = element.shadowRoot.querySelector('.track');
    track.dispatchEvent(new CustomEvent('transitionend'));
};

describe('c-nx-hero-carousel', () => {
    beforeEach(() => {
        jest.useFakeTimers();
        window.matchMedia = jest.fn(() => ({ matches: false }));
    });
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        jest.useRealTimers();
        delete window.matchMedia;
    });

    it('renders 4 slides plus a hidden copy of slide 1, and only slide 1 has an h1', () => {
        const element = create();
        const slides = element.shadowRoot.querySelectorAll('.slide');
        expect(slides.length).toBe(5);
        expect(slides[4].getAttribute('aria-hidden')).toBe('true');
        expect(element.shadowRoot.querySelectorAll('h1').length).toBe(1);
        expect(element.shadowRoot.querySelector('section').getAttribute('aria-roledescription')).toBe('carousel');
        expect(element.shadowRoot.querySelector('img').src).toContain('hero-1.jpg');
    });

    it('moves one slide to the left every 5 seconds', async () => {
        const element = create();
        jest.advanceTimersByTime(5000);
        await flush();
        expect(activeDot(element)).toBe(1);
        expect(trackStyle(element)).toContain('translateX(-100%)');
        expect(trackStyle(element)).toContain('ease-in-out');
    });

    it('loops from slide 4 onto the copy and then jumps back to slide 1 without animation', async () => {
        const element = create();
        // four ticks of 5 seconds, one after another
        jest.advanceTimersByTime(5000);
        await flush();
        jest.advanceTimersByTime(5000);
        await flush();
        jest.advanceTimersByTime(5000);
        await flush();
        jest.advanceTimersByTime(5000);
        await flush();
        expect(trackStyle(element)).toContain('translateX(-400%)'); // the copy of slide 1
        expect(activeDot(element)).toBe(0);
        endTransition(element);
        await flush();
        expect(trackStyle(element)).toContain('translateX(-0%)');
        expect(trackStyle(element)).toContain('transition: none');
    });

    it('pauses on hover and on keyboard focus', async () => {
        const element = create();
        const section = element.shadowRoot.querySelector('section');
        section.dispatchEvent(new CustomEvent('mouseenter'));
        jest.advanceTimersByTime(15000);
        await flush();
        expect(activeDot(element)).toBe(0);

        section.dispatchEvent(new CustomEvent('mouseleave'));
        section.dispatchEvent(new CustomEvent('focusin'));
        jest.advanceTimersByTime(5000);
        await flush();
        expect(activeDot(element)).toBe(0);

        section.dispatchEvent(new CustomEvent('focusout'));
        jest.advanceTimersByTime(5000);
        await flush();
        expect(activeDot(element)).toBe(1);
    });

    it('supports next / previous buttons, arrow keys and dots', async () => {
        const element = create();
        const [previous, next] = element.shadowRoot.querySelectorAll('.arrow');
        next.click();
        await flush();
        expect(activeDot(element)).toBe(1);

        previous.click();
        await flush();
        expect(activeDot(element)).toBe(0);

        // previous from slide 1: jump to the copy, then animate onto slide 4 (two renders)
        previous.click();
        await flush();
        await flush();
        expect(activeDot(element)).toBe(3);
        expect(trackStyle(element)).toContain('translateX(-300%)');

        const section = element.shadowRoot.querySelector('section');
        section.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight' }));
        await flush();
        expect(trackStyle(element)).toContain('translateX(-400%)');
        // next while still on the copy: jump to slide 1, then move to slide 2
        section.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight' }));
        await flush();
        await flush();
        expect(activeDot(element)).toBe(1);
        section.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft' }));
        await flush();
        expect(activeDot(element)).toBe(0);

        element.shadowRoot.querySelectorAll('.dot')[2].click();
        await flush();
        expect(activeDot(element)).toBe(2);
    });

    it('does not auto-play or animate when reduced motion is requested', async () => {
        window.matchMedia = jest.fn(() => ({ matches: true }));
        const element = create();
        jest.advanceTimersByTime(20000);
        await flush();
        expect(activeDot(element)).toBe(0);
        const [previous, next] = element.shadowRoot.querySelectorAll('.arrow');
        previous.click();
        await flush();
        expect(activeDot(element)).toBe(3);
        expect(trackStyle(element)).toContain('transition: none');
        next.click();
        await flush();
        expect(activeDot(element)).toBe(0);
        expect(element.shadowRoot.querySelector('.track').getAttribute('aria-live')).toBe('polite');
    });

    it('clears the timer when removed and navigates from slide buttons', async () => {
        const clearSpy = jest.spyOn(window, 'clearInterval');
        const element = create();
        const { NavigationMixin } = require('lightning/navigation');
        element.shadowRoot.querySelector('button[data-action="apply"]').click();
        expect(NavigationMixin.calls[0].attributes.name).toBe('Open_an_Account__c');
        document.body.removeChild(element);
        expect(clearSpy).toHaveBeenCalled();
    });
});
