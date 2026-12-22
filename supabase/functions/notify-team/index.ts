// Safeer ICU – tells the team (Android app) about admissions, discharges, deaths and consultations.
// Uses the same Supabase secret FIREBASE_SERVICE_ACCOUNT as notify-signup.
// The person who made the change is not notified. Notifications show only the bed (they can appear on a lock screen).
import { createClient } from "npm:@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const MIN = 60 * 1000;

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

const recent = (t: unknown, mins: number) => typeof t === "number" ? Date.now() - t < mins * MIN : typeof t === "string" ? Date.now() - Date.parse(t) < mins * MIN : false;

Deno.serve(async (req) => {
  try {
    const { kind, pid, eid, actor } = await req.json().catch(() => ({}));
    if (!kind || !pid) return new Response("missing data", { status: 400 });
    const { data: pt } = await db.from("patients").select("id,data,updated_at").eq("id", pid).maybeSingle();
    if (!pt) return new Response("no patient");
    const p = pt.data ?? {};
    const bed = p.bed ? `Bed ${p.bed}` : "a patient";
    let key = "", title = "", body = "", consultant = "";
    if (kind === "admit") {
      if (p.status !== "active" || !recent(p.createdAt, 30)) return new Response("not a new admission");
      key = `admit:${pid}`; title = "New admission"; body = `${bed} admitted to the ICU.`;
    } else if (kind === "discharge" || kind === "death") {
      if (p.status !== "out" || !recent(pt.updated_at, 10)) return new Response("not a new discharge");
      const died = p.outcome === "Died";
      key = `out:${pid}:${p.outAt ?? ""}`; title = died ? "Patient died" : "Patient discharged";
      body = died ? `${bed}: death recorded.` : `${bed}: ${p.outcome || "discharged"}.`;
    } else if (kind === "consult") {
      if (!eid) return new Response("missing entry", { status: 400 });
      const { data: en } = await db.from("entries").select("data").eq("id", eid).eq("patient_id", pid).maybeSingle();
      const e = en?.data ?? {};
      if (e.type !== "note" || e.kind !== "Consultation" || !recent(e.createdAt, 30)) return new Response("not a new consultation");
      key = `consult:${eid}`; title = "Consultation request"; consultant = String(e.to || "");
      body = `${bed}: consultation requested${e.by ? " by " + e.by : ""}${consultant ? " for " + consultant : ""}.`;
    } else return new Response("unknown kind", { status: 400 });

    // Send each event once only.
    const { error: dup } = await db.from("notify_log").insert({ key });
    if (dup) return new Response("already sent");

    const { data: team } = await db.from("profiles").select("id,name,role,approved");
    const members = (team ?? []).filter((m) => (m.approved || m.role === "admin") && m.id !== actor);
    if (!members.length) return new Response("no one to notify");
    const { data: toks } = await db.from("push_tokens").select("token,user_id").in("user_id", members.map((m) => m.id));
    if (!toks?.length) return new Response("no devices");
    const sa = JSON.parse(Deno.env.get("FIREBASE_SERVICE_ACCOUNT") ?? "{}");
    if (!sa.private_key || !sa.client_email || !sa.project_id) return new Response("FIREBASE_SERVICE_ACCOUNT secret is missing or incomplete", { status: 500 });
    const access = await googleToken(sa);
    const nameOf = new Map(members.map((m) => [m.id, (m.name || "").trim().toLowerCase()]));
    let sent = 0;
    for (const { token, user_id } of toks) {
      const forYou = consultant && nameOf.get(user_id) === consultant.trim().toLowerCase();
      const r = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
        method: "POST",
        headers: { authorization: `Bearer ${access}`, "content-type": "application/json" },
        body: JSON.stringify({
          message: {
            token,
            notification: { title: forYou ? "Consultation request for you" : title, body },
            android: { priority: "high", notification: { channel_id: "team" } },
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
