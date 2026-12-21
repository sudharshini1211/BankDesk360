// App.jsx – Nexora Pay mobile app (Android, Capacitor). Renamed from "Nexora Bank" (11 Dec, user request).
// Screens: welcome → home → pay (→ confirm sheet) → processing → success / failed,
//          plus Nexora Pay (plan story PAY-QR): scan (camera) → pay a Nexora customer, and myqr (my QR code).
// Login and payments use the same code as the web version:
//   ../../react-app/salesforceAuth.js  (OAuth login with PKCE, token refresh)
//   ../../react-app/paymentsApi.js     (Apex REST /bd360/payments)
// Only the customer's OWN accounts come back from Salesforce; nothing here is mock data
// except the "recent payees" list, which is kept on this phone only.
import { useEffect, useRef, useState } from 'react';
import { App as CapApp } from '@capacitor/app';
import { StatusBar, Style } from '@capacitor/status-bar';
import { getAuth, login, logout, refreshAuth, getUserName } from '../../react-app/salesforceAuth.js';
import { getMyAccounts, makePayment } from '../../react-app/paymentsApi.js';
import { getMyPayInfo, findPayee, sendMoney } from '../../react-app/nexoraPayApi.js';
import { ScanScreen, MyQrScreen } from './NexoraPay.jsx';

// ---------- small helpers ----------
const inr = new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' });
const RECENT_KEY = 'nx_recent_payments';
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const reducedMotion = () => window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

/** "1,25,000.50" or "₹ 500" → 125000.5 (accept input loosely, Postel's law) */
function parseAmount(text) {
    const clean = String(text || '').replace(/[₹,\s]/g, '');
    return clean === '' ? 0 : Number(clean);
}

function greeting() {
    const hour = new Date().getHours();
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
}

function initials(name) {
    return String(name || '?').trim().split(/\s+/).slice(0, 2).map((w) => w[0]).join('').toUpperCase();
}

function loadRecent() {
    try {
        return JSON.parse(localStorage.getItem(RECENT_KEY)) || [];
    } catch {
        return [];
    }
}

function saveRecent(list) {
    localStorage.setItem(RECENT_KEY, JSON.stringify(list.slice(0, 10)));
}

/** Counts a number up from 0 when it appears (skipped for reduced motion). */
function useCountUp(target, active) {
    const [value, setValue] = useState(target);
    useEffect(() => {
        if (!active || reducedMotion()) {
            setValue(target);
            return undefined;
        }
        let frame;
        const start = performance.now();
        const step = (now) => {
            const t = Math.min(1, (now - start) / 700);
            const eased = 1 - Math.pow(1 - t, 3); // ease-out
            setValue(target * eased);
            if (t < 1) frame = requestAnimationFrame(step);
        };
        frame = requestAnimationFrame(step);
        return () => cancelAnimationFrame(frame);
    }, [target, active]);
    return value;
}

