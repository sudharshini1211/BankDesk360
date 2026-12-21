// nexoraPayApi.js
// Calls the NexoraPayRestService Apex REST endpoint (Nexora Pay: customer-to-customer transfers by QR code).
// Same style as paymentsApi.js; works in the web runner and in the Android app.

const PATH = '/services/apexrest/bd360/nexorapay';

async function call(auth, method, { query, body } = {}) {
    const res = await fetch(auth.baseUrl + PATH + (query || ''), {
        method,
        headers: {
            Authorization: `Bearer ${auth.accessToken}`,
            'Content-Type': 'application/json'
        },
        body: body ? JSON.stringify(body) : undefined
    });
    if (res.status === 401) throw new Error('SESSION_EXPIRED');
    const data = await res.json();
    if (!res.ok) throw new Error(data.error || 'Nexora Pay did not answer. Please try again.');
    return data;
}

// -> { accounts: [{ financialAccountId, name, accountType, maskedNumber, payId, qrText, balance }],
//      transferLimit, transferLimitText }
export function getMyPayInfo(auth) {
    return call(auth, 'GET');
}

// Scanned QR text or a typed Pay ID -> { payId, displayName, maskedNumber, accountType }
export async function findPayee(auth, payIdOrQrText) {
    const data = await call(auth, 'GET', { query: '?payId=' + encodeURIComponent(payIdOrQrText) });
    return data.payee;
}

// -> { status, reference, transactionId, amount, newBalance, payeeName, payeeMaskedNumber, message }
export function sendMoney(auth, { fromAccountId, payId, amount, note }) {
    return call(auth, 'POST', { body: { fromAccountId, payId, amount: Number(amount), note } });
}
