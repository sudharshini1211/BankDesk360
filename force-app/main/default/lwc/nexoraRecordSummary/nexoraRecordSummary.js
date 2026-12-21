// nexoraRecordSummary - one reusable Nexora header for BD360 record pages (staff only).
// An admin chooses in Lightning App Builder: a small label, the field used as title, a status field
// (shown as a coloured pill) and up to 6 key fields (shown as tiles). Labels come from the object
// definition, values come from getRecord (formatted by Salesforce: currency, dates, lookups).
// No Apex. Fields the user cannot see are simply left out (optional fields).
import { LightningElement, api, wire } from 'lwc';
import { getRecord } from 'lightning/uiRecordApi';
import { getObjectInfo } from 'lightning/uiObjectInfoApi';

// Status word -> pill colour (green good / amber waiting / red problem / grey other)
const GOOD = ['active', 'approved', 'verified', 'completed', 'success', 'true', 'posted', 'match', 'issued', 'open'];
const WAIT = ['pending', 'retry', 'retrying', 'in progress', 'manual review', 'expired', 'requested', 'new'];
const BAD = ['blocked', 'failed', 'error', 'rejected', 'locked', 'no match', 'mismatch', 'false', 'closed account', 'inactive'];

export function toneFor(value) {
    const text = String(value === undefined || value === null ? '' : value).toLowerCase();
    if (BAD.includes(text)) {
        return 'bad';
    }
    if (WAIT.includes(text)) {
        return 'wait';
    }
    if (GOOD.includes(text)) {
        return 'good';
    }
    return 'neutral';
}

export default class NexoraRecordSummary extends LightningElement {
    @api recordId;       // given by the record page
    @api objectApiName;  // given by the record page
    @api eyebrow;        // e.g. "Financial account"
    @api titleField = 'Name';
    @api statusField;    // optional
    @api fieldList;      // comma separated API names, max 6
    @api iconName = 'utility:record';

    @wire(getObjectInfo, { objectApiName: '$objectApiName' })
    objectInfo;

    // "Object.Field" names for getRecord
    get qualifiedFields() {
        if (!this.objectApiName) {
            return undefined;
        }
        const names = [this.titleField, this.statusField, ...this.keyFieldNames].filter((name) => name);
        return [...new Set(names)].map((name) => this.objectApiName + '.' + name);
    }

    get keyFieldNames() {
        return (this.fieldList || '').split(',').map((name) => name.trim()).filter((name) => name).slice(0, 6);
    }

    // getRecord needs at least one required field: the Id is always readable
    get requiredFields() {
        return this.objectApiName ? [this.objectApiName + '.Id'] : undefined;
    }

    @wire(getRecord, { recordId: '$recordId', fields: '$requiredFields', optionalFields: '$qualifiedFields' })
    record;

    get hasData() {
        return Boolean(this.record && this.record.data);
    }

    get errorMessage() {
        return this.record && this.record.error ? 'Could not load this record.' : null;
    }

    // displayValue when Salesforce formats it (currency, date, lookup name), otherwise the raw value
    display(name) {
        const field = this.record.data.fields[name];
        if (!field) {
            return null;
        }
        if (field.displayValue !== null && field.displayValue !== undefined) {
            return field.displayValue;
        }
        if (field.value === true) {
            return 'Yes';
        }
        if (field.value === false) {
            return 'No';
        }
        return field.value;
    }

    label(name) {
        const info = this.objectInfo && this.objectInfo.data ? this.objectInfo.data.fields[name] : null;
        return info ? info.label : name;
    }

    get objectLabel() {
        return this.eyebrow || (this.objectInfo && this.objectInfo.data ? this.objectInfo.data.label : '');
    }

    get headingText() {
        return this.hasData ? this.display(this.titleField) || '—' : '';
    }

    get statusValue() {
        return this.hasData && this.statusField ? this.display(this.statusField) : null;
    }

    get statusClass() {
        return 'nxs-pill nxs-pill_' + toneFor(this.record.data.fields[this.statusField] ? this.record.data.fields[this.statusField].value : null);
    }

    get tiles() {
        if (!this.hasData) {
            return [];
        }
        return this.keyFieldNames
            .filter((name) => this.record.data.fields[name])
            .map((name, index) => {
                const value = this.display(name);
                return {
                    key: name,
                    label: this.label(name),
                    value: value === null || value === undefined || value === '' ? '—' : value,
                    style: '--i:' + index
                };
            });
    }
}
