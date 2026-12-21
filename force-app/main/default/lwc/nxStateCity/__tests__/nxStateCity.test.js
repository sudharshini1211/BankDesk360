import { createElement } from 'lwc';
import NxStateCity from 'c/nxStateCity';

const flush = () => Promise.resolve();
const box = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);

function build(props = {}) {
    const element = createElement('c-nx-state-city', { is: NxStateCity });
    Object.assign(element, props);
    document.body.appendChild(element);
    return element;
}

describe('c-nx-state-city', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
    });

    it('lists 36 states and disables the city until a state is chosen', () => {
        const element = build();
        expect(box(element, 'state').options.length).toBe(36);
        expect(box(element, 'city').disabled).toBe(true);
    });

    it('shows only the cities of the chosen state and reports the change', async () => {
        const element = build();
        const handler = jest.fn();
        element.addEventListener('placechange', handler);
        box(element, 'state').dispatchEvent(new CustomEvent('change', { detail: { value: 'Karnataka' } }));
        await flush();
        const cities = box(element, 'city').options.map((o) => o.value);
        expect(cities).toContain('Bengaluru');
        expect(cities).not.toContain('Chennai');
        box(element, 'city').dispatchEvent(new CustomEvent('change', { detail: { value: 'Mysuru' } }));
        expect(handler).toHaveBeenLastCalledWith(expect.objectContaining({ detail: { state: 'Karnataka', city: 'Mysuru' } }));
    });

    it('clears a city that belongs to another state', async () => {
        const element = build({ state: 'Karnataka', city: 'Bengaluru' });
        box(element, 'state').dispatchEvent(new CustomEvent('change', { detail: { value: 'Tamil Nadu' } }));
        await flush();
        expect(element.city).toBeNull();
    });

    it('blocks Next when required and incomplete', () => {
        const element = build({ required: true, state: 'Kerala' });
        expect(element.validate().isValid).toBe(false);
        element.city = 'Kochi';
        expect(element.validate().isValid).toBe(true);
        expect(build({ required: false }).validate().isValid).toBe(true);
    });
});
