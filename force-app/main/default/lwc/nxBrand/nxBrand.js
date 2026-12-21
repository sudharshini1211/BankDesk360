// nxBrand - small shared helpers for every nx* component on the Nexora Bank LWR site.
//   loadBrand(this)        -> loads fonts + brand tokens (nexora-tokens.css) once per page
//   imageUrl('hero-1.jpg') -> URL of a photo inside the NexoraSiteAssets static resource
//   assetUrl('avatars/..') -> URL of any other file in that static resource
//   pageRef('apply')       -> a lightning/navigation page reference for one of our site pages
//   openChat()             -> opens the Agentforce chat (Embedded Messaging) if it is on the page
//   goTo(this, 'apply')    -> navigate to one of our pages, or open the chat for 'chat'
//
// Keeping these in one place means the page names and the asset path are written only once.
import { loadStyle } from 'lightning/platformResourceLoader';
import { NavigationMixin } from 'lightning/navigation';
import NEXORA_ASSETS from '@salesforce/resourceUrl/NexoraSiteAssets';

/** Any file inside the static resource, for example assetUrl('avatars/avatar-female.svg'). */
export function assetUrl(path) {
    return NEXORA_ASSETS + '/' + path;
}

/** Photo URL from the static resource, for example imageUrl('login.jpg'). */
export function imageUrl(fileName) {
    return NEXORA_ASSETS + '/images/' + fileName;
}

/**
 * Loads the brand CSS (fonts + colour tokens). loadStyle only adds the file once,
 * so every component can call this safely. Errors are ignored on purpose: the
 * components still work with the browser's default font.
 */
export function loadBrand(component) {
    return loadStyle(component, NEXORA_ASSETS + '/nexora-tokens.css').catch(() => undefined);
}

// The site's pages. "name" is the API name of the route in the LWR site (Experience Builder → page settings).
const PAGES = {
    home: { type: 'comm__namedPage', attributes: { name: 'Home' } },
    apply: { type: 'comm__namedPage', attributes: { name: 'Open_an_Account__c' } },
    // Net Banking (login needed): one page per header tab
    portal: { type: 'comm__namedPage', attributes: { name: 'Portal_Home__c' } },
    portalAccounts: { type: 'comm__namedPage', attributes: { name: 'Portal_Accounts__c' } },
    portalCards: { type: 'comm__namedPage', attributes: { name: 'Portal_Cards__c' } },
    portalRequests: { type: 'comm__namedPage', attributes: { name: 'Portal_Requests__c' } },
    portalProfile: { type: 'comm__namedPage', attributes: { name: 'Portal_Profile__c' } },
    portalHelp: { type: 'comm__namedPage', attributes: { name: 'Portal_Help__c' } },
    // public pages
    help: { type: 'comm__namedPage', attributes: { name: 'Help__c' } },
    terms: { type: 'comm__namedPage', attributes: { name: 'Terms__c' } },
    track: { type: 'comm__namedPage', attributes: { name: 'Track_Application__c' } },
    login: { type: 'comm__loginPage', attributes: { actionName: 'login' } },
    logout: { type: 'comm__loginPage', attributes: { actionName: 'logout' } },
    forgotPassword: { type: 'comm__namedPage', attributes: { name: 'Forgot_Password' } }
};

/** Page reference for one of our pages; unknown keys fall back to Home. */
export function pageRef(key) {
    return PAGES[key] || PAGES.home;
}

/**
 * Agentforce chat slot. When the Embedded Messaging component is added to the page in
 * Experience Builder, Salesforce puts "embeddedservice_bootstrap" on the window.
 * Returns true when the chat window was opened, false when the chat is not on this page yet.
 */
export function openChat() {
    const bootstrap = typeof window !== 'undefined' ? window.embeddedservice_bootstrap : undefined;
    if (bootstrap && bootstrap.utilAPI && typeof bootstrap.utilAPI.launchChat === 'function') {
        bootstrap.utilAPI.launchChat();
        return true;
    }
    return false;
}

/**
 * Go to one of our pages, or open the chat when target is "chat".
 * The component must extend NavigationMixin(LightningElement). "state" adds URL parameters
 * (for example { request: 'Card_Block' } opens that form on the portal home page).
 */
export function goTo(component, target, state) {
    if (target === 'chat') {
        return openChat();
    }
    const reference = state ? { ...pageRef(target), state } : pageRef(target);
    component[NavigationMixin.Navigate](reference);
    return true;
}

/** True when the visitor asked the operating system for less motion. */
export function prefersReducedMotion() {
    return typeof window !== 'undefined' && typeof window.matchMedia === 'function'
        && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
}

/**
 * True when the login page was opened by the Nexora Bank mobile app (OAuth login).
 * Salesforce then sends startURL = .../setup/secur/RemoteAccessAuthorizationPage.apexp?source=...
 * The login page uses this to show a compact, app-style layout (no website header, photo or footer).
 */
export function isAppLogin(startUrl) {
    const url = String(startUrl || '');
    return url.includes('RemoteAccessAuthorizationPage') || url.includes('/services/oauth2/');
}
