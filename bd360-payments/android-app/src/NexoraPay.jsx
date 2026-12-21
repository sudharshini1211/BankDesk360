// NexoraPay.jsx – Nexora Pay screens (plan story PAY-QR, 11 Dec 2026).
//   QrCode     : draws a QR code as one SVG path (open-source qrcode-generator, MIT)
//   MyQrScreen : "My QR" – the QR of the chosen account; other Nexora customers scan it to pay you
//   ScanScreen : "Scan & Pay" – opens the back camera, reads a Nexora Pay QR (open-source jsQR, Apache-2.0)
//                and asks Salesforce who it belongs to. Typing the Pay ID works too (no camera needed).
// The QR holds only the account's Pay ID (nexorapay://pay?id=NXPAY-XXXXXXXX), never the account number.
import { useEffect, useMemo, useRef, useState } from 'react';
import qrcode from 'qrcode-generator';
import jsQR from 'jsqr';

const QR_TEXT = /^nexorapay:\/\/pay\?id=/i;
const PAY_ID = /^nxpay-/i;

/** QR code as one SVG path with the Nexora mark in the middle (error level H still reads with it covered). */
export function QrCode({ text, label }) {
    const { size, path } = useMemo(() => {
        const qr = qrcode(0, 'H');
        qr.addData(String(text || ''));
        qr.make();
        const count = qr.getModuleCount();
        const quiet = 4; // white border required by the QR standard
        let d = '';
        for (let row = 0; row < count; row += 1) {
            for (let col = 0; col < count; col += 1) {
                if (qr.isDark(row, col)) d += `M${col + quiet} ${row + quiet}h1v1h-1z`;
            }
        }
        return { size: count + quiet * 2, path: d };
    }, [text]);
    const box = Math.round(size * 0.22);
    const start = (size - box) / 2;
    return (
        <svg className="qr" viewBox={`0 0 ${size} ${size}`} role="img" aria-label={label} shapeRendering="crispEdges">
            <rect width={size} height={size} fill="#FFFFFF" />
            <path d={path} fill="#0A2540" />
            <rect x={start} y={start} width={box} height={box} rx="1.5" fill="#0A2540" stroke="#FFFFFF" strokeWidth="0.8" />
            <text x={size / 2} y={size / 2 + box * 0.28} textAnchor="middle" fontSize={box * 0.75} fontWeight="700"
                fill="#F2B134" fontFamily="Inter, Arial, sans-serif">N</text>
        </svg>
    );
}

function BackBar({ title, onBack }) {
    return (
        <header className="bar">
            <button className="icon-btn dark" onClick={onBack} aria-label="Back">
                <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" aria-hidden="true"><path d="M15 18l-6-6 6-6" /></svg>
            </button>
            <h1>{title}</h1>
        </header>
    );
}

/** My QR: show it to the person who pays you. */
export function MyQrScreen({ info, selectedId, onSelect, onBack, error }) {
    const [copied, setCopied] = useState(false);
    const accounts = info ? info.accounts : [];
    const account = accounts.find((a) => a.financialAccountId === selectedId) || accounts[0];

    async function copy() {
        try {
            await navigator.clipboard.writeText(account.payId);
            setCopied(true);
            setTimeout(() => setCopied(false), 1800);
        } catch {
            setCopied(false);
        }
    }

    return (
        <div className="screen screen_slide">
            <BackBar title="My Nexora Pay QR" onBack={onBack} />
            <main className="pay myqr">
                {error && <p className="error" role="alert">{error}</p>}
                {!info && !error && (
                    <div className="qr-card skeleton-card" aria-busy="true" aria-label="Loading your QR code"></div>
                )}
                {account && (
                    <>
                        {accounts.length > 1 && (
                            <select className="account-select light" value={account.financialAccountId}
                                onChange={(e) => onSelect(e.target.value)} aria-label="Choose account">
                                {accounts.map((a) => (
                                    <option key={a.financialAccountId} value={a.financialAccountId}>{a.name} {a.maskedNumber}</option>
                                ))}
                            </select>
                        )}
                        <div className="qr-card">
                            <QrCode text={account.qrText} label={`Nexora Pay QR code for ${account.name} ${account.maskedNumber}`} />
                            <strong className="qr-card__name">{account.name}</strong>
                            <span className="qr-card__number">{account.accountType} · {account.maskedNumber}</span>
                            <span className="qr-card__payid">{account.payId}</span>
                        </div>
                        <p className="hint">Ask the other Nexora Bank customer to open Nexora Pay and tap <strong>Scan &amp; Pay</strong>. Your account number is not in the code.</p>
                        <button className="btn btn_outline" onClick={copy}>{copied ? '✓ Pay ID copied' : 'Copy Pay ID'}</button>
                    </>
                )}
                {info && !account && <p className="empty">You have no active Nexora Bank account for Nexora Pay yet.</p>}
            </main>
        </div>
    );
}