// ---------- the app ----------
export default function App() {
    const [auth, setAuth] = useState(getAuth());
    const [screen, setScreen] = useState(getAuth() ? 'home' : 'welcome');
    const [notice, setNotice] = useState('');
    const [name, setName] = useState('');
    const [accounts, setAccounts] = useState(null); // null = still loading
    const [selectedId, setSelectedId] = useState('');
    const [recent, setRecent] = useState(loadRecent());
    const [form, setForm] = useState({ payee: '', amount: '', note: '' });
    const [nexoraPayee, setNexoraPayee] = useState(null); // set after a Nexora Pay QR scan: pay another Nexora customer
    const [payInfo, setPayInfo] = useState(null);         // my QR codes + transfer limit (Nexora Pay)
    const [payInfoError, setPayInfoError] = useState('');
    const [result, setResult] = useState(null);
    const [failure, setFailure] = useState('');
    const screenRef = useRef(screen);
    screenRef.current = screen;

    const selected = (accounts || []).find((a) => a.financialAccountId === selectedId) || (accounts || [])[0];

    // Navy status bar with light icons; Android back button goes one screen back
    useEffect(() => {
        StatusBar.setBackgroundColor({ color: '#0A2540' }).catch(() => {});
        StatusBar.setStyle({ style: Style.Dark }).catch(() => {});
        const listener = CapApp.addListener('backButton', () => {
            const current = screenRef.current;
            if (['pay', 'success', 'failed', 'scan', 'myqr'].includes(current)) setScreen('home');
            else CapApp.exitApp();
        });
        return () => { listener.then((l) => l.remove()).catch(() => {}); };
    }, []);

    // After login: greeting name + accounts
    useEffect(() => {
        if (auth && screen === 'home' && accounts === null) {
            loadAccounts();
            getUserName(auth).then(setName);
        }
    }, [auth, screen]); // eslint-disable-line react-hooks/exhaustive-deps

    /** Runs an API call; on an expired token refreshes once and retries. */
    async function withAuth(call) {
        try {
            return await call(auth);
        } catch (error) {
            if (error.message !== 'SESSION_EXPIRED') throw error;
            const fresh = await refreshAuth();
            if (fresh) {
                setAuth(fresh);
                return call(fresh);
            }
            endSession('Your session has ended. Please log in again.');
            throw new Error('SESSION_ENDED');
        }
    }

    function endSession(message) {
        logout();
        setAuth(null);
        setAccounts(null);
        setNotice(message || '');
        setScreen('welcome');
    }

    async function loadAccounts() {
        try {
            const list = await withAuth(getMyAccounts);
            setAccounts(list);
            if (list.length && !list.some((a) => a.financialAccountId === selectedId)) {
                setSelectedId(list[0].financialAccountId);
            }
        } catch (error) {
            if (error.message !== 'SESSION_ENDED') {
                setAccounts([]);
                setNotice(error.message);
            }
        }
    }

    function startPayment(payee) {
        setNexoraPayee(null);
        setForm({ payee: payee || '', amount: '', note: '' });
        setScreen('pay');
    }

    // ---------- Nexora Pay ----------
    /** My accounts with QR codes and my transfer limit (loaded the first time it is needed). */
    async function loadPayInfo() {
        try {
            setPayInfoError('');
            const info = await withAuth(getMyPayInfo);
            setPayInfo(info);
            return info;
        } catch (error) {
            if (error.message !== 'SESSION_ENDED') setPayInfoError(error.message);
            return null;
        }
    }

    function openMyQr() {
        setScreen('myqr');
        loadPayInfo();
    }

    function openScan() {
        setScreen('scan');
        if (!payInfo) loadPayInfo(); // the transfer limit is needed on the amount screen
    }

    /** After a scan: pay this Nexora customer (the name and masked number come from Salesforce). */
    function startNexoraPayment(payee) {
        setNexoraPayee(payee);
        setForm({ payee: payee.displayName, amount: '', note: '' });
        setScreen('pay');
    }

    async function pay() {
        setScreen('processing');
        const amount = parseAmount(form.amount);
        try {
            // keep the processing animation on screen for at least 1.2 s so it can be read
            const call = nexoraPayee
                // Nexora Pay: Debit on my account + Credit on the other customer's account, one reference
                ? (a) => sendMoney(a, {
                    fromAccountId: selected.financialAccountId,
                    payId: nexoraPayee.payId,
                    amount,
                    note: form.note.trim()
                })
                : (a) => makePayment(a, {
                    financialAccountId: selected.financialAccountId,
                    amount,
                    payee: form.payee.trim(),
                    note: form.note.trim()
                });
            const [res] = await Promise.all([withAuth(call), wait(1200)]);
            if (nexoraPayee) res.transactionId = res.reference; // the receipt shows the shared Nexora Pay reference
            const entry = {
                payee: form.payee.trim(), amount, at: new Date().toISOString(), ref: res.transactionId,
                nexora: nexoraPayee || undefined // masked name + Pay ID only, so "Pay again" can pay them again
            };
            const list = [entry, ...recent];
            setRecent(list);
            saveRecent(list);
            setResult({ ...res, payee: form.payee.trim(), from: selected.name, at: new Date(), nexora: nexoraPayee });
            if (nexoraPayee) setPayInfo(null); // balances changed; reload My QR next time
            setAccounts((list2) => list2.map((a) => (a.financialAccountId === selected.financialAccountId
                ? { ...a, balance: res.newBalance } : a)));
            setScreen('success');
        } catch (error) {
            if (error.message === 'SESSION_ENDED') return;
            setFailure(error.message || 'Payment failed. Please try again.');
            setScreen('failed');
        }
    }

    if (!auth || screen === 'welcome') {
        return <Welcome notice={notice} onLogin={login} />;
    }

    return (
        <div className="app">
            {screen === 'home' && (
                <Home
                    name={name}
                    accounts={accounts}
                    selected={selected}
                    onSelect={setSelectedId}
                    recent={recent}
                    notice={notice}
                    onRefresh={() => { setNotice(''); setAccounts(null); loadAccounts(); }}
                    onPay={startPayment}
                    onPayNexora={startNexoraPayment}
                    onScan={openScan}
                    onMyQr={openMyQr}
                    onLogout={() => endSession('You have logged out safely.')}
                />
            )}
            {screen === 'scan' && (
                <ScanScreen
                    onBack={() => setScreen('home')}
                    onLookup={(text) => withAuth((a) => findPayee(a, text))}
                    onFound={startNexoraPayment}
                />
            )}
            {screen === 'myqr' && (
                <MyQrScreen
                    info={payInfo}
                    error={payInfoError}
                    selectedId={selected ? selected.financialAccountId : ''}
                    onSelect={setSelectedId}
                    onBack={() => setScreen('home')}
                />
            )}
            {screen === 'pay' && (
                <PayScreen
                    form={form}
                    setForm={setForm}
                    account={selected}
                    recent={recent}
                    nexoraPayee={nexoraPayee}
                    transferLimit={payInfo ? payInfo.transferLimit : null}
                    onBack={() => setScreen(nexoraPayee ? 'scan' : 'home')}
                    onPay={pay}
                />
            )}
            {screen === 'processing' && <Processing amount={parseAmount(form.amount)} payee={form.payee} />}
            {screen === 'success' && result && (
                <Success result={result} onDone={() => setScreen('home')}
                    onAgain={() => (result.nexora ? startNexoraPayment(result.nexora) : startPayment(result.payee))} />
            )}
            {screen === 'failed' && (
                <Failed message={failure} onBack={() => setScreen('home')} onRetry={() => setScreen('pay')} />
            )}
        </div>
    );
}

