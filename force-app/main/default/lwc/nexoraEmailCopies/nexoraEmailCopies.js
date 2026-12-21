// nexoraEmailCopies - "Emails sent" card on a record page (issue #111, user decision 14 Dec 2026).
// Lists the copies EmailService saved for this record; a click opens the email copy (subject, body, recipient).
// Apex: EmailCopyController.getEmails (read only, cacheable).
import { LightningElement, api, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import getEmails from '@salesforce/apex/EmailCopyController.getEmails';

export default class NexoraEmailCopies extends NavigationMixin(LightningElement) {
    @api recordId;

    emails = [];
    loaded = false;
    errorMessage;

    /** Reads the copies; an error shows a short message instead of the list. */
    @wire(getEmails, { recordId: '$recordId' })
    wiredEmails({ data, error }) {
        if (data) {
            this.emails = data.map((email) => ({
                ...email,
                statusLabel: email.sent ? 'Sent' : 'Not sent',
                statusClass: 'nxe-pill ' + (email.sent ? 'nxe-pill_sent' : 'nxe-pill_draft')
            }));
            this.errorMessage = undefined;
            this.loaded = true;
        } else if (error) {
            this.emails = [];
            this.errorMessage = 'The emails could not be loaded.';
            this.loaded = true;
        }
    }

    get hasEmails() {
        return this.emails.length > 0;
    }

    get countLabel() {
        return String(this.emails.length);
    }

    /** Opens the email copy record (standard page with subject, body and recipient). */
    handleOpen(event) {
        this[NavigationMixin.Navigate]({
            type: 'standard__recordPage',
            attributes: { recordId: event.currentTarget.dataset.id, actionName: 'view' }
        });
    }
}
