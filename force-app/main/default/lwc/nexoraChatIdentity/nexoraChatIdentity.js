// nexoraChatIdentity - tells the portal chat WHO is logged in (issue #53).
//
// How it works
//   1. A logged-in customer opens any portal page; the header calls startChatIdentity().
//   2. We ask Salesforce (Apex ChatTokenService) for a signed identity token for the logged-in user.
//      Visitors and staff get no token, so their chat stays a visitor chat (general questions only).
//   3. The token goes to the chat window: embeddedservice_bootstrap.userVerificationAPI.setIdentityToken.
//      Salesforce checks the signature and marks the chat as VERIFIED for this customer.
//   4. When the token expires (55 min) the chat asks again: we send a fresh one.
//   5. On logout the header calls clearChatIdentity(), which ends the verified chat on this browser,
//      so the next person on the same computer cannot see it.
//
// Nothing the customer types is used here; the identity comes only from the Salesforce login.
import getChatIdentityToken from '@salesforce/apex/ChatTokenService.getChatIdentityToken';

const READY_EVENT = 'onEmbeddedMessagingReady';
const EXPIRED_EVENT = 'onEmbeddedMessagingIdentityTokenExpired';
let started = false;

// The chat script (Embedded Messaging component) puts this object on the page.
function chatApi() {
    const chat = window.embeddedservice_bootstrap;
    return chat && chat.userVerificationAPI ? chat.userVerificationAPI : null;
}

// Gets a fresh token and hands it to the chat. Returns true when a token was sent.
export async function sendIdentityToken() {
    const api = chatApi();
    if (!api) {
        return false; // chat not loaded yet: the "ready" event will call us again
    }
    try {
        const token = await getChatIdentityToken();
        if (!token) {
            return false; // visitor or staff: stays a visitor chat
        }
        api.setIdentityToken({ identityTokenType: 'JWT', identityToken: token });
        return true;
    } catch {
        return false; // never break the page because of the chat
    }
}

// Call once for a logged-in customer (the header does this). Safe to call again.
export function startChatIdentity() {
    if (started) {
        return;
    }
    started = true;
    window.addEventListener(READY_EVENT, sendIdentityToken);
    window.addEventListener(EXPIRED_EVENT, sendIdentityToken);
    sendIdentityToken(); // the chat may already be ready
}

// Call on logout: ends the verified chat on this browser.
export function clearChatIdentity() {
    window.removeEventListener(READY_EVENT, sendIdentityToken);
    window.removeEventListener(EXPIRED_EVENT, sendIdentityToken);
    started = false;
    const api = chatApi();
    if (api) {
        try {
            api.clearSession(true);
        } catch {
            // nothing to clear
        }
    }
}
