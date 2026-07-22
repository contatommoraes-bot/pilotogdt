// F0.2 POC — ingest-pcp edge function (r3 fix)
// LOCAL & DISPOSABLE. NOT for production. Not imported by src/*.
//
// r3 changes vs r2:
//  * `sha_mismatch` response is neutral (no expected/actual hash leaked).
//  * New lease endpoints allow REAL processing-lease tests instead of
//    code-invariant PASS placeholders:
//      /lease/claim       — atomic reserved→processing claim
//      /lease/renew       — extend lease_expires_at (requires current token)
//      /lease/takeover    — allowed only when the current lease expired
//      /lease/finalize    — attempt=confirmed + ingestion=committed
//  * New debug knob to prove atomicity behaviour:
//      /debug/inject-fail?stage=after_attempt_update → next /lease/finalize
//      aborts between the attempt update and the ingestion update. The
//      current implementation is NOT DB-transactional; the injection test
//      exposes the partial state and it is registered as a pending
//      architectural adjustment.
//  * object_path_conflict is not fabricated. See report §6.

import { createClient } from "npm:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "http://kong:8000";
const SERVICE_ROLE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const HMAC_SECRET = Deno.env.get("POC_HMAC_SECRET")!;
const HMAC_KEY_ID = Deno.env.get("POC_HMAC_KEY_ID") ?? "poc-key-1";
const BUCKET = "relatorios";
const HMAC_SKEW_SECONDS = 300;
const RESERVATION_TTL_SECONDS = 5 * 60;
const UPLOAD_TOKEN_TTL_SECONDS = 2 * 60 * 60;
const LEASE_TTL_SECONDS = 60;

const admin = createClient(SUPABASE_URL, SERVICE_ROLE, { auth: { persistSession: false } });
const storageAdmin = createClient(SUPABASE_URL, SERVICE_ROLE, { auth: { persistSession: false } });

// -------- Debug knobs (POC only) -------------------------------------------
// Set via POST /debug/inject-fail?stage=<stage>|off
let INJECT_FAIL_STAGE: string | null = null;

// -------- Utilities ---------------------------------------------------------

const enc = new TextEncoder();
function toHex(buf: ArrayBuffer): string {
  return Array.from(new Uint8Array(buf)).map((b) => b.toString(16).padStart(2, "0")).join("");
}
async function sha256Hex(bytes: Uint8Array): Promise<string> {
  return toHex(await crypto.subtle.digest("SHA-256", bytes));
}
async function hmacSha256Hex(key: string, msg: string): Promise<string> {
  const k = await crypto.subtle.importKey("raw", enc.encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return toHex(await crypto.subtle.sign("HMAC", k, enc.encode(msg)));
}
function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
}

async function verifyHmac(req: Request, rawBody: string):
  Promise<{ ok: true } | { ok: false; reason: string; status: number }> {
  const keyId = req.headers.get("x-poc-key-id");
  const ts = req.headers.get("x-poc-timestamp");
  const sig = req.headers.get("x-poc-signature");
  if (!keyId || !ts || !sig) return { ok: false, reason: "missing_hmac_headers", status: 401 };
  if (!constantTimeEqual(keyId, HMAC_KEY_ID)) return { ok: false, reason: "unknown_key_id", status: 401 };
  const tsNum = Number(ts);
  if (!Number.isFinite(tsNum)) return { ok: false, reason: "bad_timestamp", status: 401 };
  const now = Math.floor(Date.now() / 1000);
  if (Math.abs(now - tsNum) > HMAC_SKEW_SECONDS) return { ok: false, reason: "timestamp_out_of_window", status: 401 };
  const expected = await hmacSha256Hex(HMAC_SECRET, `${ts}.${rawBody}`);
  if (!constantTimeEqual(sig, expected)) return { ok: false, reason: "bad_signature", status: 401 };
  return { ok: true };
}

function randomToken(): string {
  const b = new Uint8Array(32);
  crypto.getRandomValues(b);
  return toHex(b.buffer);
}

const REF_DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const SHA256_RE = /^[0-9a-f]{64}$/;

