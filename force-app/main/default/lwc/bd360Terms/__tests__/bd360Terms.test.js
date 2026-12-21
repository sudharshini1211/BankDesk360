// Jest tests for bd360Terms (Phase 5B). Run with: npm run test:unit
import { createElement } from 'lwc';
import Bd360Terms from 'c/bd360Terms';
import getCurrentTerms from '@salesforce/apex/TermsService.getCurrentTerms';

// Replace the Apex wire with a test wire we can push data into
jest.mock(
    '@salesforce/apex/TermsService.getCurrentTerms',
    () => {
        const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
        return { default: createApexTestWireAdapter(jest.fn()) };
    },
    { virtual: true }
);

const SAMPLE = { version: '1.0', effectiveDate: '2026-12-02', text: '1. Account opening\n1.1 You must be at least 18.' };

function render(props) {
    const element = createElement('c-bd360-terms', { is: Bd360Terms });
    Object.assign(element, props);
    document.body.appendChild(element);
    return element;
}

const one = (element, id) => element.shadowRoot.querySelector(`[data-id="${id}"]`);

describe('c-bd360-terms', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('shows the version line and the text in a scroll box', async () => {
        const element = render({ scrollable: true });
        getCurrentTerms.emit(SAMPLE);
        await Promise.resolve();
        expect(one(element, 'version').textContent).toBe('Version 1.0 – effective 2026-12-02');
        expect(one(element, 'text').textContent).toContain('at least 18');
        expect(one(element, 'text').className).toContain('terms-scroll');
    });

    it('shows the full text without a scroll box on a page', async () => {
        const element = render({});
        getCurrentTerms.emit(SAMPLE);
        await Promise.resolve();
        expect(one(element, 'text').className).toBe('terms-text');
        expect(one(element, 'wrap').className).toBe('nx-wrap terms-page');
    });

    it('adds no page margins inside a flow scroll box', async () => {
        const element = render({ scrollable: true });
        getCurrentTerms.emit(SAMPLE);
        await Promise.resolve();
        expect(one(element, 'wrap').className).toBe('');
    });

    it('shows an error when the terms cannot be loaded', async () => {
        const element = render({});
        getCurrentTerms.error({ message: 'No current Terms and Conditions version is set up.' });
        await Promise.resolve();
        expect(one(element, 'error')).not.toBeNull();
        expect(one(element, 'text')).toBeNull();
    });
});
