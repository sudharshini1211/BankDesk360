// nexoraFormat - small shared helpers for money and text (Nexora design rules principles 16 and 18).
//   formatInr(125000)        -> "₹1,25,000.00"   (Indian digit grouping, Miller's law)
//   parseAmount(' ₹1,25,000') -> 125000           (accept loosely, Postel's law; NaN when not a number)
//   greetingFor(new Date())  -> "Good morning" / "Good afternoon" / "Good evening"

const INR = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR', minimumFractionDigits: 2, maximumFractionDigits: 2 });
const INR_WHOLE = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR', maximumFractionDigits: 0 });

/** Money in rupees with Indian grouping. whole = true drops the paise (₹1,25,000). */
export function formatInr(value, whole) {
    const number = Number(value) || 0;
    return (whole ? INR_WHOLE : INR).format(number);
}

/** Read an amount typed by a person: spaces, commas and the ₹ sign are allowed. */
export function parseAmount(text) {
    if (text === null || text === undefined) {
        return NaN;
    }
    const cleaned = String(text).replace(/[₹,\s]/g, '').replace(/^rs\.?/i, '');
    if (cleaned === '' || !/^\d+(\.\d{1,2})?$/.test(cleaned)) {
        return NaN;
    }
    return Number(cleaned);
}

/** Greeting for the time of day. */
export function greetingFor(date) {
    const hour = (date || new Date()).getHours();
    if (hour < 12) {
        return 'Good morning';
    }
    return hour < 17 ? 'Good afternoon' : 'Good evening';
}