function normalizeReferenceDate(v: unknown): string | null {
  if (typeof v !== "string" || !REF_DATE_RE.test(v)) return null;
  const d = new Date(`${v}T00:00:00Z`);
  return isNaN(d.getTime()) ? null : v;
}
function normalizeExtractedAt(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const d = new Date(v);
  if (isNaN(d.getTime())) return null;
  return d.toISOString().slice(0, 19).replace(/:/g, "-");
}
function normalizeExpectedSha(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const low = v.toLowerCase();
  return SHA256_RE.test(low) ? low : null;
}
function buildInternalPath(referenceDate: string, extractedAtNorm: string, expectedSha: string, attemptId: string): string {
  return `pcp/${referenceDate}/${extractedAtNorm}-${expectedSha.slice(0, 12)}-${attemptId.replace(/-/g, "").slice(0, 8)}.xlsx`;
}

// -------- /prepare (unchanged from r2) --------------------------------------

async function handlePrepare(body: any): Promise<Response> {
  const idem = typeof body?.idempotency_key === "string" ? body.idempotency_key.trim() : "";
  if (!idem) return json({ error: "missing_idempotency_key" }, 400);

  const referenceDate = normalizeReferenceDate(body?.reference_date);
  if (!referenceDate) return json({ error: "bad_reference_date" }, 400);
  const extractedNorm = normalizeExtractedAt(body?.extracted_at);
  if (!extractedNorm) return json({ error: "bad_extracted_at" }, 400);
  const expectedSha = normalizeExpectedSha(body?.expected_sha256);
  if (!expectedSha) return json({ error: "bad_expected_sha256" }, 400);

  const sizeBytes = body?.size_bytes != null ? Number(body.size_bytes) : null;
  const source = "pcp-connect";

  {
    const { data: existing } = await admin.from("pcp_ingestions")
      .select("id, status, internal_path").eq("object_sha256", expectedSha).maybeSingle();
    if (existing && existing.status === "committed") {
      return json({ result: "already_committed", ingestion_id: existing.id, internal_path: existing.internal_path });
    }
  }

  const { data: existingIng } = await admin.from("pcp_ingestions")
    .select("id, internal_path").eq("idempotency_key", idem).maybeSingle();

  let ingestionId: string;
  let internalPath: string;
  let attemptId: string;
  let attemptVersion: number;

  const newToken = randomToken();
  const newHash = await sha256Hex(enc.encode(newToken));
  const commitDeadline = new Date(Date.now() + RESERVATION_TTL_SECONDS * 1000).toISOString();
  const extractedAtIso = new Date(body.extracted_at).toISOString();

  if (existingIng) {
    ingestionId = existingIng.id;
    const { data: live } = await admin.from("pcp_ingestion_attempts")
      .select("id, reservation_token_version, state")
      .eq("ingestion_id", ingestionId).in("state", ["reserved", "processing"]).maybeSingle();

    if (live) {
      if (live.state !== "reserved") return json({ error: "attempt_not_replayable", state: live.state }, 409);
      const nextVersion = live.reservation_token_version + 1;
      const { data: updated, error } = await admin.from("pcp_ingestion_attempts")
        .update({ reservation_token_hash: newHash, reservation_token_version: nextVersion,
                  commit_deadline: commitDeadline, updated_at: new Date().toISOString() })
        .eq("id", live.id).eq("reservation_token_version", live.reservation_token_version)
        .select("id, reservation_token_version").single();
      if (error || !updated) return json({ error: "replay_conflict" }, 409);
      attemptId = updated.id; attemptVersion = updated.reservation_token_version;
      internalPath = existingIng.internal_path;
    } else {
      attemptId = crypto.randomUUID();
      internalPath = buildInternalPath(referenceDate, extractedNorm, expectedSha, attemptId);
      const { data: created, error } = await admin.from("pcp_ingestion_attempts")
        .insert({ id: attemptId, ingestion_id: ingestionId, state: "reserved",
                  reservation_token_hash: newHash, reservation_token_version: 1,
                  commit_deadline: commitDeadline })
        .select("id, reservation_token_version").single();
      if (error) return json({ error: "attempt_insert_failed", detail: error.message }, 500);
      attemptVersion = created.reservation_token_version;
      await admin.from("pcp_ingestions")
        .update({ internal_path: internalPath, updated_at: new Date().toISOString() })
        .eq("id", ingestionId);
    }
  } else {
    attemptId = crypto.randomUUID();
    internalPath = buildInternalPath(referenceDate, extractedNorm, expectedSha, attemptId);
    const { data: created, error } = await admin.from("pcp_ingestions")
      .insert({ source, idempotency_key: idem, reference_date: referenceDate,
                extracted_at: extractedAtIso, internal_path: internalPath,
                expected_sha256: expectedSha, size_bytes: sizeBytes, status: "reserved" })
      .select("id").single();
    if (error) return json({ error: "ingestion_insert_failed", detail: error.message }, 500);
    ingestionId = created.id;

    const { data: att, error: attErr } = await admin.from("pcp_ingestion_attempts")
      .insert({ id: attemptId, ingestion_id: ingestionId, state: "reserved",
                reservation_token_hash: newHash, reservation_token_version: 1,
                commit_deadline: commitDeadline })
      .select("id, reservation_token_version").single();
    if (attErr) return json({ error: "attempt_insert_failed", detail: attErr.message }, 500);
    attemptVersion = att.reservation_token_version;
  }

  const { data: signed, error: signErr } = await storageAdmin.storage
    .from(BUCKET).createSignedUploadUrl(internalPath);
  const tokenValidUntil = new Date(Date.now() + UPLOAD_TOKEN_TTL_SECONDS * 1000).toISOString();

  if (signErr || !signed) {
    return json({ error: "signed_upload_failed", detail: signErr?.message,
      ingestion_id: ingestionId, ingestion_attempt_id: attemptId,
      reservation_token: newToken, reservation_token_version: attemptVersion,
      internal_path: internalPath, commit_deadline: commitDeadline }, 409);
  }

  return json({
    result: "prepared",
    ingestion_id: ingestionId,
    ingestion_attempt_id: attemptId,
    reservation_token: newToken,
    reservation_token_version: attemptVersion,
    internal_path: internalPath,
    upload_token: signed.token,
    token_valid_until: tokenValidUntil,
    commit_deadline: commitDeadline,
    signed_upload_url: signed.signedUrl,
  });
}

