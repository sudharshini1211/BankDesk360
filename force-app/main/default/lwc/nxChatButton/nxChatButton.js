// nxChatButton - floating "Nexora Assist" chat button (bottom right), the slot for the Agentforce chat.
// When the Embedded Messaging component is on the page, a click opens that chat window.
// Until it is set up, a small bubble explains that chat is coming, and closes itself after a few seconds.
import { LightningElement } from 'lwc';
import { openChat } from 'c/nxBrand';

const NOTE_SECONDS = 4;

export default class NxChatButton extends LightningElement {
    showNote = false;
    noteTimer;

    handleClick() {
        if (openChat()) {
            this.showNote = false;
            return;
        }
        this.showNote = true;
        clearTimeout(this.noteTimer);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.noteTimer = setTimeout(() => {
            this.showNote = false;
        }, NOTE_SECONDS * 1000);
    }

    disconnectedCallback() {
        clearTimeout(this.noteTimer);
    }
}
