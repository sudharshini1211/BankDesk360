// requestCatalog - BBB-43 (request type catalog) + forms for BBB-44, 45, 46, 47 and BBB-36
// 1. Shows one tile per request type (from Request_Type_Config__mdt).
// 2. Clicking a tile shows the small form for that type.
// 3. Card block and address change need a one-time code first (StepUpVerificationService).
// 4. Submit calls NexoraPortalController.raiseServiceRequestJson (request as JSON text, issue #77), which runs the shared flow BD360_Create_Service_Case
//    (the same ServiceRequestService that Agentforce uses).
// Styled for the Nexora Bank LWR site (design 3-Portal-Home, 'What do you need help with?'); logic unchanged.
// 5. Links such as .../service-requests?request=Card_Block open that form straight away (read with CurrentPageReference).
// 6. Statement (10 Dec): no case any more. "Download statement (PDF)" asks StatementService for the data and the
//    password, nexoraStatementPdf draws a password-protected PDF in the browser, and the file downloads at once.
//    Password = birth year + last 4 digits of the registered mobile (for example 19960001).
// 7. Statement longer than 12 months (16 Dec, user decision): "Download" shows the 12-month message and asks the
//    customer "Shall we create a request?". Only after "Yes" is a Statement Request case created (approval first,
//    then the PDF is emailed) and the case number is shown. "No" keeps the form so the dates can be changed.
import { LightningElement, api, wire } from 'lwc';
import { CurrentPageReference } from 'lightning/navigation';
import getRequestTypes from '@salesforce/apex/ServiceRequestService.getRequestTypes';
import getMyFeeTransactions from '@salesforce/apex/ServiceRequestService.getMyFeeTransactions';
import raiseServiceRequestJson from '@salesforce/apex/NexoraPortalController.raiseServiceRequestJson';
import getMySummary from '@salesforce/apex/PortalDataController.getMySummary';
import sendOtp from '@salesforce/apex/StepUpVerificationService.sendOtp';
import verifyOtp from '@salesforce/apex/StepUpVerificationService.verifyOtp';
import getStatement from '@salesforce/apex/StatementService.getStatement';
import { loadJsPdf, buildStatementPdf } from 'c/nexoraStatementPdf';
import { stateNames, citiesOf, isValidPlace } from 'c/nxIndiaPlaces';

// Quick period choices for the statement (months back from today)
const STATEMENT_PERIODS = [
    { months: 1, label: 'Last month' },
    { months: 3, label: 'Last 3 months' },
    { months: 6, label: 'Last 6 months' },
    { months: 24, label: 'Last 2 years' }
];

// Up to 12 months downloads at once; longer (up to 5 years) is sent by email after approval (A107)
const MAX_DOWNLOAD_DAYS = 366;
// A statement by email covers at most 5 years (StatementService.MAX_LONG_DAYS)
const MAX_EMAIL_DAYS = 1827;
// Same text as StatementService.checkPeriod, so the customer sees one message whichever side spots it
const LONG_PERIOD_MESSAGE = 'A statement can cover at most 12 months. For a longer period (up to 5 years), '
    + 'request it by email: it is sent after our team approves it.';

/** A Date as 'YYYY-MM-DD' in local time (what lightning-input type=date and Apex Date expect). */
function isoDate(date) {
    const month = String(date.getMonth() + 1).padStart(2, '0');
    const day = String(date.getDate()).padStart(2, '0');
    return date.getFullYear() + '-' + month + '-' + day;
}

/**
 * Joins the address lines the customer typed into one street text,
 * for example "Flat 4B, Lotus Towers, MG Road, Indiranagar, Near City Park".
 */
export function buildStreet(form) {
    const parts = [form.addressLine1, form.addressLine2].map((part) => (part || '').trim()).filter((part) => !!part);
    const landmark = (form.landmark || '').trim();
    if (landmark) {
        parts.push('Near ' + landmark);
    }
    return parts.join(', ');
}

export default class RequestCatalog extends LightningElement {

    // Only set on an internal Account page (staff preview). It MUST start as null, not undefined:
    // a wire whose '$recordId' parameter is undefined is never called, so on the customer portal
    // the cards, accounts, fees and "My requests" did not load at all (issue #76).
    @api recordId = null;

    requestTypes = [];
    cardOptions = [];
    accountOptions = [];
    feeOptions = [];