// -------- Lease primitives --------------------------------------------------

async function loadAttempt(attemptId: string) {
  const { data } = await admin.from("pcp_ingestion_attempts")
    .select("id, ingestion_id, state, reservation_token_hash, reservation_token_version, commit_deadline, lease_token_hash, lease_expires_at")
    .eq("id", attemptId).maybeSingle();
  return data;
}

async function claimLeaseAtomic(attemptId: string, version: number): Promise<{ token: string; hash: string; expires: string } | null> {
  const token = randomToken();
  const hash = await sha256Hex(enc.encode(token));
  const expires = new Date(Date.now() + LEASE_TTL_SECONDS * 1000).toISOString();
  const { data } = await admin.from("pcp_ingestion_attempts")
    .update({ state: "processing", lease_token_hash: hash, lease_expires_at: expires,
              updated_at: new Date().toISOString() })
    .eq("id", attemptId).eq("reservation_token_version", version)
    .eq("state", "reserved").select("id").maybeSingle();
  return data ? { token, hash, expires } : null;
}

async function verifyReservation(body: any) {
  const attemptId = String(body?.ingestion_attempt_id ?? "");
  const token = String(body?.reservation_token ?? "");
  const version = Number(body?.reservation_token_version ?? 0);
  if (!attemptId || !token || !version) return { err: json({ error: "missing_fields" }, 400) as Response };
  const attempt = await loadAttempt(attemptId);
  if (!attempt) return { err: json({ error: "attempt_not_found" }, 404) };
  if (attempt.reservation_token_version !== version) return { err: json({ error: "stale_reservation_token_version" }, 409) };
  const hash = await sha256Hex(enc.encode(token));
  if (!constantTimeEqual(hash, attempt.reservation_token_hash)) return { err: json({ error: "bad_reservation_token" }, 401) };
  if (new Date(attempt.commit_deadline) < new Date()) return { err: json({ error: "commit_deadline_expired" }, 409) };
  return { attempt };
}

async function handleLeaseClaim(body: any): Promise<Response> {
  const v = await verifyReservation(body);
  if ("err" in v) return v.err;
  const attempt = v.attempt!;
  if (attempt.state === "processing") {
    if (attempt.lease_expires_at && new Date(attempt.lease_expires_at) > new Date()) {
      return json({ error: "already_processing" }, 409);
    }
    return json({ error: "lease_expired_use_takeover" }, 409);
  }
  if (attempt.state !== "reserved") return json({ error: "attempt_terminal", state: attempt.state }, 409);
  const lease = await claimLeaseAtomic(attempt.id, attempt.reservation_token_version);
  if (!lease) return json({ error: "already_processing" }, 409);
  return json({ result: "claimed", lease_token: lease.token, lease_expires_at: lease.expires });
}

