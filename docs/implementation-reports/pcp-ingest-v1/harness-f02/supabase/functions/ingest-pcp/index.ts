// F0.2 POC — ingest-pcp edge function (r2 fix)
// LOCAL & DISPOSABLE. NOT for production. Not imported by src/*.
//
// r2 fix — `internal_path` now follows the F0.3-r3 baseline format:
//   pcp/<reference_date>/<extracted_at_normalized>-<hash12>-<attempt_suffix>.xlsx
// where
//   reference_date         = client-supplied YYYY-MM-DD (validated server-side)
//   extracted_at_normalized = client-supplied ISO datetime coerced to UTC and
//                            reformatted as YYYY-MM-DDTHH-mm-ss (server-side)
//   hash12                 = first 12 chars of expected_sha256 (server-side)
//   attempt_suffix         = first 8 chars of ingestion_attempt_id (server-side)
// `source` remains fixed to `pcp-connect` and is stored in the row, but is NOT
// used as a path prefix. Nothing from the request headers, no run id, no PII
// participates in the path.
//
// Signed URL: `signed_upload_url` is only an auxiliary convenience alongside
// the mandatory `internal_path` + `upload_token`. Never replaces them.

import { createClient } from "npm:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "http://kong:8000";
const SERVICE_ROLE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const HMAC_SECRET = Deno.env.get("POC_HMAC_SECRET")!;
const HMAC_KEY_ID = Deno.env.get("POC_HMAC_KEY_ID") ?? "poc-key-1";
const BUCKET = "relatorios";
const HMAC_SKEW_SECONDS = 300;
const RESERVATION_TTL_SECONDS = 5 * 60;
const UPLOAD_TOKEN_TTL_SECONDS = 2 * 60 * 60;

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

// Format normalizers — server-side, deterministic, never trust client bytes.
const REF_DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const SHA256_RE = /^[0-9a-f]{64}$/;

function normalizeReferenceDate(v: unknown): string | null {
  if (typeof v !== "string" || !REF_DATE_RE.test(v)) return null;
  const d = new Date(`${v}T00:00:00Z`);
  if (isNaN(d.getTime())) return null;
  return v;
}
function normalizeExtractedAt(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const d = new Date(v);
  if (isNaN(d.getTime())) return null;
  // ISO in UTC → YYYY-MM-DDTHH-mm-ss (colons and dot replaced by hyphens)
  return d.toISOString().slice(0, 19).replace(/:/g, "-");
}
function normalizeExpectedSha(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const low = v.toLowerCase();
  return SHA256_RE.test(low) ? low : null;
}

function buildInternalPath(
  referenceDate: string,
  extractedAtNorm: string,
  expectedSha: string,
  attemptId: string,
): string {
  const hash12 = expectedSha.slice(0, 12);
  const attemptSuffix = attemptId.replace(/-/g, "").slice(0, 8);
  return `pcp/${referenceDate}/${extractedAtNorm}-${hash12}-${attemptSuffix}.xlsx`;
}

// -------- Handlers ----------------------------------------------------------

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
  const source = "pcp-connect"; // fixed server-side; NOT used in path

  // Reuse-by-content: same expected_sha256 already committed → short-circuit.
  {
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

  // Find existing ingestion by idempotency_key (not by internal_path anymore).
  const { data: existingIng } = await admin
    .from("pcp_ingestions")
    .select("id, internal_path")
    .eq("idempotency_key", idem)
    .maybeSingle();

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

    // Look for an active reserved attempt to REPLAY (atomic swap).
    const { data: live } = await admin
      .from("pcp_ingestion_attempts")
      .select("id, reservation_token_version, state")
      .eq("ingestion_id", ingestionId)
      .in("state", ["reserved", "processing"])
      .maybeSingle();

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
      internalPath = existingIng.internal_path;
    } else {
      // No live attempt: create a fresh one and rebuild the path deterministically.
      attemptId = crypto.randomUUID();
      internalPath = buildInternalPath(referenceDate, extractedNorm, expectedSha, attemptId);
      const { data: created, error } = await admin
        .from("pcp_ingestion_attempts")
        .insert({
          id: attemptId,
          ingestion_id: ingestionId,
          state: "reserved",
          reservation_token_hash: newHash,
          reservation_token_version: 1,
          commit_deadline: commitDeadline,
        })
        .select("id, reservation_token_version").single();
      if (error) return json({ error: "attempt_insert_failed", detail: error.message }, 500);
      attemptVersion = created.reservation_token_version;
      // Keep row's internal_path in sync (path depends on the new attempt id).
      await admin.from("pcp_ingestions")
        .update({ internal_path: internalPath, updated_at: new Date().toISOString() })
        .eq("id", ingestionId);
    }
  } else {
    // Brand-new ingestion: pre-generate attempt id so the path is deterministic.
    attemptId = crypto.randomUUID();
    internalPath = buildInternalPath(referenceDate, extractedNorm, expectedSha, attemptId);

    const { data: created, error } = await admin
      .from("pcp_ingestions")
      .insert({
        source,
        idempotency_key: idem,
        reference_date: referenceDate,
        extracted_at: extractedAtIso,
        internal_path: internalPath,
        expected_sha256: expectedSha,
        size_bytes: sizeBytes,
        status: "reserved",
      })
      .select("id").single();
    if (error) return json({ error: "ingestion_insert_failed", detail: error.message }, 500);
    ingestionId = created.id;

    const { data: att, error: attErr } = await admin
      .from("pcp_ingestion_attempts")
      .insert({
        id: attemptId,
        ingestion_id: ingestionId,
        state: "reserved",
        reservation_token_hash: newHash,
        reservation_token_version: 1,
        commit_deadline: commitDeadline,
      })
      .select("id, reservation_token_version").single();
    if (attErr) return json({ error: "attempt_insert_failed", detail: attErr.message }, 500);
    attemptVersion = att.reservation_token_version;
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

  // Flat F0.3-r3 contract — 8 mandatory fields at top level.
  // `signed_upload_url` is an auxiliary convenience, NOT a replacement.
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
    signed_upload_url: signed.signedUrl, // auxiliary only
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
  const { data: list } = await storageAdmin.storage.from(BUCKET).list("pcp", { limit: 1000 });
  if (list && list.length) {
    // Recursive-ish cleanup for POC: list per reference-date subfolders.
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
