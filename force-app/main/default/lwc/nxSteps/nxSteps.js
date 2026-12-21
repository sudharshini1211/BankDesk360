// nxSteps - "Open your account in 4 steps" (DESIGN-SPEC 2.6). Static content, no data.
import { LightningElement } from 'lwc';
import { loadBrand } from 'c/nxBrand';

export default class NxSteps extends LightningElement {
    steps = [
        { number: '01', title: 'Fill the form', text: 'Name, date of birth, contact and address. You must be 18 or older.' },
        { number: '02', title: 'Verify KYC', text: 'Upload PAN and Aadhaar or fetch them from DigiLocker.' },
        { number: '03', title: 'Bank approval', text: 'An officer reviews your application. We email you at each step.' },
        { number: '04', title: 'Start banking', text: 'Get your login, see your account and request your debit card.' }
    ];

    connectedCallback() {
        loadBrand(this);
    }
}
