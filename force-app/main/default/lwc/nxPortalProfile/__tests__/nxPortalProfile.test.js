import { createElement } from 'lwc';
import NxPortalProfile from 'c/nxPortalProfile';
import { NavigationMixin } from 'lightning/navigation';
import setMyOptIn from '@salesforce/apex/WhatsAppService.setMyOptIn';

jest.mock('@salesforce/apex/WhatsAppService.setMyOptIn', () => ({ default: jest.fn() }), { virtual: true });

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

describe('c-nx-portal-profile', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
    });

    it('shows a loading note without a profile', () => {
        const element = createElement('c-nx-portal-profile', { is: NxPortalProfile });
        document.body.appendChild(element);
        expect(element.shadowRoot.querySelector('[data-id="details"]')).toBeNull();
        expect(element.shadowRoot.querySelector('.note').textContent).toContain('Loading');
    });

    it('shows the details and opens the address-change request', async () => {
        const element = createElement('c-nx-portal-profile', { is: NxPortalProfile });
        element.profile = { fullName: 'Priya Sharma', email: 'priya.customer@nexorabank.example', phone: '9000000001',
            street: '12 MG Road', city: 'Bengaluru', postalCode: '560001', customerSince: '2026-12-01', whatsAppOptIn: true };
        document.body.appendChild(element);
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('[data-id="address"]').textContent).toBe('12 MG Road, Bengaluru, 560001');
        expect(element.shadowRoot.textContent).toContain('Yes - updates on WhatsApp');
        element.shadowRoot.querySelector('[data-id="change"]').click();
        expect(NavigationMixin.calls[0]).toEqual({ type: 'comm__namedPage', attributes: { name: 'Portal_Requests__c' }, state: { request: 'Address_Change' } });
    });

    it('says "Not on file" when there is no address', async () => {
        const element = createElement('c-nx-portal-profile', { is: NxPortalProfile });
        element.profile = { fullName: 'Rahul Verma', whatsAppOptIn: false };
        document.body.appendChild(element);
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('[data-id="address"]').textContent).toBe('Not on file');
        expect(element.shadowRoot.textContent).toContain('No');
    });

    it('saves the WhatsApp switch', async () => {
        setMyOptIn.mockResolvedValue(true);
        const element = createElement('c-nx-portal-profile', { is: NxPortalProfile });
        element.profile = { fullName: 'Rahul Verma', whatsAppOptIn: false };
        document.body.appendChild(element);
        await Promise.resolve();
        const toggle = element.shadowRoot.querySelector('[data-id="wa-toggle"]');
        expect(toggle.checked).toBe(false);
        toggle.checked = true;
        toggle.dispatchEvent(new CustomEvent('change'));
        await Promise.resolve();
        await Promise.resolve();
        expect(setMyOptIn).toHaveBeenCalledWith({ optIn: true });
        expect(element.shadowRoot.querySelector('[data-id="whatsapp"]').textContent).toBe('Yes - updates on WhatsApp');
        expect(element.shadowRoot.querySelector('[data-id="wa-msg"]').textContent).toContain('WhatsApp');
    });

    it('puts the switch back when the save fails', async () => {
        setMyOptIn.mockRejectedValue(new Error('no access'));
        const element = createElement('c-nx-portal-profile', { is: NxPortalProfile });
        element.profile = { fullName: 'Rahul Verma', whatsAppOptIn: true };
        document.body.appendChild(element);
        await Promise.resolve();
        const toggle = element.shadowRoot.querySelector('[data-id="wa-toggle"]');
        toggle.checked = false;
        toggle.dispatchEvent(new CustomEvent('change'));
        await Promise.resolve();
        await Promise.resolve();
        expect(element.shadowRoot.querySelector('[data-id="whatsapp"]').textContent).toBe('Yes - updates on WhatsApp');
        expect(element.shadowRoot.querySelector('[data-id="wa-msg"]').textContent).toContain('could not save');
    });
});
