// nxLoanCalculator - "Loans" section with an EMI calculator on the Nexora Bank home page (9 Dec 2026).
// MOCK ONLY: loans are outside the POC. Nothing is saved and no Apex is called; the rates are fictional examples.
// EMI formula (monthly):  EMI = P x r x (1 + r)^n / ((1 + r)^n - 1)
//   P = loan amount, r = yearly rate / 12 / 100, n = number of months.
// UX: 3 loan types only (Hick's law), big sliders + a typed amount field that accepts "5,00,000" (Postel's law),
// amounts shown as ₹5,00,000 (Miller's law), the result updates instantly (Doherty threshold).
import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { loadBrand, goTo } from 'c/nxBrand';
import { formatInr, parseAmount } from 'c/nexoraFormat';

// Fictional example rates and limits for each loan type
const LOAN_TYPES = [
    { name: 'Personal', rate: 11.5, amount: 500000, years: 5, maxAmount: 2500000, maxYears: 7 },
    { name: 'Home', rate: 8.6, amount: 4000000, years: 20, maxAmount: 20000000, maxYears: 30 },
    { name: 'Car', rate: 9.2, amount: 800000, years: 5, maxAmount: 5000000, maxYears: 7 }
];
const MIN_AMOUNT = 50000;
const AMOUNT_STEP = 10000;
const MIN_RATE = 6;
const MAX_RATE = 20;

/** Monthly EMI for an amount, a yearly rate (%) and a number of months. */
export function calculateEmi(amount, yearlyRate, months) {
    if (!amount || !months) {
        return 0;
    }
    const r = yearlyRate / 12 / 100;
    if (r === 0) {
        return amount / months;
    }
    const growth = Math.pow(1 + r, months);
    return (amount * r * growth) / (growth - 1);
}

export default class NxLoanCalculator extends NavigationMixin(LightningElement) {
    /** Section title (editable in Experience Builder). */
    @api heading = 'Plan your loan';

    loanType = 'Personal';
    amount = LOAN_TYPES[0].amount;
    years = LOAN_TYPES[0].years;
    rate = LOAN_TYPES[0].rate;
    amountError;

    connectedCallback() {
        loadBrand(this);
    }

    get type() {
        return LOAN_TYPES.find((item) => item.name === this.loanType);
    }

    /** The 3 loan-type pills. */
    get typePills() {
        return LOAN_TYPES.map((item) => ({
            name: item.name,
            label: item.name + ' loan',
            className: item.name === this.loanType ? 'pill pill_on' : 'pill',
            checked: item.name === this.loanType ? 'true' : 'false'
        }));
    }

    // ------------------------------------------------------------------ slider limits
    get minAmount() { return MIN_AMOUNT; }
    get amountStep() { return AMOUNT_STEP; }
    get maxAmount() { return this.type.maxAmount; }
    get maxYears() { return this.type.maxYears; }
    get minRate() { return MIN_RATE; }
    get maxRate() { return MAX_RATE; }
    get minAmountText() { return formatInr(MIN_AMOUNT, true); }
    get maxAmountText() { return formatInr(this.type.maxAmount, true); }
    get maxYearsText() { return this.type.maxYears + ' years'; }

    // ------------------------------------------------------------------ results
    get months() { return this.years * 12; }
    get emi() { return calculateEmi(this.amount, this.rate, this.months); }
    get totalPayable() { return this.emi * this.months; }
    get totalInterest() { return Math.max(this.totalPayable - this.amount, 0); }

    get amountInputText() { return formatInr(this.amount, true).replace('₹', ''); }
    get emiText() { return formatInr(Math.round(this.emi), true); }
    get principalText() { return formatInr(this.amount, true); }
    get interestText() { return formatInr(Math.round(this.totalInterest), true); }
    get totalText() { return formatInr(Math.round(this.totalPayable), true); }
    get yearsText() { return this.years + (this.years === 1 ? ' year' : ' years'); }
    get rateText() { return this.rate.toFixed(1) + '%'; }

    /** Share of the total that is interest, 0-100. */
    get interestShare() {
        return this.totalPayable ? Math.round((this.totalInterest / this.totalPayable) * 100) : 0;
    }
    get principalShare() { return 100 - this.interestShare; }

    // The interest part of the bar grows from the right with scaleX (transform only, no width animation)
    get interestBarStyle() {
        return 'transform: scaleX(' + this.interestShare / 100 + ')';
    }

    // ------------------------------------------------------------------ events
    selectType(event) {
        const chosen = LOAN_TYPES.find((item) => item.name === event.currentTarget.dataset.type);
        this.loanType = chosen.name;
        this.amount = chosen.amount;
        this.years = chosen.years;
        this.rate = chosen.rate;
        this.amountError = undefined;
    }

    handleAmountSlider(event) {
        this.amount = Number(event.target.value);
        this.amountError = undefined;
    }

    /** Typed amount: accept "5,00,000" or "₹ 500000", then keep it within the limits. */
    handleAmountText(event) {
        const typed = parseAmount(event.target.value);
        if (Number.isNaN(typed)) {
            this.amountError = 'Enter an amount in rupees, for example 5,00,000.';
            return;
        }
        this.amountError = undefined;
        this.amount = Math.min(Math.max(Math.round(typed), MIN_AMOUNT), this.type.maxAmount);
        event.target.value = this.amountInputText;
    }

    handleYears(event) {
        this.years = Number(event.target.value);
    }

    handleRate(event) {
        this.rate = Number(event.target.value);
    }

    /** "Talk to us" opens Nexora Assist (loans are applied for with the bank, not online in this demo). */
    handleTalk() {
        goTo(this, 'chat');
    }
}
