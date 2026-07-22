// F0.2 POC — ingest-pcp edge function (r1 fix)
// LOCAL & DISPOSABLE. NOT for production. Not imported by src/*.
//
// Implements the two POC endpoints of the B2 flow (F0.3-r3):
//   POST /prepare  → reserve/replay a signed upload
//   POST /commit   → validate token/version, verify object, transition state
// Helper endpoints for the harness:
//   GET  /health   → readiness probe
//   POST /debug/reset → wipes POC tables (harness use only)
//
// r1 fix summary:
//   * Client uses the default `public` schema (previous `db:{schema:'poc'}`
//     made PostgREST reject every request with PGRST106, cascading into the
//     observed harness TypeError). Migration was updated accordingly.
//   * Response of /prepare is now aligned to F0.3-r3 flat contract:
//       ingestion_id, ingestion_attempt_id, reservation_token,
//       reservation_token_version, internal_path, upload_token,
//       signed_upload_url, token_valid_until, commit_deadline.
//   * /commit accepts `ingestion_attempt_id` (canonical) with legacy
//     `attempt_id` still tolerated as fallback.
//   * On any error the response echoes the same flat contract keys that are
//     already resolved (never fabricates tokens) and structured `error`.
//   * HMAC is still computed as `${timestamp}.${rawBody}` over the exact
//     bytes forwarded to fetch — verified below.

import { createClient } from "npm:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "http://kong:8000";
const SERVICE_ROLE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const HMAC_SECRET = Deno.env.get("POC_HMAC_SECRET")!;
const HMAC_KEY_ID = Deno.env.get("POC_HMAC_KEY_ID") ?? "poc-key-1";
const BUCKET = "relatorios";
const HMAC_SKEW_SECONDS = 300;
const RESERVATION_TTL_SECONDS = 5 * 60;
const UPLOAD_TOKEN_TTL_SECONDS = 2 * 60 * 60; // 2h, per F0.3-r1

const admin = createClient(SUPABASE_URL, SERVICE_ROLE, {
  auth: { persistSession: false },
});
const storageAdmin = createClient(SUPABASE_URL, SERVICE_ROLE, {
  auth: { persistSession: false },
});

// -------- Utilities ---------------------------------------------------------

const enc = new TextEncoder();

function toHex(buf: ArrayBuffer): string {
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, "0")).join("");
}
async function sha256Hex(bytes: Uint8Array): Promise<string> {
  return toHex(await crypto.subtle.digest("SHA-256", bytes));
}
async function hmacSha256Hex(key: string, msg: string): Promise<string> {
  const k = await crypto.subtle.importKey(
    "raw", enc.encode(key), { name: "HMAC", hash: "SHA-256" },
    false, ["sign"],
  );
  return toHex(await crypto.subtle.sign("HMAC", k, enc.encode(msg)));
}
function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status, headers: { "content-type": "application/json" },
  });
}

async function verifyHmac(req: Request, rawBody: string): Promise<
  { ok: true } | { ok: false; reason: string; status: number }
> {
  const keyId = req.headers.get("x-poc-key-id");
  const ts = req.headers.get("x-poc-timestamp");
  const sig = req.headers.get("x-poc-signature");
  if (!keyId || !ts || !sig) {
    return { ok: false, reason: "missing_hmac_headers", status: 401 };
  }
  if (!constantTimeEqual(keyId, HMAC_KEY_ID)) {
    return { ok: false, reason: "unknown_key_id", status: 401 };
  }
  const tsNum = Number(ts);
  if (!Number.isFinite(tsNum)) {
    return { ok: false, reason: "bad_timestamp", status: 401 };
  }
  const now = Math.floor(Date.now() / 1000);
  if (Math.abs(now - tsNum) > HMAC_SKEW_SECONDS) {
    return { ok: false, reason: "timestamp_out_of_window", status: 401 };
  }
  const expected = await hmacSha256Hex(HMAC_SECRET, `${ts}.${rawBody}`);
  if (!constantTimeEqual(sig, expected)) {
    return { ok: false, reason: "bad_signature", status: 401 };
  }
  return { ok: true };
}

