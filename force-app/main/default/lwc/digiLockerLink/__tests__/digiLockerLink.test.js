// Jest tests for digiLockerLink (KYC via DigiLocker). Run with: npm run test:unit
import { createElement } from 'lwc';
import DigiLockerLink from 'c/digiLockerLink';

function render(values) {
    const element = createElement('c-digi-locker-link', { is: DigiLockerLink });
    Object.assign(element, values);
    document.body.appendChild(element);
    return element;
}

const one = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);
const flush = () => Promise.resolve().then(() => Promise.resolve());

describe('c-digi-locker-link', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        delete navigator.clipboard;
    });

    it('shows the link, the open button and how long it is valid', () => {
        const element = render({ url: 'https://digilocker.example.com/x', linkValidMinutes: 10, applicationName: 'AF-1' });
        expect(one(element, 'open').getAttribute('href')).toBe('https://digilocker.example.com/x');
        expect(one(element, 'open').getAttribute('target')).toBe('_blank');
        expect(element.shadowRoot.textContent).toContain('10 minutes');
        expect(element.shadowRoot.textContent).toContain('AF-1');
    });

    it('copies the link to the clipboard', async () => {
        navigator.clipboard = { writeText: jest.fn().mockResolvedValue(undefined) };
        const element = render({ url: 'https://digilocker.example.com/x' });
        one(element, 'copy').click();
        await flush();
        expect(navigator.clipboard.writeText).toHaveBeenCalledWith('https://digilocker.example.com/x');
        expect(one(element, 'copied')).not.toBeNull();
    });

    it('asks the user to copy by hand when the clipboard is blocked', async () => {
        navigator.clipboard = { writeText: jest.fn().mockRejectedValue(new Error('blocked')) };
        const element = render({ url: 'https://digilocker.example.com/x' });
        one(element, 'copy').click();
        await flush();
        expect(one(element, 'copy-failed')).not.toBeNull();
    });

    it('shows an empty message without a link', () => {
        const element = render({});
        expect(one(element, 'empty')).not.toBeNull();
        expect(element.shadowRoot.textContent).not.toContain('minutes');
    });
});
