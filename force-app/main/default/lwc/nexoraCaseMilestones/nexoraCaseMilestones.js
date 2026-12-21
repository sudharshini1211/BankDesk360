// nexoraCaseMilestones - SLA milestone tracker for the BD360 Case record page (staff only).
// Reads the case's CaseMilestone rows with the standard UI API related-list wire (no Apex) and
// shows, per milestone: name, a live countdown ("18m 20s left" / "Overdue by 1h 02m" / "Completed"),
// a ring that shows how much of the target time is used, and the target time.
// A 1-second timer only updates the countdown text; it never calls the server.
import { LightningElement, api, wire } from 'lwc';
import { getRelatedListRecords } from 'lightning/uiRelatedListApi';
import { refreshApex } from '@salesforce/apex';

const FIELDS = [
    'CaseMilestone.Id',
    'CaseMilestone.StartDate',
    'CaseMilestone.TargetDate',
    'CaseMilestone.CompletionDate',
    'CaseMilestone.IsCompleted',
    'CaseMilestone.IsViolated',
    'CaseMilestone.MilestoneType.Name'
];

const RING = 2 * Math.PI * 26; // circumference of the progress ring (r = 26)

// "1h 02m", "18m 20s"
export function formatDuration(ms) {
    const totalSeconds = Math.max(0, Math.floor(ms / 1000));
    const days = Math.floor(totalSeconds / 86400);
    const hours = Math.floor((totalSeconds % 86400) / 3600);
    const minutes = Math.floor((totalSeconds % 3600) / 60);
    const seconds = totalSeconds % 60;
    if (days > 0) {
        return days + 'd ' + hours + 'h';
    }
    if (hours > 0) {
        return hours + 'h ' + String(minutes).padStart(2, '0') + 'm';
    }
    return minutes + 'm ' + String(seconds).padStart(2, '0') + 's';
}

// "BD360_Resolution" -> "Resolution"
function niceName(name) {
    return (name || 'Milestone').replace(/^BD360_/, '').replace(/_/g, ' ');
}

export default class NexoraCaseMilestones extends LightningElement {
    @api recordId; // given automatically by the record page

    now = Date.now();
    timer;
    wiredResult;
    rows = [];
    error;

    @wire(getRelatedListRecords, { parentRecordId: '$recordId', relatedListId: 'CaseMilestones', fields: FIELDS, sortBy: ['CaseMilestone.TargetDate'] })
    wiredMilestones(result) {
        this.wiredResult = result;
        if (result.data) {
            this.rows = result.data.records.map((record) => this.readRow(record));
            this.error = undefined;
        } else if (result.error) {
            this.rows = [];
            this.error = 'Could not load the milestones.';
        }
    }

    // Plain object per milestone (dates as milliseconds)
    readRow(record) {
        const f = record.fields;
        const type = f.MilestoneType && f.MilestoneType.value ? f.MilestoneType.value.fields.Name.value : null;
        return {
            id: f.Id.value,
            name: niceName(type),
            start: f.StartDate.value ? Date.parse(f.StartDate.value) : null,
            target: f.TargetDate.value ? Date.parse(f.TargetDate.value) : null,
            completion: f.CompletionDate.value ? Date.parse(f.CompletionDate.value) : null,
            isCompleted: f.IsCompleted.value === true,
            isViolated: f.IsViolated.value === true
        };
    }

    connectedCallback() {
        // Live countdown: update "now" once a second
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.timer = setInterval(() => {
            this.now = Date.now();
        }, 1000);
    }

    disconnectedCallback() {
        clearInterval(this.timer);
    }

    get isLoading() {
        return !this.wiredResult || (!this.wiredResult.data && !this.wiredResult.error);
    }

    get hasMilestones() {
        return this.milestones.length > 0;
    }

    get isEmpty() {
        return !this.isLoading && !this.error && this.milestones.length === 0;
    }

    // Rows ready for the template, recalculated every second
    get milestones() {
        return this.rows.map((row, index) => {
            const view = this.describe(row);
            return { ...row, ...view, key: row.id, style: '--i:' + index };
        });
    }

    describe(row) {
        const total = row.target && row.start ? row.target - row.start : 0;
        let state;
        let text;
        let used;
        if (row.isCompleted) {
            const late = row.completion && row.target && row.completion > row.target;
            state = late ? 'late' : 'done';
            text = late ? 'Completed late' : 'Completed';
            used = 1;
        } else if (!row.target) {
            state = 'open';
            text = 'No target time';
            used = 0;
        } else if (row.isViolated || this.now > row.target) {
            state = 'overdue';
            text = 'Overdue by ' + formatDuration(this.now - row.target);
            used = 1;
        } else {
            const left = row.target - this.now;
            used = total > 0 ? 1 - left / total : 0;
            state = used >= 0.75 ? 'warning' : 'ok';
            text = formatDuration(left) + ' left';
        }
        used = Math.min(Math.max(used, 0), 1);
        return {
            state,
            countdown: text,
            percent: Math.round(used * 100),
            css: 'nxm-item nxm-item_' + state,
            ringStyle: 'stroke-dasharray:' + RING + ';stroke-dashoffset:' + RING * (1 - used) + ';',
            targetIso: row.target ? new Date(row.target).toISOString() : null,
            isDone: state === 'done' || state === 'late',
            isOverdue: state === 'overdue'
        };
    }

    // Overall pill in the header: the worst state wins
    get summary() {
        const states = this.milestones.map((m) => m.state);
        if (states.includes('overdue')) {
            return { label: 'SLA breached', css: 'nxm-pill nxm-pill_bad' };
        }
        if (states.includes('warning')) {
            return { label: 'Due soon', css: 'nxm-pill nxm-pill_wait' };
        }
        if (states.length && states.every((s) => s === 'done' || s === 'late')) {
            return { label: 'All done', css: 'nxm-pill nxm-pill_good' };
        }
        return { label: 'On track', css: 'nxm-pill nxm-pill_good' };
    }

    handleRefresh() {
        return refreshApex(this.wiredResult);
    }
}