/** Scan & Pay: live camera; stops the camera as soon as a Nexora Pay code is found. */
export function ScanScreen({ onBack, onLookup, onFound }) {
    const videoRef = useRef(null);
    const canvasRef = useRef(null);
    const busy = useRef(false);
    const handleRef = useRef(null);
    const cameraOn = useRef(false); // true while the camera is streaming
    const [status, setStatus] = useState('starting'); // starting | scanning | checking | nocamera
    const [message, setMessage] = useState('');
    const [typed, setTyped] = useState('');

    /** A code was read (or typed): check it is a Nexora Pay code, then ask Salesforce who it belongs to. */
    async function handleText(text) {
        const value = String(text || '').trim();
        if (busy.current) return;
        if (!QR_TEXT.test(value) && !PAY_ID.test(value)) {
            setMessage('This is not a Nexora Pay QR code. Nexora Pay works only between Nexora Bank accounts.');
            return;
        }
        busy.current = true;
        setStatus('checking');
        setMessage('');
        if (navigator.vibrate) navigator.vibrate(40);
        try {
            const payee = await onLookup(value);
            onFound(payee);
        } catch (error) {
            if (error.message === 'SESSION_ENDED') return;
            setMessage(error.message);
            setStatus(cameraOn.current ? 'scanning' : 'nocamera');
            setTimeout(() => { busy.current = false; }, 1500); // do not read the same bad code again at once
        }
    }
    handleRef.current = handleText;

    useEffect(() => {
        let stream;
        let frame;
        let stopped = false;

        function tick() {
            if (stopped) return;
            const video = videoRef.current;
            const canvas = canvasRef.current;
            if (video && canvas && video.readyState >= 2 && video.videoWidth && !busy.current) {
                // a smaller picture is enough for a QR code and keeps the phone fast
                const width = 480;
                const height = Math.round((video.videoHeight * width) / video.videoWidth);
                canvas.width = width;
                canvas.height = height;
                const ctx = canvas.getContext('2d', { willReadFrequently: true });
                ctx.drawImage(video, 0, 0, width, height);
                const picture = ctx.getImageData(0, 0, width, height);
                const code = jsQR(picture.data, width, height, { inversionAttempts: 'dontInvert' });
                if (code && code.data) handleRef.current(code.data);
            }
            frame = requestAnimationFrame(tick);
        }

        async function start() {
            if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
                setStatus('nocamera');
                setMessage('The camera is not available here. Type the Pay ID instead.');
                return;
            }
            try {
                // Android asks "Allow Nexora Pay to take pictures and record video?" the first time
                stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: { ideal: 'environment' } }, audio: false });
                if (stopped) {
                    stream.getTracks().forEach((t) => t.stop());
                    return;
                }
                const video = videoRef.current;
                video.srcObject = stream;
                await video.play();
                cameraOn.current = true;
                setStatus('scanning');
                frame = requestAnimationFrame(tick);
            } catch (error) {
                setStatus('nocamera');
                setMessage(error && error.name === 'NotAllowedError'
                    ? 'Camera access was not allowed. To scan, allow it in Settings › Apps › Nexora Pay › Permissions › Camera. You can also type the Pay ID below.'
                    : 'The camera could not start. Type the Pay ID below.');
            }
        }

        start();
        // Leaving the screen always switches the camera off
        return () => {
            stopped = true;
            cameraOn.current = false;
            cancelAnimationFrame(frame);
            if (stream) stream.getTracks().forEach((t) => t.stop());
        };
    }, []);

    return (
        <div className="screen scan">
            <header className="bar bar_dark">
                <button className="icon-btn" onClick={onBack} aria-label="Back">
                    <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" aria-hidden="true"><path d="M15 18l-6-6 6-6" /></svg>
                </button>
                <h1>Scan &amp; Pay</h1>
            </header>

            <div className="scan__view">
                <video ref={videoRef} className="scan__video" muted playsInline aria-label="Camera view" />
                <canvas ref={canvasRef} className="scan__canvas" aria-hidden="true" />
                <div className={'scan__frame' + (status === 'checking' ? ' found' : '')} aria-hidden="true">
                    <span></span><span></span><span></span><span></span>
                    {status === 'scanning' && <i className="scan__line"></i>}
                </div>
                <p className="scan__status" role="status" aria-live="polite">
                    {status === 'starting' && 'Opening camera…'}
                    {status === 'scanning' && 'Point at a Nexora Pay QR code'}
                    {status === 'checking' && 'Checking the account…'}
                    {status === 'nocamera' && 'Camera off'}
                </p>
            </div>

            <div className="scan__panel">
                {message && <p className="error" role="alert">{message}</p>}
                <label className="field">Or type the Pay ID
                    <input value={typed} onChange={(e) => { setTyped(e.target.value); setMessage(''); }}
                        placeholder="NXPAY-XXXXXXXX" autoCapitalize="characters" autoComplete="off" spellCheck="false" maxLength={40} />
                </label>
                <button className="btn btn_teal" disabled={!typed.trim() || status === 'checking'}
                    onClick={() => { busy.current = false; handleText(typed); }}>
                    {status === 'checking' ? <span className="spin light" aria-hidden="true"></span> : null}
                    Find account
                </button>
            </div>
        </div>
    );
}