async function handleLeaseRenew(body: any): Promise<Response> {
  const attemptId = String(body?.ingestion_attempt_id ?? "");
  const leaseToken = String(body?.lease_token ?? "");
  if (!attemptId || !leaseToken) return json({ error: "missing_fields" }, 400);
  const attempt = await loadAttempt(attemptId);
  if (!attempt) return json({ error: "attempt_not_found" }, 404);
  if (attempt.state !== "processing") return json({ error: "not_in_processing" }, 409);
  const leaseHash = await sha256Hex(enc.encode(leaseToken));
  const nowIso = new Date().toISOString();
  const newExp = new Date(Date.now() + LEASE_TTL_SECONDS * 1000).toISOString();
  const { data } = await admin.from("pcp_ingestion_attempts")
    .update({ lease_expires_at: newExp, updated_at: nowIso })
    .eq("id", attemptId).eq("lease_token_hash", leaseHash)
    .gt("lease_expires_at", nowIso).select("id").maybeSingle();
  if (!data) return json({ error: "lease_invalid_or_expired" }, 409);
  return json({ result: "renewed", lease_expires_at: newExp });
}

async function handleLeaseTakeover(body: any): Promise<Response> {
  const attemptId = String(body?.ingestion_attempt_id ?? "");
  if (!attemptId) return json({ error: "missing_fields" }, 400);
  const attempt = await loadAttempt(attemptId);
  if (!attempt) return json({ error: "attempt_not_found" }, 404);
  if (attempt.state !== "processing") return json({ error: "not_in_processing" }, 409);
  const nowIso = new Date().toISOString();
  if (attempt.lease_expires_at && new Date(attempt.lease_expires_at) > new Date()) {
    return json({ error: "lease_still_valid" }, 409);
  }
  const token = randomToken();
  const hash = await sha256Hex(enc.encode(token));
  const expires = new Date(Date.now() + LEASE_TTL_SECONDS * 1000).toISOString();
  const { data } = await admin.from("pcp_ingestion_attempts")
    .update({ lease_token_hash: hash, lease_expires_at: expires, updated_at: nowIso })
    .eq("id", attemptId).eq("state", "processing")
    .lt("lease_expires_at", nowIso).select("id").maybeSingle();
  if (!data) return json({ error: "takeover_failed" }, 409);
  return json({ result: "taken_over", lease_token: token, lease_expires_at: expires });
}

async function handleLeaseFinalize(body: any): Promise<Response> {
  const attemptId = String(body?.ingestion_attempt_id ?? "");
  const leaseToken = String(body?.lease_token ?? "");
  if (!attemptId || !leaseToken) return json({ error: "missing_fields" }, 400);
  const attempt = await loadAttempt(attemptId);
  if (!attempt) return json({ error: "attempt_not_found" }, 404);
  if (attempt.state !== "processing") return json({ error: "not_in_processing" }, 409);
  const leaseHash = await sha256Hex(enc.encode(leaseToken));
  if (attempt.lease_token_hash !== leaseHash) return json({ error: "bad_lease_token" }, 401);
  if (!attempt.lease_expires_at || new Date(attempt.lease_expires_at) <= new Date()) {
    return json({ error: "lease_expired" }, 409);
  }

  const { data: ing } = await admin.from("pcp_ingestions")
    .select("id, internal_path, expected_sha256, size_bytes").eq("id", attempt.ingestion_id).single();
  const { data: blob, error: dlErr } = await storageAdmin.storage.from(BUCKET).download(ing!.internal_path);
  if (dlErr || !blob) return json({ error: "download_failed" }, 409);
  const bytes = new Uint8Array(await blob.arrayBuffer());
  const actualSha = await sha256Hex(bytes);
  const actualSize = bytes.byteLength;

  if (ing!.expected_sha256 && ing!.expected_sha256 !== actualSha) {
    await admin.from("pcp_ingestion_attempts")
      .update({ state: "failed_terminal", updated_at: new Date().toISOString() }).eq("id", attemptId);
    await admin.from("pcp_ingestions")
      .update({ status: "failed", updated_at: new Date().toISOString() }).eq("id", ing!.id);
    // r3: neutral response — do NOT leak expected/actual SHA to the client.
    return json({ error: "sha_mismatch", message: "Uploaded content failed integrity validation." }, 409);
  }
  if (ing!.size_bytes != null && Number(ing!.size_bytes) !== actualSize) {
    await admin.from("pcp_ingestion_attempts")
      .update({ state: "failed_terminal", updated_at: new Date().toISOString() }).eq("id", attemptId);
    return json({ error: "size_mismatch" }, 409);
  }

  const finishedAt = new Date().toISOString();
  const nowIso = new Date().toISOString();
  const { data: finalAttempt } = await admin.from("pcp_ingestion_attempts")
    .update({ state: "confirmed", updated_at: finishedAt })
    .eq("id", attemptId).eq("lease_token_hash", leaseHash)
    .gt("lease_expires_at", nowIso).select("id").maybeSingle();
  if (!finalAttempt) return json({ error: "lease_lost" }, 409);

  // Atomicity injection point (POC only).
  if (INJECT_FAIL_STAGE === "after_attempt_update") {
    INJECT_FAIL_STAGE = null;
    return json({ error: "injected_failure_after_attempt_update",
                  note: "Ingestion row intentionally NOT updated to expose non-atomic finalization." }, 500);
  }

  await admin.from("pcp_ingestions")
    .update({ status: "committed", object_sha256: actualSha, size_bytes: actualSize, updated_at: finishedAt })
    .eq("id", ing!.id);

  return json({ result: "committed", ingestion_id: ing!.id, ingestion_attempt_id: attemptId,
                object_sha256: actualSha, size_bytes: actualSize });
}