// ---------- screens ----------

function Logo({ size = 64 }) {
    return (
        <svg className="logo" width={size} height={size} viewBox="0 0 64 64" aria-hidden="true">
            <rect width="64" height="64" rx="16" fill="#163B63" />
            <path d="M17 46V18h6l18 19V18h6v28h-6L23 27v19z" fill="#F2B134" />
            <rect x="17" y="50" width="30" height="4" rx="2" fill="#00A6A6" />
        </svg>
    );
}

function Welcome({ notice, onLogin }) {
    const [busy, setBusy] = useState(false);
    return (
        <div className="welcome">
            <div className="welcome__glow" aria-hidden="true"></div>
            <div className="welcome__top">
                <div className="welcome__logo"><Logo size={84} /></div>
                <h1 className="welcome__name">Nexora <span>Pay</span></h1>
                <p className="welcome__tag">Scan a Nexora QR. Pay in seconds. Safely.</p>
                <ul className="pills">
                    <li style={{ '--i': 0 }}>📷 Scan &amp; pay</li>
                    <li style={{ '--i': 1 }}>⚡ Instant to any Nexora account</li>
                    <li style={{ '--i': 2 }}>🔒 Bank-grade security</li>
                </ul>
            </div>
            <div className="welcome__bottom">
                {notice && <p className="notice" role="status">{notice}</p>}
                <button className="btn btn_gold" disabled={busy} onClick={() => { setBusy(true); onLogin(); }}>
                    {busy ? <span className="spin" aria-hidden="true"></span> : null}
                    {busy ? 'Opening secure login…' : 'Log in securely'}
                </button>
                <p className="welcome__small">Use your Nexora Net Banking username and password.</p>
                <p className="welcome__demo">Nexora Pay by Nexora Bank · demo app · synthetic data · Nexora Bank is fictional</p>
            </div>
        </div>
    );
}

