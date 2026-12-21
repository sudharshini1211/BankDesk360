// nxAssistBanner - "Ask Nexora Assist" help row (design 3-Portal-Home).
// Start chat opens the Agentforce chat (Embedded Messaging) when it has been added to the page.
// Until then we show a short note, so the button never seems to do nothing.
import { LightningElement } from 'lwc';
import { imageUrl, openChat } from 'c/nxBrand';

export default class NxAssistBanner extends LightningElement {
    photo = imageUrl('portal-help.jpg');
    chatMissing = false;

    handleChat() {
        this.chatMissing = !openChat();
    }
}
