// paymentsApi.js
// Calls the PaymentRestService Apex REST endpoint.
// Works the same in React (web) and React Native.

const PATH = '/services/apexrest/bd360/payments';

async function call(auth, method, body) {
    const res = await fetch(auth.baseUrl + PATH, {
        method,
        headers: {
            Authorization: `Bearer ${auth.accessToken}`,
            'Content-Type': 'application/json'
        },
        body: body ? JSON.stringify(body) : undefined
    });
    if (res.status === 401) throw new Error('SESSION_EXPIRED');
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || 'Payment failed. Please try again.');
    return data;
}

// -> [{ financialAccountId, name, balance }]
export async function getMyAccounts(auth) {
    const data = await call(auth, 'GET');
    return data.accounts;
}

// -> { status, transactionId, amount, newBalance, message }
export function makePayment(auth, { financialAccountId, amount, payee, note }) {
    return call(auth, 'POST', { financialAccountId, amount: Number(amount), payee, note });
}