function Home({ name, accounts, selected, onSelect, recent, notice, onRefresh, onPay, onPayNexora, onScan, onMyQr, onLogout }) {
    const [showBalance, setShowBalance] = useState(false);
    const balance = useCountUp(selected ? selected.balance : 0, showBalance);
    const payees = [...new Map(recent.map((r) => [r.payee.toLowerCase(), r])).values()].slice(0, 6);

    return (
        <div className="screen screen_enter">
            <header className="top">
                <div className="top__row">
                    <div className="avatar" aria-hidden="true">{initials(name || 'N B')}</div>
                    <div className="top__hello">
                        <span>{greeting()},</span>
                        <strong>{name || 'Welcome back'}</strong>
                    </div>
                    <button className="icon-btn" onClick={onLogout} aria-label="Log out">
                        <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true"><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4" /><path d="M16 17l5-5-5-5" /><path d="M21 12H9" /></svg>
                    </button>
                </div>

                {/* Balance card (glass panel on the navy header) */}
                {accounts === null ? (
                    <div className="balance-card skeleton" aria-busy="true" aria-label="Loading your account">
                        <span className="sk sk_line"></span><span className="sk sk_big"></span><span className="sk sk_line short"></span>
                    </div>
                ) : selected ? (
                    <div className="balance-card">
                        <div className="balance-card__row">
                            <span className="balance-card__label">{selected.name}</span>
                            <button className="icon-btn small" onClick={onRefresh} aria-label="Refresh balance">
                                <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true"><path d="M21 12a9 9 0 1 1-3-6.7L21 8" /><path d="M21 3v5h-5" /></svg>
                            </button>
                        </div>
                        <span className="balance-card__caption">Available balance</span>
                        <button className="balance" onClick={() => setShowBalance(!showBalance)}
                            aria-label={showBalance ? 'Hide balance' : 'Show balance'}>
                            <span className={'balance__value' + (showBalance ? ' shown' : '')}>
                                {showBalance ? inr.format(balance) : '₹ • • • • • •'}
                            </span>
                            <span className="balance__eye">{showBalance ? 'Hide' : 'Show'}</span>
                        </button>
                        {accounts.length > 1 && (
                            <select className="account-select" value={selected.financialAccountId}
                                onChange={(e) => onSelect(e.target.value)} aria-label="Choose account">
                                {accounts.map((a) => <option key={a.financialAccountId} value={a.financialAccountId}>{a.name}</option>)}
                            </select>
                        )}
                    </div>
                ) : (
                    <div className="balance-card"><span className="balance-card__label">No account found for this login.</span></div>
                )}
            </header>

            <main className="body">
                {notice && <p className="notice notice_light" role="status">{notice}</p>}

                {/* Most used task first and one tap away: Send money */}
                <button className="pay-hero" onClick={() => onPay('')} disabled={!selected}>
                    <span className="pay-hero__icon" aria-hidden="true">
                        <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2"><path d="M22 2L11 13" /><path d="M22 2l-7 20-4-9-9-4 20-7z" /></svg>
                    </span>
                    <span className="pay-hero__text"><strong>Send money</strong><small>To anyone, instantly</small></span>
                    <span className="pay-hero__arrow" aria-hidden="true">›</span>
                </button>

                {/* Nexora Pay: scan another Nexora customer's QR, or show mine */}
                <div className="quick">
                    <button className="quick__btn" onClick={onScan} disabled={!selected}>
                        <span className="quick__icon" aria-hidden="true">
                            <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><path d="M3 7V5a2 2 0 0 1 2-2h2M17 3h2a2 2 0 0 1 2 2v2M21 17v2a2 2 0 0 1-2 2h-2M7 21H5a2 2 0 0 1-2-2v-2" /><path d="M7 12h10" /></svg>
                        </span>
                        <strong>Scan &amp; Pay</strong>
                        <small>Any Nexora QR</small>
                    </button>
                    <button className="quick__btn" onClick={onMyQr} disabled={!selected}>
                        <span className="quick__icon gold" aria-hidden="true">
                            <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><rect x="3" y="3" width="7" height="7" rx="1" /><rect x="14" y="3" width="7" height="7" rx="1" /><rect x="3" y="14" width="7" height="7" rx="1" /><path d="M14 14h3v3h-3zM20 14v.01M14 20h.01M17 20h4v-3" /></svg>
                        </span>
                        <strong>My QR</strong>
                        <small>Get paid</small>
                    </button>
                </div>

                <section>
                    <h2 className="section-title">Pay again</h2>
                    {payees.length === 0 ? (
                        <p className="empty">People you pay will show up here.</p>
                    ) : (
                        <div className="payees">
                            {payees.map((p, i) => (
                                <button key={p.payee} className="payee" style={{ '--i': i }}
                                    onClick={() => (p.nexora ? onPayNexora(p.nexora) : onPay(p.payee))}>
                                    <span className="payee__avatar">{initials(p.payee)}</span>
                                    <span className="payee__name">{p.payee}</span>
                                </button>
                            ))}
                        </div>
                    )}
                </section>

                <section>
                    <h2 className="section-title">Recent payments <small>on this phone</small></h2>
                    {recent.length === 0 ? (
                        <p className="empty">No payments yet. Tap “Send money” to make your first one.</p>
                    ) : (
                        <ul className="history">
                            {recent.slice(0, 6).map((r, i) => (
                                <li key={r.ref || r.at} className="history__row" style={{ '--i': i }}>
                                    <span className="payee__avatar small">{initials(r.payee)}</span>
                                    <span className="history__text">
                                        <strong>{r.payee}</strong>
                                        <small>{new Date(r.at).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })}</small>
                                    </span>
                                    <span className="history__amount">− {inr.format(r.amount)}</span>
                                </li>
                            ))}
                        </ul>
                    )}
                </section>

                <p className="safety">🔒 Nexora Bank never asks for your password or OTP.</p>
            </main>
        </div>
    );
}

