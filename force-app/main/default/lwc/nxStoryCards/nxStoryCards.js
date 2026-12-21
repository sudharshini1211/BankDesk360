// nxStoryCards - "Made for everyday banking": 3 photo cards (DESIGN-SPEC 2.7).
import { LightningElement } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { loadBrand, imageUrl, goTo } from 'c/nxBrand';

export default class NxStoryCards extends NavigationMixin(LightningElement) {
    stories = [
        {
            key: 'savings', label: 'SAVINGS ACCOUNT', title: 'Your first account, fully online',
            text: 'Instant KYC with PAN, Aadhaar or DigiLocker.', link: 'Open now →', target: 'apply',
            image: imageUrl('story-1.jpg'), alt: 'Young professional opening an account on a laptop'
        },
        {
            key: 'card', label: 'DEBIT CARD', title: 'Lost your card? Block it in seconds',
            text: 'Verify with OTP and a replacement is raised for you.', link: 'Block card →', target: 'login',
            image: imageUrl('story-2.jpg'), alt: 'Hand tapping a Nexora debit card on a card machine'
        },
        {
            key: 'requests', label: 'SERVICE REQUESTS', title: 'Always know where your request is',
            text: 'See status and due time, or ask Nexora Assist.', link: 'Track request →', target: 'login',
            image: imageUrl('story-3.jpg'), alt: 'Family on a sofa checking a request status'
        }
    ];

    connectedCallback() {
        loadBrand(this);
    }

    handleAction(event) {
        goTo(this, event.currentTarget.dataset.target);
    }
}
