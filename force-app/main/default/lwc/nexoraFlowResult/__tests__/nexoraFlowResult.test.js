import { createElement } from 'lwc';
import NexoraFlowResult from 'c/nexoraFlowResult';

const one = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);
const all = (el, id) => el.shadowRoot.querySelectorAll(`[data-id="${id}"]`);

function build(props) {
    const element = createElement('c-nexora-flow-result', { is: NexoraFlowResult });
    Object.assign(element, props);
    document.body.appendChild(element);
    return element;
}

describe('c-nexora-flow-result', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('shows a success result with reference, rows and next steps', () => {
        const element = build({
            variant: 'Success', heading: 'Application submitted', message: 'KYC runs now.',
            reference: 'AF-0012', label1: 'Customer', value1: 'Asha Rao', label2: 'Empty', value2: '', label3: 'Product', value3: 'Savings',
            nextSteps: 'Wait for approval.'
        });
        expect(one(element, 'title').textContent).toBe('Application submitted');
        expect(one(element, 'message').textContent).toBe('KYC runs now.');
        expect(one(element, 'reference').textContent).toContain('AF-0012');
        const rows = all(element, 'row');
        expect(rows).toHaveLength(2);
        expect(rows[1].textContent).toContain('Savings');
        expect(one(element, 'next').textContent).toContain('Wait for approval.');
        expect(element.shadowRoot.querySelector('section').className).toContain('nxr-card_success');
        expect(element.shadowRoot.textContent).toContain('Success');
    });

    it.each([
        ['warning', 'nxr-card_warning'],
        ['error', 'nxr-card_error'],
        ['neutral', 'nxr-card_neutral'],
        ['info', 'nxr-card_info'],
        ['something-else', 'nxr-card_info']
    ])('variant %s uses %s', (variant, css) => {
        const element = build({ variant, heading: 'x' });
        expect(element.shadowRoot.querySelector('section').className).toContain(css);
        expect(element.shadowRoot.querySelectorAll('path')).toHaveLength(1);
        expect(one(element, 'reference')).toBeNull();
        expect(one(element, 'next')).toBeNull();
        expect(one(element, 'message')).toBeNull();
    });
});