function PayScreen({ form, setForm, account, recent, nexoraPayee, transferLimit, onBack, onPay }) {
    const [error, setError] = useState('');
    const [shake, setShake] = useState(false);
    const [confirming, setConfirming] = useState(false);
    const amount = parseAmount(form.amount);
    const update = (field) => (e) => { setForm({ ...form, [field]: e.target.value }); setError(''); };
    const addAmount = (plus) => { setForm({ ...form, amount: String(amount + plus) }); setError(''); };
    const suggestions = [...new Set(recent.map((r) => r.payee))].filter((p) => form.payee && p.toLowerCase().startsWith(form.payee.toLowerCase()) && p !== form.payee).slice(0, 3);

    function fail(message) {
        setError(message);
        setShake(true);
        setTimeout(() => setShake(false), 320);
    }

    function review() {
        if (!form.payee.trim()) return fail('Please enter who you are paying.');
        if (!(amount > 0) || Number.isNaN(amount)) return fail('Please enter an amount more than zero.');
        if (nexoraPayee && transferLimit && amount > transferLimit) {
            return fail(`A single Nexora Pay transfer can be up to ${inr.format(transferLimit).replace('.00', '')}.`);
        }
        if (account && amount > account.balance) return fail('This is more than your available balance.');
        setConfirming(true);
    }

    return (
        <div className="screen screen_slide">
            <header className="bar">
                <button className="icon-btn dark" onClick={onBack} aria-label="Back">
                    <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" aria-hidden="true"><path d="M15 18l-6-6 6-6" /></svg>
                </button>
                <h1>{nexoraPayee ? 'Pay with Nexora Pay' : 'Send money'}</h1>
            </header>

            <main className="pay">
                {account && (
                    <div className="from-chip">
                        <span>From</span><strong>{account.name}</strong>
                        <small>Balance {inr.format(account.balance)}</small>
                    </div>
                )}

                {nexoraPayee ? (
                    // After a scan the receiver is fixed: only what Salesforce returned (masked)
                    <div className="nexora-payee">
                        <span className="payee__avatar">{initials(nexoraPayee.displayName)}</span>
                        <span className="nexora-payee__text">
                            <strong>{nexoraPayee.displayName}</strong>
                            <small>{nexoraPayee.accountType} · {nexoraPayee.maskedNumber} · Nexora Bank</small>
                        </span>
                        <span className="nexora-payee__badge">✓ Verified</span>
                    </div>
                ) : (
                    <label className="field">Pay to
                        <input value={form.payee} onChange={update('payee')} maxLength={80}
                            placeholder="Name, shop or biller" autoComplete="off" />
                    </label>
                )}
                {!nexoraPayee && suggestions.length > 0 && (
                    <div className="suggest">
                        {suggestions.map((s) => <button key={s} onClick={() => setForm({ ...form, payee: s })}>{s}</button>)}
                    </div>
                )}

                <label className={'amount' + (shake ? ' shake' : '')}>
                    <span className="amount__label">Amount</span>
                    <span className="amount__row">
                        <span className="amount__rupee">₹</span>
                        <input value={form.amount} onChange={update('amount')} inputMode="decimal"
                            placeholder="0" aria-label="Amount in rupees"
                            style={{ width: `${Math.max(1, form.amount.length) + 0.6}ch` }} />
                    </span>
                    {amount > 0 && !Number.isNaN(amount) && <span className="amount__words">{inr.format(amount)}</span>}
                </label>
                <div className="chips">
                    {[100, 500, 1000, 2000].map((n) => (
                        <button key={n} onClick={() => addAmount(n)}>+ {inr.format(n).replace('.00', '')}</button>
                    ))}
                </div>

                <label className="field">Note (optional)
                    <input value={form.note} onChange={update('note')} maxLength={100} placeholder="What is it for?" />
                </label>

                {error && <p className="error" role="alert">{error}</p>}
            </main>

            <footer className="sticky">
                <button className="btn btn_teal" onClick={review}>Continue</button>
            </footer>

            {confirming && (
                <ConfirmSheet
                    amount={amount}
                    payee={nexoraPayee ? `${nexoraPayee.displayName} · ${nexoraPayee.maskedNumber}` : form.payee.trim()}
                    note={form.note.trim()}
                    account={account}
                    onClose={() => setConfirming(false)}
                    onConfirm={onPay}
                />
            )}
        </div>
    );
}

