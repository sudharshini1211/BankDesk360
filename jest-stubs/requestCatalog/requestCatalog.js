// Test stub for c-request-catalog: remembers which request form was asked for.
import { LightningElement, api } from 'lwc';

export default class RequestCatalogStub extends LightningElement {
    @api opened;

    @api
    openRequest(type) {
        this.opened = type;
    }
}
