// Entry point: on /callback finish the login (swap the code for a token), then show the app.
import { useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import App from './App.jsx';
import './styles.css';
import { handleCallback } from '../../react-app/salesforceAuth.js';

function Root() {
    const onCallback = window.location.pathname === '/callback';
    const [ready, setReady] = useState(!onCallback);
    const [error, setError] = useState('');

    useEffect(() => {
        if (!onCallback) return;
        handleCallback()
            .then(() => { window.history.replaceState({}, '', '/'); setReady(true); })
            .catch((e) => setError(e.message));
    }, []); // eslint-disable-line react-hooks/exhaustive-deps

    if (error) {
        return (
            <div className="state state_failed">
                <div className="cross" aria-hidden="true">!</div>
                <h1>Login did not finish</h1>
                <p>{error}</p>
                <div className="state__actions"><a className="btn btn_teal" style={{ textDecoration: "none" }} href="/">Back</a></div>
            </div>
        );
    }
    if (!ready) {
        return (
            <div className="state state_navy" role="status">
                <div className="rings" aria-hidden="true"><span></span><span></span><span></span></div>
                <p>Signing you in securely…</p>
            </div>
        );
    }
    return <App />;
}

// No StrictMode: it would run the one-time callback twice and the second token call would fail.
createRoot(document.getElementById('root')).render(<Root />);
