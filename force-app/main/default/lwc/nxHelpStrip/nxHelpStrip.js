// nxHelpStrip - "Need help?" 5 tiles (DESIGN-SPEC 2.8).
// Chat-type tiles open Nexora Assist (Agentforce chat slot). Fraud and complaint need the customer's
// own data, so a guest is sent to Login first and a logged-in customer to the portal.
import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import isGuest from '@salesforce/user/isGuest';
import { loadBrand, goTo } from 'c/nxBrand';

export default class NxHelpStrip extends NavigationMixin(LightningElement) {
    tiles = [
        { key: 'center', title: 'Help Center', text: 'FAQs and how-to guides', target: 'chat', style: 'tile' },
        { key: 'chat', title: 'Chat with Nexora Assist', text: 'AI agent, 24 × 7', target: 'chat', style: 'tile' },
        { key: 'whatsapp', title: 'WhatsApp us', text: 'Request status on WhatsApp', target: 'chat', style: 'tile' },
        { key: 'fraud', title: 'Report a fraud', text: 'Block your card first, then call us', target: 'account', style: 'tile tile_danger' },
        { key: 'complaint', title: 'Raise a complaint', text: 'Tracked with a due time', target: 'account', style: 'tile' }
    ];

    connectedCallback() {
        loadBrand(this);
    }

    handleTile(event) {
        const target = event.currentTarget.dataset.target;
        if (target === 'account') {
            goTo(this, isGuest ? 'login' : 'portal');
        } else {
            goTo(this, target);
        }
    }
}