function randomToken(): string {
  const b = new Uint8Array(32);
  crypto.getRandomValues(b);
  return toHex(b.buffer);
}

// -------- Handlers ----------------------------------------------------------

async function handlePrepare(body: any): Promise<Response> {
  const idem = String(body?.idempotency_key ?? "").trim();
  const expectedSha = body?.expected_sha256 ? String(body.expected_sha256) : null;
  const sizeBytes = body?.size_bytes != null ? Number(body.size_bytes) : null;
  if (!idem) return json({ error: "missing_idempotency_key" }, 400);

  const source = "pcp-connect"; // fixed server-side
  const internalPath = `pcp-connect/${idem}.xlsx`; // built server-side

  // Reuse-by-content: same expected_sha256 already committed → return it.
  if (expectedSha) {
    const { data: existing } = await admin
      .from("pcp_ingestions")
      .select("id, status, internal_path")
      .eq("object_sha256", expectedSha)
      .maybeSingle();
    if (existing && existing.status === "committed") {
      return json({
        result: "already_committed",
        ingestion_id: existing.id,
        internal_path: existing.internal_path,
      });
    }
  }

  // Find or create the ingestion row keyed by internal_path.
  let ingestionId: string;
  {
    const { data: found } = await admin
      .from("pcp_ingestions")
      .select("id")
      .eq("internal_path", internalPath)
      .maybeSingle();
    if (found) {
      ingestionId = found.id;
    } else {
      const { data: created, error } = await admin
        .from("pcp_ingestions")
        .insert({
          source,
          internal_path: internalPath,
          expected_sha256: expectedSha,
          size_bytes: sizeBytes,
          status: "reserved",
        })
        .select("id").single();
      if (error) return json({ error: "ingestion_insert_failed", detail: error.message }, 500);
      ingestionId = created.id;
    }
  }

  // Look for an active reserved attempt to REPLAY (atomic swap).
  const { data: live } = await admin
    .from("pcp_ingestion_attempts")
    .select("id, reservation_token_version, state")
    .eq("ingestion_id", ingestionId)
    .in("state", ["reserved", "processing"])
    .maybeSingle();

  const newToken = randomToken();
  const newHash = await sha256Hex(enc.encode(newToken));
  const commitDeadline = new Date(Date.now() + RESERVATION_TTL_SECONDS * 1000).toISOString();

  let attemptId: string;
  let attemptVersion: number;

  if (live) {
    if (live.state !== "reserved") {
      return json({ error: "attempt_not_replayable", state: live.state }, 409);
    }
    const nextVersion = live.reservation_token_version + 1;
    const { data: updated, error } = await admin
      .from("pcp_ingestion_attempts")
      .update({
        reservation_token_hash: newHash,
        reservation_token_version: nextVersion,
        commit_deadline: commitDeadline,
        updated_at: new Date().toISOString(),
      })
      .eq("id", live.id)
      .eq("reservation_token_version", live.reservation_token_version)
      .select("id, reservation_token_version").single();
    if (error || !updated) return json({ error: "replay_conflict" }, 409);
    attemptId = updated.id;
    attemptVersion = updated.reservation_token_version;
  } else {
    const { data: created, error } = await admin
      .from("pcp_ingestion_attempts")
      .insert({
        ingestion_id: ingestionId,
        state: "reserved",
        reservation_token_hash: newHash,
        reservation_token_version: 1,
        commit_deadline: commitDeadline,
      })
      .select("id, reservation_token_version").single();
    if (error) return json({ error: "attempt_insert_failed", detail: error.message }, 500);
    attemptId = created.id;
    attemptVersion = created.reservation_token_version;
  }

  // Signed upload URL — bucket must be private, upsert:false.
  const { data: signed, error: signErr } = await storageAdmin.storage
    .from(BUCKET).createSignedUploadUrl(internalPath);
  const tokenValidUntil = new Date(Date.now() + UPLOAD_TOKEN_TTL_SECONDS * 1000).toISOString();

  if (signErr || !signed) {
    return json({
      error: "signed_upload_failed",
      detail: signErr?.message,
      ingestion_id: ingestionId,
      ingestion_attempt_id: attemptId,
      reservation_token: newToken,
      reservation_token_version: attemptVersion,
      internal_path: internalPath,
      commit_deadline: commitDeadline,
    }, 409);
  }

  // Flat F0.3-r3 contract.
  return json({
    result: "prepared",
    ingestion_id: ingestionId,
    ingestion_attempt_id: attemptId,
    reservation_token: newToken,          // returned only, never persisted
    reservation_token_version: attemptVersion,
    internal_path: internalPath,
    upload_token: signed.token,
    signed_upload_url: signed.signedUrl,
    token_valid_until: tokenValidUntil,
    commit_deadline: commitDeadline,
  });
}

