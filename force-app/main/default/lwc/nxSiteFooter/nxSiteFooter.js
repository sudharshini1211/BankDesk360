// nxSiteFooter - navy footer with 4 columns and the fictional-bank disclaimer (DESIGN-SPEC 2.10).
import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { loadBrand, goTo } from 'c/nxBrand';

export default class NxSiteFooter extends NavigationMixin(LightningElement) {
    @api helpline = '1800-000-0000';
    @api supportEmail = 'support@nexorabank.example';

    year = new Date().getFullYear();

    connectedCallback() {
        loadBrand(this);
    }

    handleAction(event) {
        goTo(this, event.currentTarget.dataset.target);
    }
}