function ConfirmSheet({ amount, payee, note, account, onClose, onConfirm }) {
    return (
        <div className="sheet-backdrop" onClick={onClose}>
            <div className="sheet" role="dialog" aria-modal="true" aria-label="Confirm payment" onClick={(e) => e.stopPropagation()}>
                <span className="sheet__handle" aria-hidden="true"></span>
                <div className="sheet__who">
                    <span className="payee__avatar big">{initials(payee)}</span>
                    <span>Paying <strong>{payee}</strong></span>
                </div>
                <div className="sheet__amount">{inr.format(amount)}</div>
                <dl className="sheet__details">
                    <div><dt>From</dt><dd>{account ? account.name : ''}</dd></div>
                    {note && <div><dt>Note</dt><dd>{note}</dd></div>}
                </dl>
                <SwipeToPay label={`Swipe to pay ${inr.format(amount)}`} onDone={onConfirm} />
                <button className="link" onClick={onClose}>Cancel</button>
            </div>
        </div>
    );
}

/** Slide the knob to the end to pay. Tap or Enter on the knob also works (accessibility). */
function SwipeToPay({ label, onDone }) {
    const trackRef = useRef(null);
    const [x, setX] = useState(0);
    const [dragging, setDragging] = useState(false);
    const [done, setDone] = useState(false);
    const start = useRef(0);
    const KNOB = 56;

    const max = () => (trackRef.current ? trackRef.current.offsetWidth - KNOB - 8 : 240);

    function finish() {
        setDone(true);
        setX(max());
        setTimeout(onDone, 250);
    }

    function down(e) {
        if (done) return;
        setDragging(true);
        start.current = e.clientX - x;
        e.currentTarget.setPointerCapture(e.pointerId);
    }

    function move(e) {
        if (!dragging) return;
        setX(Math.max(0, Math.min(max(), e.clientX - start.current)));
    }

    function up() {
        if (!dragging) return;
        setDragging(false);
        if (x > max() * 0.85) finish();
        else setX(0); // springs back (CSS transition with overshoot)
    }

    return (
        <div className={'swipe' + (done ? ' swipe_done' : '')} ref={trackRef}>
            <span className="swipe__fill" style={{ width: x + KNOB + 4 }} aria-hidden="true"></span>
            <span className="swipe__label" style={{ opacity: Math.max(0, 1 - x / 160) }}>{label}</span>
            <button
                className={'swipe__knob' + (dragging ? ' dragging' : '')}
                style={{ transform: `translateX(${x}px)` }}
                onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up}
                onClick={() => { if (!dragging && x === 0 && !done) finish(); }}
                aria-label={label}
            >
                {done ? '✓' : '»'}
            </button>
        </div>
    );
}

