// sense-sync: cloud backup and restore for the Sense iOS app.
// verify_jwt is off: each install authenticates with its own random secret (only its SHA-256 is stored).
// The service-role key never leaves the server.
import { createClient } from "npm:@supabase/supabase-js@2";

const MAX_BODY_BYTES = 4_000_000;
const MAX_CHANGES = 500;
const OVERLAP_MS = 5_000;
const KINDS = new Set(["session", "exercise", "settings"]);
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

async function sha256(text: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
function safeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let x = 0;
  for (let i = 0; i < a.length; i++) x |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return x === 0;
}
const ID = /^[A-Za-z0-9-]{16,64}$/;
const UUID = /^[0-9a-fA-F-]{36}$/;
type Change = { id: string; kind: string; payload: unknown; updatedAt: string; deleted?: boolean };

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json(405, { ok: false, error: "Use POST." });
  const raw = await req.text();
  if (raw.length > MAX_BODY_BYTES) return json(413, { ok: false, error: "Too much to sync at once." });
  let body: { action?: string; deviceId?: string; deviceSecret?: string; since?: string | null; changes?: Change[] };
  try { body = JSON.parse(raw); } catch { return json(400, { ok: false, error: "Invalid JSON." }); }
  const { action, deviceId, deviceSecret } = body;
  if (!deviceId || !ID.test(deviceId) || !deviceSecret || deviceSecret.length < 24 || deviceSecret.length > 128) {
    return json(400, { ok: false, error: "Missing or invalid device credentials." });
  }
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const hash = await sha256(deviceSecret);
  const { data: account, error: readErr } = await db.from("sense_devices").select("secret_hash").eq("device_id", deviceId).maybeSingle();
  if (readErr) return json(500, { ok: false, error: "Could not reach the backup." });
  if (account && !safeEqual(account.secret_hash, hash)) return json(403, { ok: false, error: "This recovery code doesn't match the backup." });

  if (action === "delete") {
    if (account) await db.from("sense_devices").delete().eq("device_id", deviceId);
    return json(200, { ok: true });
  }
  if (action !== "sync") return json(400, { ok: false, error: "Unknown action." });

  const now = new Date();
  const nowIso = now.toISOString();
  if (!account) {
    const { error } = await db.from("sense_devices").insert({ device_id: deviceId, secret_hash: hash });
    if (error) return json(500, { ok: false, error: "Could not create the backup." });
  } else {
    await db.from("sense_devices").update({ last_seen_at: nowIso }).eq("device_id", deviceId);
  }

  const changes = Array.isArray(body.changes) ? body.changes : [];
  if (changes.length > MAX_CHANGES) return json(413, { ok: false, error: "Too many changes at once." });
  const valid = changes.filter((c) => c && typeof c.id === "string" && UUID.test(c.id) && KINDS.has(c.kind) &&
    typeof c.updatedAt === "string" && !Number.isNaN(Date.parse(c.updatedAt)) && c.payload && typeof c.payload === "object");
  if (valid.length > 0) {
    const ids = valid.map((c) => c.id.toLowerCase());
    const { data: cur, error } = await db.from("sense_records").select("id, updated_at").eq("device_id", deviceId).in("id", ids);
    if (error) return json(500, { ok: false, error: "Could not read the backup." });
    const known = new Map((cur ?? []).map((r) => [String(r.id).toLowerCase(), Date.parse(r.updated_at as string)]));
    const rows = valid.filter((c) => {
      const e = known.get(c.id.toLowerCase());
      return e === undefined || Date.parse(c.updatedAt) > e;
    }).map((c) => ({
      device_id: deviceId, id: c.id.toLowerCase(), kind: c.kind, payload: c.payload,
      updated_at: new Date(c.updatedAt).toISOString(), deleted: c.deleted === true, synced_at: nowIso,
    }));
    if (rows.length > 0) {
      const { error: wErr } = await db.from("sense_records").upsert(rows);
      if (wErr) return json(500, { ok: false, error: "Could not save your changes." });
    }
  }

  let q = db.from("sense_records").select("id, kind, payload, updated_at, deleted").eq("device_id", deviceId)
    .order("synced_at", { ascending: true }).limit(2000);
  if (body.since && !Number.isNaN(Date.parse(body.since))) q = q.gt("synced_at", body.since);
  const { data: items, error: lErr } = await q;
  if (lErr) return json(500, { ok: false, error: "Could not read the backup." });
  return json(200, {
    ok: true,
    cursor: new Date(now.getTime() - OVERLAP_MS).toISOString(),
    items: (items ?? []).map((r) => ({ id: r.id, kind: r.kind, payload: r.payload, updatedAt: r.updated_at, deleted: r.deleted })),
  });
});