async function handleCommit(body: any): Promise<Response> {
  const attemptId = String(body?.ingestion_attempt_id ?? body?.attempt_id ?? "");
  const token = String(body?.reservation_token ?? "");
  const version = Number(body?.reservation_token_version ?? 0);
  if (!attemptId || !token || !version) {
    return json({ error: "missing_fields" }, 400);
  }

  const { data: attempt } = await admin
    .from("pcp_ingestion_attempts")
    .select("id, ingestion_id, state, reservation_token_hash, reservation_token_version, commit_deadline, lease_token_hash, lease_expires_at")
    .eq("id", attemptId).maybeSingle();
  if (!attempt) return json({ error: "attempt_not_found" }, 404);

  if (attempt.reservation_token_version !== version) {
    return json({ error: "stale_reservation_token_version" }, 409);
  }
  const tokenHash = await sha256Hex(enc.encode(token));
  if (!constantTimeEqual(tokenHash, attempt.reservation_token_hash)) {
    return json({ error: "bad_reservation_token" }, 401);
  }
  if (attempt.state !== "reserved") {
    if (attempt.state === "processing") {
      const leaseFresh = attempt.lease_expires_at && new Date(attempt.lease_expires_at) > new Date();
      if (leaseFresh) return json({ error: "already_processing" }, 409);
    } else {
      return json({ error: "attempt_terminal", state: attempt.state }, 409);
    }
  }
  if (new Date(attempt.commit_deadline) < new Date()) {
    await admin.from("pcp_ingestion_attempts")
      .update({ state: "failed_retryable", updated_at: new Date().toISOString() })
      .eq("id", attemptId).eq("reservation_token_version", version);
    return json({ error: "commit_deadline_expired" }, 409);
  }

  // Claim processing lease atomically.
  const leaseToken = randomToken();
  const leaseHash = await sha256Hex(enc.encode(leaseToken));
  const leaseExp = new Date(Date.now() + 60_000).toISOString();
  const { data: claimed, error: claimErr } = await admin
    .from("pcp_ingestion_attempts")
    .update({
      state: "processing", lease_token_hash: leaseHash, lease_expires_at: leaseExp,
      updated_at: new Date().toISOString(),
    })
    .eq("id", attemptId)
    .eq("reservation_token_version", version)
    .eq("state", "reserved")
    .select("id").maybeSingle();
  if (claimErr || !claimed) return json({ error: "already_processing" }, 409);

  const { data: ing } = await admin
    .from("pcp_ingestions")
    .select("id, internal_path, expected_sha256, size_bytes")
    .eq("id", attempt.ingestion_id).single();

  const { data: blob, error: dlErr } = await storageAdmin.storage
    .from(BUCKET).download(ing!.internal_path);
  if (dlErr || !blob) {
    await admin.from("pcp_ingestion_attempts")
      .update({ state: "failed_retryable", updated_at: new Date().toISOString() })
      .eq("id", attemptId);
    return json({ error: "download_failed", detail: dlErr?.message }, 409);
  }
  const bytes = new Uint8Array(await blob.arrayBuffer());
  const actualSha = await sha256Hex(bytes);
  const actualSize = bytes.byteLength;

  if (ing!.expected_sha256 && ing!.expected_sha256 !== actualSha) {
    await admin.from("pcp_ingestion_attempts")
      .update({ state: "failed_terminal", updated_at: new Date().toISOString() })
      .eq("id", attemptId);
    await admin.from("pcp_ingestions")
      .update({ status: "failed", updated_at: new Date().toISOString() })
      .eq("id", ing!.id);
    return json({ error: "sha_mismatch", expected: ing!.expected_sha256, actual: actualSha }, 409);
  }
  if (ing!.size_bytes != null && Number(ing!.size_bytes) !== actualSize) {
    await admin.from("pcp_ingestion_attempts")
      .update({ state: "failed_terminal", updated_at: new Date().toISOString() })
      .eq("id", attemptId);
    return json({ error: "size_mismatch", expected: ing!.size_bytes, actual: actualSize }, 409);
  }

  const { data: dup } = await admin
    .from("pcp_ingestions")
    .select("id, internal_path, status")
    .eq("object_sha256", actualSha)
    .neq("id", ing!.id)
    .maybeSingle();
  if (dup) {
    await admin.from("pcp_ingestion_attempts")
      .update({ state: "failed_terminal", updated_at: new Date().toISOString() })
      .eq("id", attemptId);
    return json({ error: "object_path_conflict", duplicate_of: dup.id }, 409);
  }

  const finishedAt = new Date().toISOString();
  const { data: finalAttempt, error: finErr } = await admin
    .from("pcp_ingestion_attempts")
    .update({ state: "confirmed", updated_at: finishedAt })
    .eq("id", attemptId)
    .eq("lease_token_hash", leaseHash)
    .gt("lease_expires_at", new Date().toISOString())
    .select("id").maybeSingle();
  if (finErr || !finalAttempt) {
    return json({ error: "lease_lost" }, 409);
  }
  await admin.from("pcp_ingestions")
    .update({
      status: "committed", object_sha256: actualSha,
      size_bytes: actualSize, updated_at: finishedAt,
    })
    .eq("id", ing!.id);

  return json({
    result: "committed",
    ingestion_id: ing!.id,
    ingestion_attempt_id: attemptId,
    object_sha256: actualSha,
    size_bytes: actualSize,
  });
}