    selectedType;      // the tile the customer clicked
    form = {};         // values typed into the form
    otpId;
    otpSentTo;
    otpCode = '';
    otpVerified = false;

    isWorking = false;
    errorMessage;
    successMessage;

    wantedType;        // from the link: ?request=Card_Block

    download;          // { url, fileName } of the last statement PDF (blob URL in this browser only)
    clickDownload = false;

    confirmLong = false;   // true while we ask "create a request for this long statement?"
    focusConfirm = false;  // move keyboard focus into that question once it is drawn
    longPeriodMessage = LONG_PERIOD_MESSAGE;

    // Quick actions link here with ?request=Card_Block (etc.)
    @wire(CurrentPageReference)
    wiredPage(pageRef) {
        this.wantedType = pageRef && pageRef.state ? pageRef.state.request : undefined;
        this.openWantedType();
    }

    @wire(getRequestTypes)
    wiredTypes({ data, error }) {
        if (data) {
            this.requestTypes = data;
            this.openWantedType();
        } else if (error) {
            this.errorMessage = 'Could not load the request types.';
        }
    }

    /**
     * Opens one request form from outside, for example nxPortalHome when the customer clicks
     * "Block this card" or "Request card". developerName is a Request_Type_Config__mdt name.
     */
    @api
    openRequest(developerName) {
        this.wantedType = developerName;
        this.selectedType = undefined;
        this.openWantedType();
    }

    // Open the form named in the link once both the link and the request types are known
    openWantedType() {
        const match = this.wantedType ? this.requestTypes.find((t) => t.developerName === this.wantedType) : undefined;
        if (match && (!this.selectedType || this.selectedType.developerName !== match.developerName)) {
            this.selectedType = match;
            this.resetForm();
        }
    }

    // Cards and accounts come from the same summary the home page uses
    @wire(getMySummary, { previewAccountId: '$recordId' })
    wiredSummary({ data }) {
        if (data) {
            this.accountOptions = data.accounts.map((a) => ({ label: a.name + ' (' + a.accountNumber + ')', value: a.id }));
            this.cardOptions = data.cards
                .filter((c) => c.status === 'Issued')
                .map((c) => ({ label: c.maskedNumber, value: c.id }));
        }
    }

    @wire(getMyFeeTransactions, { previewAccountId: '$recordId' })
    wiredFees({ data }) {
        if (data) {
            this.feeOptions = data;
        }
    }

    // ---------- which form is showing
    get showCatalog() { return !this.selectedType; }
    get isCardBlock() { return this.selectedType && this.selectedType.developerName === 'Card_Block'; }
    get isFeeDispute() { return this.selectedType && this.selectedType.developerName === 'Fee_Dispute'; }
    get isAddressChange() { return this.selectedType && this.selectedType.developerName === 'Address_Change'; }
    get isStatement() { return this.selectedType && this.selectedType.developerName === 'Statement_Request'; }
    get isDebitCard() { return this.selectedType && this.selectedType.developerName === 'Debit_Card_Request'; }
    get needsOtp() { return this.selectedType && this.selectedType.needsOtp; }
    get canSubmit() { return !this.isWorking && (!this.needsOtp || this.otpVerified); }
    get submitDisabled() { return !this.canSubmit; }
    // Shown under a list when the customer has nothing to choose (so the box is never just empty)
    get noCards() { return this.cardOptions.length === 0; }
    get noFees() { return this.feeOptions.length === 0; }
    get noAccounts() { return this.accountOptions.length === 0; }
    get emptyText() {
        if (this.isCardBlock) { return 'You have no active card to block.'; }
        if (this.isFeeDispute) { return 'There are no fees on your account to dispute.'; }
        return 'No account found.';
    }
    get todayIso() { return isoDate(new Date()); }
    /** Days between the From and To dates of the statement (0 when a date is missing). */
    get statementDays() {
        const { statementFrom, statementTo } = this.form;
        if (!this.isStatement || !statementFrom || !statementTo) { return 0; }
        return Math.round((new Date(statementTo) - new Date(statementFrom)) / 86400000);
    }
    /** A107: more than 12 months is not downloaded but requested by email (Account Services approves first). */
    get isLongStatement() {
        return this.statementDays > MAX_DOWNLOAD_DAYS;
    }
    /** The Download button hides while we wait for the customer's Yes / No. */
    get showDownloadButton() {
        return this.isStatement && !this.confirmLong;
    }
    get statementPeriods() {
        return STATEMENT_PERIODS.map((period) => ({
            ...period,
            pillClass: this.form.period === period.months ? 'pill pill_on' : 'pill'
        }));
    }
    get otpPurpose() { return this.isCardBlock ? 'Card Block' : 'Address Change'; }

