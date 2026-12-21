// nxCardPromo - "Your account is active. Request your debit card now." (design 3-Portal-Home).
// The parent (nxPortalHome) shows it only when the customer has an active account and no debit card.
// The button sends a "request" event with the request type; the parent opens that form in the catalog.
import { LightningElement } from 'lwc';
import { imageUrl } from 'c/nxBrand';

export default class NxCardPromo extends LightningElement {
    photo = imageUrl('portal-card.jpg');

    handleRequest() {
        this.dispatchEvent(new CustomEvent('request', { detail: { requestType: 'Debit_Card_Request' }, bubbles: true, composed: true }));
    }
}
