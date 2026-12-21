import { createElement } from 'lwc';
import NexoraFlowHeader from 'c/nexoraFlowHeader';

const one = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);
const all = (el, id) => el.shadowRoot.querySelectorAll(`[data-id="${id}"]`);

function build(props) {
    const element = createElement('c-nexora-flow-header', { is: NexoraFlowHeader });
    Object.assign(element, props);
    document.body.appendChild(element);
    return element;
}

describe('c-nexora-flow-header', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('shows the title, subtitle and the step tracker', () => {
        const element = build({ eyebrow: 'New application', heading: 'Applicant details', subtitle: 'Enter once', steps: 'Applicant, Terms ,Documents,Done', currentStep: 2 });
        expect(one(element, 'title').textContent).toBe('Applicant details');
        expect(one(element, 'eyebrow').textContent).toBe('New application');
        expect(one(element, 'subtitle').textContent).toBe('Enter once');
        expect(one(element, 'count').textContent).toBe('Step 2 of 4');
        const steps = all(element, 'step');
        expect(steps).toHaveLength(4);
        expect(steps[0].className).toContain('nxf-step_done');
        expect(steps[1].className).toContain('nxf-step_current');
        expect(steps[1].getAttribute('aria-current')).toBe('step');
        expect(steps[2].className).toContain('nxf-step_todo');
        expect(steps[1].textContent).toContain('Terms');
    });

    it('works without steps', () => {
        const element = build({ heading: 'Retry KYC' });
        expect(one(element, 'count')).toBeNull();
        expect(all(element, 'step')).toHaveLength(0);
        expect(one(element, 'subtitle')).toBeNull();
    });

    it('caps the current step at the number of steps and defaults to step 1', () => {
        const element = build({ heading: 'x', steps: 'A,B', currentStep: 9 });
        expect(one(element, 'count').textContent).toBe('Step 2 of 2');
        const other = build({ heading: 'y', steps: 'A,B,C' });
        expect(one(other, 'count').textContent).toBe('Step 1 of 3');
    });
});