    /** Tile style: card block is shown in the danger colour, like the design. */
    get tiles() {
        return this.requestTypes.map((type) => ({
            ...type,
            titleClass: type.developerName === 'Card_Block' ? 'tile-title tile-title_danger' : 'tile-title'
        }));
    }

    // ---------- events
    handleTileClick(event) {
        const developerName = event.currentTarget.dataset.type;
        this.selectedType = this.requestTypes.find((t) => t.developerName === developerName);
        this.resetForm();
    }

    handleBack() {
        this.selectedType = undefined;
        this.resetForm();
    }

    // One handler for every input: data-field says which value to store
    handleFieldChange(event) {
        const field = event.target.dataset.field;
        // lightning-input sends event.detail.value; a plain <select> only has event.target.value
        const value = event.detail && event.detail.value !== undefined ? event.detail.value : event.target.value;
        this.form = { ...this.form, [field]: value };
        this.confirmLong = false; // new dates or account: ask again on the next Download
    }

    // ---------- address change: State, then a City of that state
    stateOptions = stateNames().map((name) => ({ label: name, value: name }));

    get cityOptions() {
        return citiesOf(this.form.state).map((name) => ({ label: name, value: name }));
    }

    get noState() {
        return !this.form.state;
    }

    get cityPlaceholder() {
        return this.form.state ? 'Choose your city' : 'Choose the state first';
    }

    /** A new state clears a city that belongs to another state. */
    handleStateChange(event) {
        const state = event.detail.value;
        const city = isValidPlace(state, this.form.city) ? this.form.city : undefined;
        this.form = { ...this.form, state, city };
    }

    handleCityChange(event) {
        this.form = { ...this.form, city: event.detail.value };
    }

    handleOtpCodeChange(event) {
        this.otpCode = event.detail.value;
    }

    async handleSendCode() {
        this.errorMessage = undefined;
        try {
            const result = await sendOtp({ purpose: this.otpPurpose, previewAccountId: this.recordId });
            this.otpId = result.otpId;
            this.otpSentTo = 'We sent a 6-digit code to ' + result.sentTo + '. It is valid for ' + result.validMinutes + ' minutes.';
        } catch (error) {
            this.errorMessage = this.readError(error);
        }
    }

    async handleVerifyCode() {
        this.errorMessage = undefined;
        try {
            this.otpVerified = await verifyOtp({ otpId: this.otpId, code: this.otpCode });
            if (!this.otpVerified) {
                this.errorMessage = 'That code is not correct or has expired. You have 3 tries.';
            }
        } catch (error) {
            this.errorMessage = this.readError(error);
        }
    }

    // ---------- statement (instant PDF, no case)
    handlePeriodClick(event) {
        const months = Number(event.currentTarget.dataset.months);
        const from = new Date();
        from.setMonth(from.getMonth() - months);
        this.form = { ...this.form, period: months, statementFrom: isoDate(from), statementTo: isoDate(new Date()) };
        this.confirmLong = false;
    }

    /** Longer than 12 months: show the message and ask whether to create a request (no case yet). */
    askToCreateLongRequest() {
        this.errorMessage = undefined;
        this.confirmLong = true;
        this.focusConfirm = true;
    }

    /** Customer said Yes: create the Statement Request case (approval, then email) and show its number. */
    handleConfirmLong() {
        this.confirmLong = false;
        this.handleSubmit();
    }

    /** Customer said No: nothing is created; the form stays so the dates can be changed. */
    handleCancelLong() {
        this.confirmLong = false;
        this.errorMessage = undefined;
    }

