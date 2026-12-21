// nxHelpCenter - "Help & Support": frequently asked questions, contact details and quick links.
// Used on two pages: the public Help page (guest visitors) and the Net Banking Help page (logged-in customers).
//   - Guest:     links to Track your application, Open an Account and Login.
//   - Logged in: the "Ask Nexora Assist" chat banner and a link to Service Requests.
// Email templates link here for "need help?" (item 11, 10 Dec), so the answers must match what BankDesk360 does.
import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import isGuest from '@salesforce/user/isGuest';
import { loadBrand, goTo } from 'c/nxBrand';

const FAQS = [
    { id: 'open', q: 'How do I open an account?', a: 'Choose "Interested? Open an Account", fill in your details, upload your PAN and Aadhaar, accept the terms and submit. You must be at least 18 years old. You get an application number at once.' },
    { id: 'time', q: 'How long does approval take?', a: 'Your identity check starts straight away. Most applications are reviewed within 2 working days and we email you the result.' },
    { id: 'track', q: 'How do I track my application?', a: 'Open "Track your application" and enter your application number with your email or date of birth. You only see the status, never other details.' },
    { id: 'login', q: 'What is my first Net Banking password?', a: 'Your first name in small letters + your date of birth as DDMMYYYY + the last 4 digits of your mobile number. At the first login you must choose a new password of your own.' },
    { id: 'idle', q: 'Why was I logged out?', a: 'For your safety Net Banking logs you out after 3 minutes without any activity. Just log in again.' },
    { id: 'card', q: 'I lost my debit card. What do I do?', a: 'Log in to Net Banking, open Service Requests and choose "Block a lost card". You confirm with a one-time code sent to your email, and a new card is issued.' },
    { id: 'fee', q: 'I was charged a minimum-balance fee. Can I dispute it?', a: 'Yes. In Service Requests choose "Dispute a fee" and pick the charge. We review it and tell you the result.' },
    { id: 'otp', q: 'Will Nexora Bank ever ask for my OTP or password?', a: 'Never. Nexora Bank never asks for your password, OTP, PIN or CVV - not by phone, email, chat or WhatsApp.' }
];

export default class NxHelpCenter extends NavigationMixin(LightningElement) {
    isGuest = isGuest;
    faqs = FAQS;

    connectedCallback() {
        loadBrand(this);
    }

    /** data-target is a page key from nxBrand (track, apply, login, portalRequests, terms). */
    handleGo(event) {
        goTo(this, event.currentTarget.dataset.target);
    }
}
