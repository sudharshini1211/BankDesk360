// nxSafetyBanner - navy "Bank safely" banner with the OTP photo (DESIGN-SPEC 2.9).
import { LightningElement } from 'lwc';
import { loadBrand, imageUrl, openChat } from 'c/nxBrand';

export default class NxSafetyBanner extends LightningElement {
    photoUrl = imageUrl('safety.jpg');

    connectedCallback() {
        loadBrand(this);
    }

    /** "Safe banking tips": Nexora Assist answers safety questions (no separate tips page in the POC). */
    handleTips() {
        openChat();
    }
}
