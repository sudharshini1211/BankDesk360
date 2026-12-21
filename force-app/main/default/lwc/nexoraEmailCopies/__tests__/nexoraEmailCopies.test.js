// nexoraEmailCopies: list with sent / not-sent pills, empty state, error, click opens the email copy
import { createElement } from 'lwc';
import NexoraEmailCopies from 'c/nexoraEmailCopies';
import getEmails from '@salesforce/apex/EmailCopyController.getEmails';
import { mockNavigate } from 'lightning/navigation';

jest.mock('lightning/navigation', () => {
    const Navigate = Symbol('Navigate');
    const navigate = jest.fn();
    const NavigationMixin = (Base) => class extends Base {
        [Navigate](pageRef) {
            navigate(pageRef);
        }
    };
    NavigationMixin.Navigate = Navigate;
    return { NavigationMixin, mockNavigate: navigate };
}, { virtual: true });

jest.mock('@salesforce/apex/EmailCopyController.getEmails', () => {
    const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
    return { default: createApexTestWireAdapter(jest.fn()) };
}, { virtual: true });

const EMAILS = [
    { id: '02sXX0000000001', subject: 'Your Nexora Bank account is approved', toAddress: 'priya.sharma@nexorabank.example', sentOn: '2026-12-14T05:00:00.000Z', sent: true },
    { id: '02sXX0000000002', subject: 'We received your application', toAddress: 'priya.sharma@nexorabank.example', sentOn: '2026-12-13T05:00:00.000Z', sent: false }
];
const flush = () => Promise.resolve();

function create() {
    const element = createElement('c-nexora-email-copies', { is: NexoraEmailCopies });
    element.recordId = '13XXX0000000001';
    document.body.appendChild(element);
    return element;
}
const root = (element) => element.shadowRoot;

describe('c-nexora-email-copies', () => {
    afterEach(() => {
        while (document.body.firstChild) { document.body.removeChild(document.body.firstChild); }
        jest.clearAllMocks();
    });

    it('lists the emails with their status and count', async () => {
        const element = create();
        getEmails.emit(EMAILS);
        await flush();
        const rows = root(element).querySelectorAll('.nxe-row');
        expect(rows.length).toBe(2);
        expect(rows[0].textContent).toContain('Your Nexora Bank account is approved');
        expect(rows[0].querySelector('.nxe-pill_sent').textContent).toBe('Sent');
        expect(rows[1].querySelector('.nxe-pill_draft').textContent).toBe('Not sent');
        expect(root(element).querySelector('.nxe-count').textContent).toBe('2');
    });

    it('opens the email copy when a row is clicked', async () => {
        const element = create();
        getEmails.emit(EMAILS);
        await flush();
        root(element).querySelector('.nxe-row').click();
        expect(mockNavigate).toHaveBeenCalledWith({
            type: 'standard__recordPage',
            attributes: { recordId: '02sXX0000000001', actionName: 'view' }
        });
    });

    it('shows the empty state and the error message', async () => {
        const element = create();
        getEmails.emit([]);
        await flush();
        expect(root(element).querySelector('.nxe-note').textContent).toBe('No emails yet.');

        getEmails.error();
        await flush();
        expect(root(element).querySelector('.nxe-note').textContent).toBe('The emails could not be loaded.');
        expect(root(element).querySelectorAll('.nxe-row').length).toBe(0);
    });
});
