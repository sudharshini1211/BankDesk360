// nxProductCards - 4 product cards that overlap the bottom of the hero by 48px (DESIGN-SPEC 2.4).
import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { loadBrand, goTo } from 'c/nxBrand';

export default class NxProductCards extends NavigationMixin(LightningElement) {
    connectedCallback() {
        loadBrand(this);
    }

    /** data-target on each link: a page key from nxBrand or "chat". */
    handleAction(event) {
        goTo(this, event.currentTarget.dataset.target);
    }
}