    async handleDownload() {
        this.errorMessage = undefined;
        this.successMessage = undefined;
        const { financialAccountId, statementFrom, statementTo } = this.form;
        if (!financialAccountId || !statementFrom || !statementTo) {
            this.errorMessage = 'Choose an account and the From and To dates.';
            return;
        }
        if (this.statementDays > MAX_EMAIL_DAYS) {
            this.errorMessage = 'A statement by email can cover at most 5 years. Please choose a shorter period.';
            return;
        }
        if (this.isLongStatement) {
            this.askToCreateLongRequest(); // no download: ask first, a case is made only after "Yes"
            return;
        }
        this.isWorking = true;
        try {
            // Data + password from Apex and the PDF library, both at the same time
            const [statement, JsPdf] = await Promise.all([
                getStatement({ financialAccountId, fromDate: statementFrom, toDate: statementTo }),
                loadJsPdf(this)
            ]);
            const blob = buildStatementPdf(JsPdf, statement);
            this.startDownload(blob, statement.fileName);
            this.successMessage = 'Your statement is downloading. To open it, type your birth year followed by the last 4 digits of your registered mobile number (for example 19960001).';
        } catch (error) {
            const message = this.readError(error);
            if (message.includes('at most 12 months')) {
                this.askToCreateLongRequest(); // Apex counted the period as too long: same question
            } else {
                this.errorMessage = message;
            }
        } finally {
            this.isWorking = false;
        }
    }

    // Shows a "Download again" link and clicks it once after the next render (the file saves at once)
    startDownload(blob, fileName) {
        this.releaseDownload();
        this.download = { url: URL.createObjectURL(blob), fileName };
        this.clickDownload = true;
    }

    releaseDownload() {
        if (this.download) {
            URL.revokeObjectURL(this.download.url);
            this.download = undefined;
        }
    }

    renderedCallback() {
        if (this.focusConfirm) {
            const yes = this.template.querySelector('button.confirm-yes');
            if (yes) {
                this.focusConfirm = false;
                yes.focus(); // staging: keyboard focus goes to the question
            }
        }
        if (this.clickDownload) {
            const link = this.template.querySelector('a.download-link');
            if (link) {
                this.clickDownload = false;
                link.click();
            }
        }
    }

    disconnectedCallback() {
        this.releaseDownload();
    }

    async handleSubmit() {
        this.errorMessage = undefined;
        // Address change: show the field messages (required, 6-digit PIN) before anything goes to Apex.
        if (this.isAddressChange && !this.addressIsValid()) {
            this.errorMessage = 'Please fill in your new address: flat / house, street or area, state, city and a 6-digit PIN code.';
            return;
        }
        this.isWorking = true;
        // Only send the fields that have a value (empty strings and nulls are not valid Ids).
        // The request goes to Apex as JSON text (issue #77): on the LWR site an object parameter arrived empty.
        const input = { requestType: this.selectedType.developerName };
        const extras = { previewAccountId: this.recordId, otpId: this.otpId, ...this.form };
        // Address change: the 3 address lines become one street text (Apex and the case keep one Street field).
        if (extras.addressLine1 || extras.addressLine2) {
            extras.street = buildStreet(extras);
        }
        delete extras.addressLine1;
        delete extras.addressLine2;
        delete extras.landmark;
        Object.keys(extras).forEach((key) => {
            if (extras[key]) {
                input[key] = extras[key];
            }
        });
        try {
            const caseNumber = await raiseServiceRequestJson({ requestJson: JSON.stringify(input) });
            this.successMessage = this.isLongStatement
                ? 'Thank you. Your statement request has been created. Your case number is ' + caseNumber + '. Once our team approves it, the PDF is emailed to your registered email address. You can follow it under "My requests".'
                : 'Thank you. Your request ' + caseNumber + ' has been created. You can follow it under "My requests".';
            this.selectedType = undefined;
            this.resetForm();
        } catch (error) {
            this.errorMessage = this.readError(error);
        } finally {
            this.isWorking = false;
        }
    }

    /** True when every required address box is filled in correctly (each box also shows its own message). */
    addressIsValid() {
        const inputs = [...this.template.querySelectorAll('lightning-input[data-field], lightning-combobox.place')];
        const boxesOk = inputs.reduce((ok, input) => input.reportValidity() && ok, true);
        return boxesOk && isValidPlace(this.form.state, this.form.city);
    }

    resetForm() {
        this.form = {};
        this.otpId = undefined;
        this.otpSentTo = undefined;
        this.otpCode = '';
        this.otpVerified = false;
        this.errorMessage = undefined;
        this.confirmLong = false;
        this.releaseDownload();
        if (this.selectedType) {
            this.successMessage = undefined;
        }
    }

    readError(error) {
        return error && error.body && error.body.message ? error.body.message : 'Something went wrong. Please try again.';
    }
}
