// Test shell: on /callback swap the login code for a token, then show the payment screen.
import { useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import PaymentScreen from '../../react-app/PaymentScreen.jsx';
import { handleCallback } from '../../react-app/salesforceAuth.js';

function App() {
    const onCallback = window.location.pathname === '/callback';
    const [ready, setReady] = useState(!onCallback);
    const [error, setError] = useState('');

    useEffect(() => {
        if (!onCallback) return;
        handleCallback()
            .then(() => { window.history.replaceState({}, '', '/'); setReady(true); })
            .catch((e) => setError(e.message));
    }, []); // eslint-disable-line react-hooks/exhaustive-deps

    if (error) return <p className="error">{error} <a href="/">Back</a></p>;
    if (!ready) return <p>Signing you in…</p>;
    return (
        <div>
            <PaymentScreen />
            <p className="note">Demo with synthetic data – Nexora Bank (fictional)</p>
        </div>
    );
}

// No StrictMode: it would run the one-time callback twice and the second token call would fail.
createRoot(document.getElementById('root')).render(<App />);