function Processing({ amount, payee }) {
    return (
        <div className="state state_navy" role="status" aria-live="polite">
            <div className="rings" aria-hidden="true">
                <span></span><span></span><span></span>
                <div className="rings__core"><Logo size={56} /></div>
            </div>
            <h1>Paying {inr.format(amount)}</h1>
            <p>to {payee}</p>
            <p className="state__hint">Securely processing… please don’t close the app</p>
        </div>
    );
}

function Success({ result, onDone, onAgain }) {
    return (
        <div className="state state_success" role="status" aria-live="polite">
            <div className="tick" aria-hidden="true">
                <span className="tick__ripple"></span>
                <svg viewBox="0 0 52 52" width="104" height="104">
                    <circle className="tick__circle" cx="26" cy="26" r="24" fill="none" />
                    <path className="tick__check" fill="none" d="M14 27l8 8 16-17" />
                </svg>
            </div>
            <h1 className="pop">{inr.format(result.amount)}</h1>
            <p className="pop delay1">{result.nexora ? 'sent to' : 'paid to'} <strong>{result.payee}</strong>
                {result.nexora ? <> · {result.nexora.maskedNumber}</> : null}</p>
            <div className="receipt pop delay2">
                <div><span>Reference</span><strong>{result.transactionId}</strong></div>
                <div><span>From</span><strong>{result.from}</strong></div>
                <div><span>New balance</span><strong>{inr.format(result.newBalance)}</strong></div>
                <div><span>Date</span><strong>{result.at.toLocaleString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })}</strong></div>
            </div>
            <div className="state__actions pop delay3">
                <button className="btn btn_outline" onClick={onAgain}>Pay again</button>
                <button className="btn btn_teal" onClick={onDone}>Done</button>
            </div>
        </div>
    );
}

function Failed({ message, onBack, onRetry }) {
    return (
        <div className="state state_failed" role="alert">
            <div className="cross" aria-hidden="true">!</div>
            <h1>Payment not completed</h1>
            <p>{message}</p>
            <p className="state__hint">Check your balance on the home screen before trying again.</p>
            <div className="state__actions">
                <button className="btn btn_outline" onClick={onBack}>Home</button>
                <button className="btn btn_teal" onClick={onRetry}>Try again</button>
            </div>
        </div>
    );
}
