// PaymentScreen.jsx
// Nexora Bank "Make a Payment" screen (React web).
// For React Native: swap div/input/button/select for View/TextInput/
// Pressable/Picker; the logic stays the same.

import { useEffect, useState } from 'react';
import { getAuth, login, logout } from './salesforceAuth';
import { getMyAccounts, makePayment } from './paymentsApi';

const inr = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' });

export default function PaymentScreen() {
    const auth = getAuth();
    const [accounts, setAccounts] = useState([]);
    const [form, setForm] = useState({ financialAccountId: '', payee: '', amount: '', note: '' });
    const [step, setStep] = useState('form'); // form -> confirm -> done
    const [error, setError] = useState('');
    const [paying, setPaying] = useState(false);
    const [result, setResult] = useState(null);

    async function loadAccounts() {
        try {
            const list = await getMyAccounts(auth);
            setAccounts(list);
            if (list.length === 1) setForm((f) => ({ ...f, financialAccountId: list[0].financialAccountId }));
        } catch (e) {
            handleError(e);
        }
    }

    useEffect(() => { if (auth) loadAccounts(); }, []); // eslint-disable-line react-hooks/exhaustive-deps

    function handleError(e) {
        if (e.message === 'SESSION_EXPIRED') { logout(); login(); return; }
        setError(e.message);
    }

    const selected = accounts.find((a) => a.financialAccountId === form.financialAccountId);
    const update = (field) => (e) => { setForm({ ...form, [field]: e.target.value }); setError(''); };

    function review() {
        const amount = Number(form.amount);
        if (!form.financialAccountId) return setError('Please choose an account.');
        if (!form.payee.trim()) return setError('Please enter who you are paying.');
        if (!(amount > 0)) return setError('Amount must be more than zero.');
        if (selected && amount > selected.balance) return setError('Amount is more than your available balance.');
        setStep('confirm');
    }

    async function pay() {
        setPaying(true);
        setError('');
        try {
            const res = await makePayment(auth, form);
            setResult(res);
            setStep('done');
            loadAccounts(); // refresh balances
        } catch (e) {
            handleError(e);
        } finally {
            setPaying(false);
        }
    }

    if (!auth) {
        return <button onClick={login}>Log in to Nexora Bank</button>;
    }

    return (
        <div className="payment-card">
            <h2>Make a Payment</h2>

            {step === 'form' && (
                <>
                    <label>Pay from
                        <select value={form.financialAccountId} onChange={update('financialAccountId')}>
                            <option value="">Choose your account</option>
                            {accounts.map((a) => (
                                <option key={a.financialAccountId} value={a.financialAccountId}>{a.name}</option>
                            ))}
                        </select>
                    </label>
                    {selected && <small>Available balance: {inr.format(selected.balance)}</small>}
                    <label>Pay to<input value={form.payee} onChange={update('payee')} maxLength={80} /></label>
                    <label>Amount (INR)
                        <input type="number" min="1" step="0.01" inputMode="decimal"
                               value={form.amount} onChange={update('amount')} />
                    </label>
                    <label>Note (optional)<input value={form.note} onChange={update('note')} maxLength={100} /></label>
                    <button onClick={review}>Review payment</button>
                </>
            )}

            {step === 'confirm' && (
                <>
                    <p>From: <b>{selected?.name}</b></p>
                    <p>To: <b>{form.payee}</b></p>
                    <p>Amount: <b>{inr.format(Number(form.amount))}</b></p>
                    <button onClick={() => setStep('form')} disabled={paying}>Back</button>
                    <button onClick={pay} disabled={paying}>
                        {paying ? 'Paying...' : `Pay ${inr.format(Number(form.amount))}`}
                    </button>
                </>
            )}

            {step === 'done' && result && (
                <>
                    <p>✅ {result.message}</p>
                    <p>New balance: {inr.format(result.newBalance)}</p>
                    <small>Reference: {result.transactionId}</small>
                    <button onClick={() => {
                        setForm({ ...form, payee: '', amount: '', note: '' });
                        setResult(null);
                        setStep('form');
                    }}>Make another payment</button>
                </>
            )}

            {error && <p className="error">{error}</p>}
        </div>
    );
}
