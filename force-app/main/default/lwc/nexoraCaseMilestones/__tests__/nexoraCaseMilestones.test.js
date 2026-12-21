import { createElement } from 'lwc';
import NexoraCaseMilestones, { formatDuration } from 'c/nexoraCaseMilestones';
import { getRelatedListRecords } from 'lightning/uiRelatedListApi';

jest.mock('@salesforce/apex', () => ({ refreshApex: jest.fn(() => Promise.resolve()) }), { virtual: true });

const one = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);
const all = (el, id) => el.shadowRoot.querySelectorAll(`[data-id="${id}"]`);
const flush = () => Promise.resolve();

const NOW = Date.parse('2026-12-03T10:00:00Z');
const iso = (minutesFromNow) => new Date(NOW + minutesFromNow * 60000).toISOString();

// One CaseMilestone row as the UI API returns it
function milestone(id, start, target, extra = {}) {
    return {
        fields: {
            Id: { value: id },
            StartDate: { value: start },
            TargetDate: { value: target },
            CompletionDate: { value: extra.completion || null },
            IsCompleted: { value: extra.completed === true },
            IsViolated: { value: extra.violated === true },
            MilestoneType: extra.noType ? { value: null } : { value: { fields: { Name: { value: extra.name || 'BD360_Resolution' } } } }
        }
    };
}

function build() {
    const element = createElement('c-nexora-case-milestones', { is: NexoraCaseMilestones });
    element.recordId = '500000000000001';
    document.body.appendChild(element);
    return element;
}

describe('c-nexora-case-milestones', () => {
    beforeEach(() => {
        jest.useFakeTimers();
        jest.setSystemTime(NOW);
    });
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.useRealTimers();
    });

    it('formats durations', () => {
        expect(formatDuration(65 * 1000)).toBe('1m 05s');
        expect(formatDuration(62 * 60000)).toBe('1h 02m');
        expect(formatDuration(26 * 3600000)).toBe('1d 2h');
        expect(formatDuration(-5)).toBe('0m 00s');
    });

    it('shows a skeleton, then an on-track countdown that ticks', async () => {
        const element = build();
        expect(element.shadowRoot.querySelector('.nxm-skel')).not.toBeNull();
        getRelatedListRecords.emit({ records: [milestone('1', iso(-10), iso(30))] });
        await flush();
        expect(one(element, 'countdown').textContent).toBe('30m 00s left');
        expect(all(element, 'milestone')[0].className).toContain('nxm-item_ok');
        expect(all(element, 'milestone')[0].textContent).toContain('Resolution');
        expect(one(element, 'summary').textContent).toBe('On track');
        jest.advanceTimersByTime(5000);
        await flush();
        expect(one(element, 'countdown').textContent).toBe('29m 55s left');
    });

    it('marks due soon, overdue and the worst state wins', async () => {
        const element = build();
        getRelatedListRecords.emit({ records: [
            milestone('1', iso(-90), iso(10), { name: 'BD360_First_Response' }),
            milestone('2', iso(-80), iso(-62), { violated: true })
        ] });
        await flush();
        const items = all(element, 'milestone');
        expect(items[0].className).toContain('nxm-item_warning');
        expect(items[0].textContent).toContain('First Response');
        expect(items[1].className).toContain('nxm-item_overdue');
        expect(all(element, 'countdown')[1].textContent).toBe('Overdue by 1h 02m');
        expect(one(element, 'summary').textContent).toBe('SLA breached');
    });

    it('shows completed, completed late and no-target milestones', async () => {
        const element = build();
        getRelatedListRecords.emit({ records: [
            milestone('1', iso(-60), iso(-30), { completed: true, completion: iso(-40) }),
            milestone('2', iso(-60), iso(-30), { completed: true, completion: iso(-10) })
        ] });
        await flush();
        expect(all(element, 'countdown')[0].textContent).toBe('Completed');
        expect(all(element, 'countdown')[1].textContent).toBe('Completed late');
        expect(one(element, 'summary').textContent).toBe('All done');

        getRelatedListRecords.emit({ records: [milestone('3', null, null, { noType: true }), milestone('4', iso(-30), iso(5))] });
        await flush();
        expect(all(element, 'countdown')[0].textContent).toBe('No target time');
        expect(all(element, 'milestone')[0].textContent).toContain('Milestone');
        expect(one(element, 'summary').textContent).toBe('Due soon');
    });

    it('shows an empty message, refreshes and shows errors', async () => {
        const element = build();
        getRelatedListRecords.emit({ records: [] });
        await flush();
        expect(one(element, 'empty')).not.toBeNull();
        expect(one(element, 'summary')).toBeNull();
        one(element, 'refresh').click();
        getRelatedListRecords.error();
        await flush();
        expect(one(element, 'error')).not.toBeNull();
    });
});
