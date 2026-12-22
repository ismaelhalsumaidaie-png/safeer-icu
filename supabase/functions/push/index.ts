// Safeer ICU: wakes the phones that have something new, within seconds, through Firebase Cloud Messaging.
// The message is only a wake-up signal: it holds no patient information. The app then asks the team server for the text.
// Supabase dashboard > Edge Functions > name it "push". Needs one secret, FIREBASE_SERVICE_ACCOUNT (or FCM_KEY): the whole Firebase service account file.
// Anyone may call it: all it can do is send the signals that are already waiting, once each.
const env = (k: string) => Deno.env.get(k) || '';
const adminKey = () => { try { return JSON.parse(env('SUPABASE_SECRET_KEYS')).default || env('SUPABASE_SERVICE_ROLE_KEY'); } catch { return env('SUPABASE_SERVICE_ROLE_KEY'); } };
async function rpc(name: string, body: unknown) {
  const key = adminKey(), h: Record<string, string> = { apikey: key, 'Content-Type': 'application/json' };
  if (key.startsWith('eyJ')) h.Authorization = 'Bearer ' + key;
  const r = await fetch(env('SUPABASE_URL') + '/rest/v1/rpc/' + name, { method: 'POST', headers: h, body: JSON.stringify(body) });
  if (!r.ok) throw new Error(name + ' ' + r.status);
  return r.status === 204 ? null : await r.json();
}
const b64 = (x: string | ArrayBuffer) => btoa(typeof x === 'string' ? x : String.fromCharCode(...new Uint8Array(x))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
let cached = { t: '', until: 0 };
async function googleToken(k: { client_email: string; private_key: string }) {
  const now = Math.floor(Date.now() / 1000);
  if (cached.until > now + 60) return cached.t;
  const der = Uint8Array.from(atob(k.private_key.replace(/-----[^-]+-----|\s/g, '')), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
  const part = b64(JSON.stringify({ alg: 'RS256', typ: 'JWT' })) + '.' + b64(JSON.stringify({
    iss: k.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: 'https://oauth2.googleapis.com/token', iat: now, exp: now + 3600 }));
  const jwt = part + '.' + b64(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(part)));
  const r = await fetch('https://oauth2.googleapis.com/token', { method: 'POST', body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: jwt }) });
  const j = await r.json();
  if (!r.ok) throw new Error('google sign-in ' + r.status);
  cached = { t: j.access_token, until: now + (j.expires_in || 3600) };
  return cached.t;
}
// iPhone / browser notifications (Web Push). The message carries no data at all: the phone shows
// "Safeer ICU: something new" and the app shows the details after sign-in.
async function vapid() {
  let v = await rpc('get_vapid', {});
  if (!v) {
    const kp = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']) as CryptoKeyPair;
    const jwk = await crypto.subtle.exportKey('jwk', kp.privateKey);
    const pub = b64(await crypto.subtle.exportKey('raw', kp.publicKey));
    await rpc('set_vapid', { pub, jwk });
    v = await rpc('get_vapid', {});
  }
  return v as { pub: string; jwk: JsonWebKey };
}
async function webPush(endpoint: string, v: { pub: string; jwk: JsonWebKey }) {
  const u = new URL(endpoint), now = Math.floor(Date.now() / 1000);
  const key = await crypto.subtle.importKey('jwk', v.jwk, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const part = b64(JSON.stringify({ typ: 'JWT', alg: 'ES256' })) + '.' + b64(JSON.stringify({ aud: u.origin, exp: now + 12 * 3600, sub: 'https://ismaelhalsumaidaie-png.github.io/safeer-icu/' }));
  const jwt = part + '.' + b64(await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(part)));
  return fetch(endpoint, { method: 'POST', headers: { Authorization: `vapid t=${jwt}, k=${v.pub}`, TTL: '86400', Urgency: 'high' } });
}
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS });
  const r = await send();
  const h = new Headers(r.headers);
  for (const [k, v] of Object.entries(CORS)) h.set(k, v);
  return new Response(r.body, { status: r.status, headers: h });
});
async function send(): Promise<Response> {
  try {
    const v = await vapid().catch((e) => { console.log('web push keys', String(e)); return null; });   // also makes the key pair on first use
    const fk = env('FIREBASE_SERVICE_ACCOUNT') || env('FCM_KEY'), k = fk ? JSON.parse(fk) : null, auth = k ? await googleToken(k) : '';   // before claiming, so a wrong key loses nothing
    const all: string[] = (await rpc('claim_push', {})).map((x: { token: string }) => x.token), dead: string[] = [];
    const web = all.filter((t) => t.startsWith('web:')), tokens = all.filter((t) => !t.startsWith('web:') && k);
    let sent = 0;
    if (v) await Promise.all(web.map(async (t) => {
      try {
        const r = await webPush(t.slice(4), v);
        if (r.ok) sent++;
        else { console.log('WebPush', r.status, (await r.text()).slice(0, 200)); if (r.status === 404 || r.status === 410) dead.push(t); }
      } catch (e) { console.log('WebPush', String(e)); }
    }));
    await Promise.all(tokens.map(async (token) => {
      try {
        const r = await fetch(`https://fcm.googleapis.com/v1/projects/${k.project_id}/messages:send`, {
          method: 'POST', headers: { Authorization: 'Bearer ' + auth, 'Content-Type': 'application/json' },
          body: JSON.stringify({ message: { token, data: { wake: '1' }, android: { priority: 'HIGH', ttl: '86400s' } } }) });
        if (r.ok) sent++;
        else { const e = await r.text(); console.log('FCM', r.status, e.slice(0, 300)); if (r.status === 404 || /UNREGISTERED/.test(e)) dead.push(token); }
      } catch (e) { console.log('FCM', String(e)); }
    }));
    if (dead.length) await rpc('drop_push', { tokens: dead });
    return Response.json({ ready: true, phones: tokens.length + web.length, sent });
  } catch (e) { console.log(String(e)); return Response.json({ error: String(e) }, { status: 500 }); }
}