// -------- /commit convenience (claim + finalize in one call) ---------------

async function handleCommit(body: any): Promise<Response> {
  const v = await verifyReservation(body);
  if ("err" in v) return v.err;
  const attempt = v.attempt!;
  if (attempt.state !== "reserved") {
    if (attempt.state === "processing") {
      const fresh = attempt.lease_expires_at && new Date(attempt.lease_expires_at) > new Date();
      if (fresh) return json({ error: "already_processing" }, 409);
    } else {
      return json({ error: "attempt_terminal", state: attempt.state }, 409);
    }
  }
  const lease = await claimLeaseAtomic(attempt.id, attempt.reservation_token_version);
  if (!lease) return json({ error: "already_processing" }, 409);
  return handleLeaseFinalize({ ingestion_attempt_id: attempt.id, lease_token: lease.token });
}

// -------- Reset / debug -----------------------------------------------------

async function handleReset(): Promise<Response> {
  INJECT_FAIL_STAGE = null;
  await admin.from("pcp_ingestion_attempts").delete().neq("id", "00000000-0000-0000-0000-000000000000");
  await admin.from("pcp_ingestions").delete().neq("id", "00000000-0000-0000-0000-000000000000");
  await admin.from("import_batches").delete().neq("id", "00000000-0000-0000-0000-000000000000");
  await storageAdmin.storage.createBucket(BUCKET, { public: false }).catch(() => {});
  const { data: list } = await storageAdmin.storage.from(BUCKET).list("pcp", { limit: 1000 });
  if (list && list.length) {
    for (const entry of list) {
      const { data: sub } = await storageAdmin.storage.from(BUCKET).list(`pcp/${entry.name}`, { limit: 1000 });
      if (sub && sub.length) {
        await storageAdmin.storage.from(BUCKET).remove(sub.map((o) => `pcp/${entry.name}/${o.name}`));
      }
    }
  }
  return json({ reset: true });
}

// -------- Router ------------------------------------------------------------

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const path = url.pathname.replace(/^.*\/ingest-pcp/, "") || "/";

  if (req.method === "GET" && path === "/health") return json({ ok: true });
  if (req.method === "POST" && path === "/debug/reset") return handleReset();
  if (req.method === "POST" && path === "/debug/inject-fail") {
    const stage = url.searchParams.get("stage");
    INJECT_FAIL_STAGE = stage && stage !== "off" ? stage : null;
    return json({ inject_fail_stage: INJECT_FAIL_STAGE });
  }

  const allowedPost = ["/prepare", "/commit", "/lease/claim", "/lease/renew", "/lease/takeover", "/lease/finalize"];
  if (req.method !== "POST" || !allowedPost.includes(path)) return json({ error: "not_found" }, 404);

  const raw = await req.text();
  const check = await verifyHmac(req, raw);
  if (!check.ok) return json({ error: check.reason }, check.status);

  let body: unknown;
  try { body = JSON.parse(raw); } catch { return json({ error: "bad_json" }, 400); }

  switch (path) {
    case "/prepare": return handlePrepare(body);
    case "/commit": return handleCommit(body);
    case "/lease/claim": return handleLeaseClaim(body);
    case "/lease/renew": return handleLeaseRenew(body);
    case "/lease/takeover": return handleLeaseTakeover(body);
    case "/lease/finalize": return handleLeaseFinalize(body);
  }
  return json({ error: "not_found" }, 404);
});