async function handleReset(): Promise<Response> {
  await admin.from("pcp_ingestion_attempts").delete().neq("id", "00000000-0000-0000-0000-000000000000");
  await admin.from("pcp_ingestions").delete().neq("id", "00000000-0000-0000-0000-000000000000");
  await admin.from("import_batches").delete().neq("id", "00000000-0000-0000-0000-000000000000");
  await storageAdmin.storage.createBucket(BUCKET, { public: false }).catch(() => {});
  const { data: list } = await storageAdmin.storage.from(BUCKET).list("pcp-connect", { limit: 1000 });
  if (list && list.length) {
    await storageAdmin.storage.from(BUCKET).remove(list.map((o) => `pcp-connect/${o.name}`));
  }
  return json({ reset: true });
}

// -------- Router ------------------------------------------------------------

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const path = url.pathname.replace(/^.*\/ingest-pcp/, "") || "/";

  if (req.method === "GET" && path === "/health") return json({ ok: true });
  if (req.method === "POST" && path === "/debug/reset") return handleReset();

  if (req.method !== "POST" || !["/prepare", "/commit"].includes(path)) {
    return json({ error: "not_found" }, 404);
  }

  const raw = await req.text();
  const check = await verifyHmac(req, raw);
  if (!check.ok) return json({ error: check.reason }, check.status);

  let body: unknown;
  try { body = JSON.parse(raw); } catch { return json({ error: "bad_json" }, 400); }

  if (path === "/prepare") return handlePrepare(body);
  return handleCommit(body);
});
