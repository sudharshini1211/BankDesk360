import { createElement } from 'lwc';
import NxGreetingAvatar from 'c/nxGreetingAvatar';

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

function make(props) {
    const element = createElement('c-nx-greeting-avatar', { is: NxGreetingAvatar });
    Object.assign(element, props);
    document.body.appendChild(element);
    return element;
}

describe('c-nx-greeting-avatar', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        delete window.embeddedservice_bootstrap;
    });

    it('picks the avatar from gender', () => {
        expect(make({ gender: 'Female' }).shadowRoot.querySelector('img').src).toContain('avatar-female.svg');
        expect(make({ gender: 'Male' }).shadowRoot.querySelector('img').alt).toBe('Customer avatar (male)');
        expect(make({ gender: 'Prefer not to say' }).shadowRoot.querySelector('img').src).toContain('avatar-neutral.svg');
        expect(make({}).shadowRoot.querySelector('img').src).toContain('avatar-neutral.svg');
    });

    it('greets by time of day with the first name and last login', () => {
        const morning = make({ firstName: 'Priya', hourOverride: 9, lastLogin: '2026-12-08T13:12:00Z' });
        expect(morning.shadowRoot.querySelector('.hello').textContent).toBe('Good morning,');
        expect(morning.shadowRoot.querySelector('h1').textContent).toBe('Priya');
        expect(morning.shadowRoot.querySelector('.login').textContent).toContain('Last login:');
        expect(make({ hourOverride: 14 }).shadowRoot.querySelector('.hello').textContent).toBe('Good afternoon,');
        const evening = make({ hourOverride: 20 });
        expect(evening.shadowRoot.querySelector('.hello').textContent).toBe('Good evening,');
        expect(evening.shadowRoot.querySelector('h1').textContent).toBe('Welcome');
        expect(evening.shadowRoot.querySelector('.login').textContent).toBe('Welcome to Nexora Net Banking');
        expect(['Good morning,', 'Good afternoon,', 'Good evening,']).toContain(make({}).shadowRoot.querySelector('.hello').textContent);
    });
});
