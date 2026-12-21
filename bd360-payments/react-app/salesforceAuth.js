// salesforceAuth.js
// Customer login for the Nexora Bank React app, using OAuth 2.0
// Authorization Code + PKCE against the Experience site.
// The customer signs in with the SAME username/password as the portal.
//
// For React Native, use the react-native-app-auth package with the
// same SITE_URL, CLIENT_ID and a custom-scheme REDIRECT_URI instead.

export const SITE_URL = 'https://your-site.my.site.com/nexorabank'; // Nexora Bank LWR site (path prefix /nexorabank)
// Consumer Key of External Client App "BD360 Mobile App" (public client: PKCE, no secret).
// Copy it from Setup -> External Client App Manager -> BD360 Mobile App -> Settings -> OAuth Settings.
export const CLIENT_ID = '3MVG9VAXcltyIR66C2g5853FimrLt7LtnSouIl4eem7EJRIW3EE_d2eXh44R0UKpKXiPdtuo4685SKVmFbuk_';
export const REDIRECT_URI = window.location.origin + '/callback';

const STORAGE_KEY = 'bd360_auth';

function randomString(length = 64) {
    const bytes = crypto.getRandomValues(new Uint8Array(length));
    return Array.from(bytes, (b) => ('0' + (b % 36).toString(36)).slice(-1)).join('');
}

async function sha256Base64Url(text) {
    const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
    return btoa(String.fromCharCode(...new Uint8Array(hash)))
        .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

// Step 1: send the customer to the Salesforce login page
export async function login() {
    const verifier = randomString();
    sessionStorage.setItem('bd360_pkce', verifier);
    const params = new URLSearchParams({
        response_type: 'code',
        client_id: CLIENT_ID,
        redirect_uri: REDIRECT_URI,
        code_challenge: await sha256Base64Url(verifier),
        code_challenge_method: 'S256',
        scope: 'api refresh_token',
        prompt: 'login' // always show the login page, even if the site still has a session
    });
    window.location.assign(`${SITE_URL}/services/oauth2/authorize?${params}`);
}

// Step 2: on /callback, swap the code for an access token
export async function handleCallback() {
    const code = new URLSearchParams(window.location.search).get('code');
    if (!code) throw new Error('Login was cancelled.');
    const res = await fetch(`${SITE_URL}/services/oauth2/token`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
            grant_type: 'authorization_code',
            code,
            client_id: CLIENT_ID,
            redirect_uri: REDIRECT_URI,
            code_verifier: sessionStorage.getItem('bd360_pkce')
        })
    });
    if (!res.ok) throw new Error('Login failed. Please try again.');
    const token = await res.json();
    // Community users get sfdc_community_url: API calls must go there
    const auth = {
        accessToken: token.access_token,
        refreshToken: token.refresh_token, // lets the app stay logged in (expires after 1 day unused, A90)
        baseUrl: token.sfdc_community_url || token.instance_url
    };
    saveAuth(auth);
    sessionStorage.removeItem('bd360_pkce');
    return auth;
}

// localStorage (not sessionStorage) so the app stays logged in after it is closed and opened again
function saveAuth(auth) {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(auth));
}

export function getAuth() {
    const saved = localStorage.getItem(STORAGE_KEY);
    return saved ? JSON.parse(saved) : null;
}

// Step 3: when the access token has expired, get a new one with the refresh token.
// Returns the new auth, or null when the customer must log in again.
export async function refreshAuth() {
    const auth = getAuth();
    if (!auth || !auth.refreshToken) return null;
    const res = await fetch(`${SITE_URL}/services/oauth2/token`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
            grant_type: 'refresh_token',
            refresh_token: auth.refreshToken,
            client_id: CLIENT_ID
        })
    });
    if (!res.ok) {
        logout();
        return null;
    }
    const token = await res.json();
    const fresh = { ...auth, accessToken: token.access_token };
    saveAuth(fresh);
    return fresh;
}

// The customer's first name for the greeting (standard OpenID userinfo endpoint)
export async function getUserName(auth) {
    try {
        const res = await fetch(`${auth.baseUrl}/services/oauth2/userinfo`, {
            headers: { Authorization: `Bearer ${auth.accessToken}` }
        });
        if (!res.ok) return '';
        const info = await res.json();
        return info.given_name || info.name || '';
    } catch {
        return '';
    }
}

// Logout: tell Salesforce to cancel the refresh token, then forget it on this device
export function logout() {
    const auth = getAuth();
    localStorage.removeItem(STORAGE_KEY);
    if (auth && auth.refreshToken) {
        fetch(`${SITE_URL}/services/oauth2/revoke`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
            body: new URLSearchParams({ token: auth.refreshToken })
        }).catch(() => {}); // best effort: the app forgets the token either way
    }
}
