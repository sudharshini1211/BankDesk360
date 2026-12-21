// nxStateCity - "State" then "City" dropdowns for an Indian address (user request 10 Dec).
// The city list depends on the chosen state; changing the state clears a city that does not belong to it.
// The lists come from c/nxIndiaPlaces (generated from scripts/data/india-states-cities.json); Apex
// IndiaPlaces.isValid checks the same pair again before anything is saved.
//
// Used in two ways:
//   - In a screen flow: the "state" / "city" properties are read and written by the flow
//     (FlowAttributeChangeEvent), and validate() stops "Next" when "required" is on and something is missing.
//   - Inside another LWC: listen to the "placechange" event (detail: { state, city }).
import { LightningElement, api } from 'lwc';
import { FlowAttributeChangeEvent } from 'lightning/flowSupport';
import { stateNames, citiesOf, isValidPlace } from 'c/nxIndiaPlaces';

const toOptions = (names) => names.map((name) => ({ label: name, value: name }));

export default class NxStateCity extends LightningElement {
    @api required = false;

    // The values are kept in private fields: a component must not overwrite its own @api properties.
    selectedState;
    selectedCity;

    @api
    get state() {
        return this.selectedState;
    }
    set state(value) {
        this.selectedState = value;
    }

    @api
    get city() {
        return this.selectedCity;
    }
    set city(value) {
        this.selectedCity = value;
    }

    stateOptions = toOptions(stateNames());

    get cityOptions() {
        return toOptions(citiesOf(this.state));
    }

    get noState() {
        return !this.state;
    }

    get cityPlaceholder() {
        return this.state ? 'Choose your city' : 'Choose the state first';
    }

    handleState(event) {
        this.selectedState = event.detail.value;
        if (!isValidPlace(this.selectedState, this.selectedCity)) {
            this.selectedCity = null; // the old city belongs to another state
        }
        this.notify();
    }

    handleCity(event) {
        this.selectedCity = event.detail.value;
        this.notify();
    }

    /** Tell the flow (if any) and the parent component about the new values. */
    notify() {
        this.dispatchEvent(new FlowAttributeChangeEvent('state', this.state));
        this.dispatchEvent(new FlowAttributeChangeEvent('city', this.city));
        this.dispatchEvent(new CustomEvent('placechange', { detail: { state: this.state, city: this.city } }));
    }

    /** Called by the flow when the user presses Next. */
    @api
    validate() {
        if (this.required && !isValidPlace(this.state, this.city)) {
            return { isValid: false, errorMessage: 'Please choose your state and then your city.' };
        }
        return { isValid: true };
    }
}
