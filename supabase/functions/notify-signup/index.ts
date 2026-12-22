// Safeer ICU – tells the admins (Android app) when a new colleague signs up and waits for approval.
// Needs the Supabase secret FIREBASE_SERVICE_ACCOUNT (the whole Firebase service account JSON).
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase automatically.
import { createClient } from "npm:@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const b64u = (b: ArrayBuffer | string) => {
  const bytes = typeof b === "string" ? new TextEncoder().encode(b) : new Uint8Array(b);
  let s = "";
  for (const x of bytes) s += String.fromCharCode(x);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};

async function googleToken(sa: { client_email: string; private_key: string }): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const head = b64u(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const body = b64u(JSON.stringify({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const pem = sa.private_key.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(`${head}.${body}`));
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: `${head}.${body}.${b64u(sig)}` }),
  });
  const j = await r.json();
  if (!j.access_token) throw new Error("Google sign-in for notifications failed: " + (j.error_description || j.error || r.status));
  return j.access_token;
}

Deno.serve(async (req) => {
  try {
    const { id } = await req.json().catch(() => ({}));
    if (!id) return new Response("missing id", { status: 400 });
    // Only for a real account created in the last 15 minutes that is still waiting.
    const { data: p } = await db.from("profiles").select("id,name,grade,approved,role,created_at").eq("id", id).maybeSingle();
    if (!p || p.approved || p.role === "admin" || Date.now() - Date.parse(p.created_at) > 15 * 60 * 1000) return new Response("nothing to send");
    const { data: admins } = await db.from("profiles").select("id").eq("role", "admin");
    const ids = (admins ?? []).map((a) => a.id);
    if (!ids.length) return new Response("no admins");
    const { data: toks } = await db.from("push_tokens").select("token").in("user_id", ids);
    if (!toks?.length) return new Response("no admin devices");
    const sa = JSON.parse(Deno.env.get("FIREBASE_SERVICE_ACCOUNT") ?? "{}");
    if (!sa.private_key || !sa.client_email || !sa.project_id) return new Response("FIREBASE_SERVICE_ACCOUNT secret is missing or incomplete", { status: 500 });
    const access = await googleToken(sa);
    const who = (p.name || "A colleague") + (p.grade ? ` (${p.grade})` : "");
    let sent = 0;
    for (const { token } of toks) {
      const r = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
        method: "POST",
        headers: { authorization: `Bearer ${access}`, "content-type": "application/json" },
        body: JSON.stringify({
          message: {
            token,
            notification: { title: "Safeer ICU: new account", body: `${who} is waiting for your approval.` },
            android: { priority: "high", notification: { channel_id: "approvals" } },
          },
        }),
      });
      if (r.ok) sent++;
      else {
        const t = await r.text();
        if (/UNREGISTERED|registration-token-not-registered/i.test(t)) await db.from("push_tokens").delete().eq("token", token);
      }
    }
    return new Response(JSON.stringify({ sent }), { headers: { "content-type": "application/json" } });
  } catch (e) {
    return new Response(String(e), { status: 500 });
  }
});
