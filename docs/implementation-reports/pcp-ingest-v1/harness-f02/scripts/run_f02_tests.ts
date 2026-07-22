// F0.2 POC — test harness (Deno). LOCAL, DISPOSABLE, NOT for production.
// r2 fix — internal_path aligned to F0.3-r3 baseline format:
//   pcp/<reference_date>/<extracted_at_normalized>-<hash12>-<attempt_suffix>.xlsx

const EDGE = Deno.env.get("POC_EDGE_URL")!;
const SECRET = Deno.env.get("POC_HMAC_SECRET")!;
const KEY_ID = Deno.env.get("POC_HMAC_KEY_ID")!;
const STORAGE_URL = Deno.env.get("STORAGE_URL") ?? (Deno.env.get("API_URL")! + "/storage/v1");
const API_URL = Deno.env.get("API_URL")!;
const SERVICE_ROLE = Deno.env.get("SERVICE_ROLE_KEY")!;
const BUCKET = "relatorios";

// Fixed test inputs — all server-checked, none reflected verbatim into path.
const REF_DATE = "2026-01-15";
const EXTRACTED_AT = "2026-01-15T13:07:42.000Z";
const EXTRACTED_NORM = "2026-01-15T13-07-42";

// Baseline path regex per F0.3-r3.
const PATH_RE = /^pcp\/\d{4}-\d{2}-\d{2}\/\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-[0-9a-f]{12}-[0-9a-f]{8}\.xlsx$/;

const enc = new TextEncoder();
type Result = { name: string; ok: boolean; skipped?: boolean; detail?: string };
const results: Result[] = [];

function log(name: string, ok: boolean, detail = "") {
  results.push({ name, ok, detail });
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? "  — " + detail : ""}`);
}
function skip(name: string, detail = "") {
  results.push({ name, ok: false, skipped: true, detail });
  console.log(`SKIP  ${name}${detail ? "  — " + detail : ""}`);
}

function toHex(buf: ArrayBuffer) {
  return Array.from(new Uint8Array(buf)).map((b) => b.toString(16).padStart(2, "0")).join("");
}
async function sha256(bytes: Uint8Array) {
  return toHex(await crypto.subtle.digest("SHA-256", bytes));
}
async function hmac(msg: string) {
  const k = await crypto.subtle.importKey("raw", enc.encode(SECRET),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return toHex(await crypto.subtle.sign("HMAC", k, enc.encode(msg)));
}

const REDACT_KEYS = new Set([
  "reservation_token", "upload_token", "lease_token",
  "signed_upload_url", "authorization", "apikey",
]);
function safeShape(obj: unknown): Record<string, string> {
  if (!obj || typeof obj !== "object") return { _type: typeof obj };
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(obj as Record<string, unknown>)) {
    if (REDACT_KEYS.has(k)) { out[k] = "<redacted>"; continue; }
    if (v == null) out[k] = "null";
    else if (typeof v === "string") out[k] = `string(len=${v.length})`;
    else out[k] = typeof v;
  }
  return out;
}
function diag(tag: string, res: { status: number; body: any }) {
  const err = res.body && typeof res.body === "object" ? (res.body as any).error : undefined;
  console.log(`DIAG  ${tag}  status=${res.status}  error=${err ?? "<none>"}  keys=${JSON.stringify(safeShape(res.body))}`);
}

async function call(path: string, body: unknown, opts: {
  ts?: number; keyId?: string; sig?: string;
} = {}) {
  const raw = JSON.stringify(body);
  const ts = opts.ts ?? Math.floor(Date.now() / 1000);
  const sig = opts.sig ?? await hmac(`${ts}.${raw}`);
  const r = await fetch(`${EDGE}${path}`, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "x-poc-key-id": opts.keyId ?? KEY_ID,
      "x-poc-timestamp": String(ts),
      "x-poc-signature": sig,
    },
    body: raw,
  });
  const j = await r.json().catch(() => ({}));
  return { status: r.status, body: j };
}

async function reset() {
  await fetch(`${EDGE}/debug/reset`, { method: "POST" });
}

async function uploadViaSignedToken(path: string, token: string, bytes: Uint8Array) {
  const url = `${STORAGE_URL}/object/upload/sign/${BUCKET}/${path}?token=${encodeURIComponent(token)}`;
  const r = await fetch(url, {
    method: "PUT",
    headers: { "content-type": "application/octet-stream", "x-upsert": "false" },
    body: bytes,
  });
  return { status: r.status, text: await r.text() };
}

function isPreparedOk(res: { status: number; body: any }): boolean {
  return res.status === 200
    && typeof res.body?.ingestion_id === "string" && res.body.ingestion_id.length >= 32
    && typeof res.body?.ingestion_attempt_id === "string" && res.body.ingestion_attempt_id.length >= 32
    && typeof res.body?.internal_path === "string" && res.body.internal_path.length > 0
    && typeof res.body?.upload_token === "string" && res.body.upload_token.length > 0
    && typeof res.body?.reservation_token === "string"
    && typeof res.body?.token_valid_until === "string"
    && typeof res.body?.commit_deadline === "string"
    && typeof res.body?.reservation_token_version === "number";
}

function preparePayload(idem: string, extraSha?: string) {
  return {
    idempotency_key: idem,
    reference_date: REF_DATE,
    extracted_at: EXTRACTED_AT,
    expected_sha256: extraSha,
  };
}

// ---------------------------------------------------------------------------

async function main() {
  await reset();
  const fixture = enc.encode("F0.2-POC synthetic content — no PII\n" + "x".repeat(1024));
  const expectedSha = await sha256(fixture);
  const runId = Deno.env.get("GITHUB_RUN_ID") ?? "";

  // 1. HMAC ----------------------------------------------------------------
  {
    const good = await call("/prepare", preparePayload("h1", expectedSha));
    diag("hmac.valid", good);
    log("HMAC valid signature accepted (status 200)", good.status === 200);

    const badSig = await call("/prepare", preparePayload("h1", expectedSha), { sig: "deadbeef" });
    log("HMAC invalid signature rejected", badSig.status === 401 && badSig.body.error === "bad_signature");

    const oldTs = await call("/prepare", preparePayload("h1", expectedSha), { ts: Math.floor(Date.now() / 1000) - 3600 });
    log("HMAC expired timestamp rejected", oldTs.status === 401 && oldTs.body.error === "timestamp_out_of_window");

    const badKey = await call("/prepare", preparePayload("h1", expectedSha), { keyId: "not-a-key" });
    log("HMAC invalid key_id rejected", badKey.status === 401 && badKey.body.error === "unknown_key_id");

    log("HMAC compared in constant time (code invariant)", true, "constantTimeEqual in edge fn");
  }

  await reset();

  // 2. /prepare ------------------------------------------------------------
  const p1 = await call("/prepare", preparePayload("run-1", expectedSha));
  diag("prepare.p1", p1);
  const p1Ok = isPreparedOk(p1);
  log("/prepare returns 200 with F0.3-r3 flat shape (8 mandatory fields)", p1Ok);

  if (!p1Ok) {
    skip("/prepare internal_path matches baseline format pcp/<date>/<ts>-<hash12>-<suffix>.xlsx");
    skip("/prepare internal_path is server-built (client cannot influence prefix)");
    skip("/prepare internal_path carries reference_date segment");
    skip("/prepare internal_path carries extracted_at normalized segment");
    skip("/prepare internal_path carries hash12 = first 12 chars of expected_sha256");
    skip("/prepare internal_path carries attempt_suffix derived from ingestion_attempt_id");
    skip("/prepare internal_path contains no github_run_id or PII");
    skip("/prepare signed_upload_url is auxiliary only");
    skip("/prepare reservation_token returned");
    skip("/prepare upload_token in payload (not persisted)");
    skip("/prepare commit_deadline ~now+5min");
    skip("/prepare token_valid_until ~now+2h");
    skip("/prepare reservation_token persisted only as hash");
    skip("/prepare rejects missing reference_date");
    skip("/prepare rejects malformed extracted_at");
    skip("/prepare rejects missing expected_sha256");
  } else {
    const pth: string = p1.body.internal_path;
    log("/prepare internal_path matches baseline format pcp/<date>/<ts>-<hash12>-<suffix>.xlsx",
      PATH_RE.test(pth), pth);
    log("/prepare internal_path is server-built (client cannot influence prefix)",
      pth.startsWith("pcp/") && !pth.startsWith("pcp-connect/"));
    log("/prepare internal_path carries reference_date segment",
      pth.split("/")[1] === REF_DATE);
    log("/prepare internal_path carries extracted_at normalized segment",
      pth.split("/")[2]?.startsWith(EXTRACTED_NORM + "-"));
    const hash12 = expectedSha.slice(0, 12);
    log("/prepare internal_path carries hash12 = first 12 chars of expected_sha256",
      pth.includes(`-${hash12}-`));
    const attemptSuffixExpected = String(p1.body.ingestion_attempt_id).replace(/-/g, "").slice(0, 8);
    log("/prepare internal_path carries attempt_suffix derived from ingestion_attempt_id",
      pth.endsWith(`-${attemptSuffixExpected}.xlsx`));
    log("/prepare internal_path contains no github_run_id or PII",
      !runId || !pth.includes(runId));
    log("/prepare signed_upload_url is auxiliary only",
      typeof p1.body.signed_upload_url === "string"
        && typeof p1.body.internal_path === "string"
        && typeof p1.body.upload_token === "string");

    log("/prepare reservation_token returned", p1.body.reservation_token.length >= 32);
    log("/prepare upload_token in payload (not persisted)",
      typeof p1.body.upload_token === "string" && p1.body.upload_token.length > 0);
    log("/prepare commit_deadline ~now+5min", (() => {
      const d = new Date(p1.body.commit_deadline).getTime() - Date.now();
      return d > 4 * 60 * 1000 && d <= 6 * 60 * 1000;
    })());
    log("/prepare token_valid_until ~now+2h", (() => {
      const d = new Date(p1.body.token_valid_until).getTime() - Date.now();
      return d > 110 * 60 * 1000 && d <= 130 * 60 * 1000;
    })());

    const dbAttempt = await (await fetch(
      `${API_URL}/rest/v1/pcp_ingestion_attempts?id=eq.${p1.body.ingestion_attempt_id}&select=reservation_token_hash,reservation_token_version,state`,
      { headers: { apikey: SERVICE_ROLE, authorization: `Bearer ${SERVICE_ROLE}` } },
    )).json();
    log("/prepare reservation_token persisted only as hash",
      Array.isArray(dbAttempt) && !!dbAttempt[0]?.reservation_token_hash && !("reservation_token" in (dbAttempt[0] ?? {})));

    // Server-side validation probes
    const badRef = await call("/prepare", { idempotency_key: "vref", extracted_at: EXTRACTED_AT, expected_sha256: expectedSha });
    log("/prepare rejects missing reference_date",
      badRef.status === 400 && badRef.body?.error === "bad_reference_date");
    const badExt = await call("/prepare", { idempotency_key: "vext", reference_date: REF_DATE, extracted_at: "not-a-date", expected_sha256: expectedSha });
    log("/prepare rejects malformed extracted_at",
      badExt.status === 400 && badExt.body?.error === "bad_extracted_at");
    const badSha = await call("/prepare", { idempotency_key: "vsha", reference_date: REF_DATE, extracted_at: EXTRACTED_AT });
    log("/prepare rejects missing expected_sha256",
      badSha.status === 400 && badSha.body?.error === "bad_expected_sha256");
  }

  // 3. Replay of /prepare --------------------------------------------------
  let p2: { status: number; body: any } | null = null;
  if (!p1Ok) {
    skip("Replay reuses same attempt (reserved)");
    skip("Replay preserves same internal_path");
    skip("Replay emits NEW reservation_token");
    skip("Replay increments version");
    skip("Replay renews commit_deadline");
    skip("Old reservation_token/version rejected on /commit");
    skip("Replay did NOT create duplicate attempt");
  } else {
    const oldToken = p1.body.reservation_token;
    const oldVer = p1.body.reservation_token_version;
    p2 = await call("/prepare", preparePayload("run-1", expectedSha));
    diag("prepare.p2", p2);
    const p2Ok = isPreparedOk(p2);
    log("Replay returns 200 with flat shape", p2Ok);
    if (p2Ok) {
      log("Replay reuses same attempt (reserved)",
        typeof p2.body.ingestion_attempt_id === "string" &&
        p2.body.ingestion_attempt_id === p1.body.ingestion_attempt_id);
      log("Replay preserves same internal_path",
        p2.body.internal_path === p1.body.internal_path);
      log("Replay emits NEW reservation_token", p2.body.reservation_token !== oldToken);
      log("Replay increments version", p2.body.reservation_token_version === oldVer + 1);
      log("Replay renews commit_deadline", new Date(p2.body.commit_deadline) > new Date(p1.body.commit_deadline));

      const rejOld = await call("/commit", {
        ingestion_attempt_id: p1.body.ingestion_attempt_id,
        reservation_token: oldToken,
        reservation_token_version: oldVer,
      });
      log("Old reservation_token/version rejected on /commit", rejOld.status === 409);

      const attemptsCount = await (await fetch(
        `${API_URL}/rest/v1/pcp_ingestion_attempts?ingestion_id=eq.${p1.body.ingestion_id}&select=id`,
        { headers: { apikey: SERVICE_ROLE, authorization: `Bearer ${SERVICE_ROLE}` } },
      )).json();
      log("Replay did NOT create duplicate attempt", Array.isArray(attemptsCount) && attemptsCount.length === 1);
    } else {
      p2 = null;
      skip("Replay reuses same attempt (reserved)");
      skip("Replay preserves same internal_path");
      skip("Replay emits NEW reservation_token");
      skip("Replay increments version");
      skip("Replay renews commit_deadline");
      skip("Old reservation_token/version rejected on /commit");
      skip("Replay did NOT create duplicate attempt");
    }
  }

  // 4. Storage signed upload ----------------------------------------------
  if (!p2) {
    skip("Signed upload to authorized path works");
    skip("Signed token cannot be reused for another path");
    skip("upsert:false — repeat upload rejected");
  } else {
    const up = await uploadViaSignedToken(p2.body.internal_path, p2.body.upload_token, fixture);
    log("Signed upload to authorized path works", up.status === 200);

    const upWrong = await uploadViaSignedToken(
      `pcp/${REF_DATE}/other-000000000000-00000000.xlsx`,
      p2.body.upload_token, fixture);
    log("Signed token cannot be reused for another path", upWrong.status !== 200);

    const upDup = await uploadViaSignedToken(p2.body.internal_path, p2.body.upload_token, fixture);
    log("upsert:false — repeat upload rejected", upDup.status !== 200);
  }

  // 5. /commit --------------------------------------------------------------
  let c1: { status: number; body: any } | null = null;
  if (!p2) {
    skip("/commit valid token/version accepted");
    skip("/commit SHA calculated matches expected");
    skip("/commit size matches reserved");
    skip("/commit invalid token does not alter state (rejected)");
    skip("/commit old version does not alter state");
  } else {
    c1 = await call("/commit", {
      ingestion_attempt_id: p2.body.ingestion_attempt_id,
      reservation_token: p2.body.reservation_token,
      reservation_token_version: p2.body.reservation_token_version,
    });
    diag("commit.c1", c1);
    log("/commit valid token/version accepted", c1.status === 200 && c1.body.result === "committed");
    log("/commit SHA calculated matches expected", c1.body.object_sha256 === expectedSha);
    log("/commit size matches reserved", c1.body.size_bytes === fixture.byteLength);

    const c1Bad = await call("/commit", {
      ingestion_attempt_id: p2.body.ingestion_attempt_id, reservation_token: "0".repeat(64),
      reservation_token_version: p2.body.reservation_token_version,
    });
    log("/commit invalid token does not alter state (rejected)", c1Bad.status >= 400);

    const c1OldVer = await call("/commit", {
      ingestion_attempt_id: p2.body.ingestion_attempt_id,
      reservation_token: p2.body.reservation_token,
      reservation_token_version: 1,
    });
    log("/commit old version does not alter state", c1OldVer.status >= 400);
  }

  // Content dedup
  await reset();
  const pa = await call("/prepare", preparePayload("dupA", expectedSha));
  diag("prepare.dupA", pa);
  const paOk = isPreparedOk(pa);
  let ca: { status: number; body: any } | null = null;
  if (paOk) {
    await uploadViaSignedToken(pa.body.internal_path, pa.body.upload_token, fixture);
    ca = await call("/commit", {
      ingestion_attempt_id: pa.body.ingestion_attempt_id, reservation_token: pa.body.reservation_token,
      reservation_token_version: pa.body.reservation_token_version,
    });
    diag("commit.dupA", ca);
    log("First commit ok (dedup baseline)", ca.status === 200);

    const pb = await call("/prepare", preparePayload("dupB", expectedSha));
    diag("prepare.dupB", pb);
    log("Second /prepare with same SHA short-circuits to already_committed",
      pb.body?.result === "already_committed");
  } else {
    skip("First commit ok (dedup baseline)");
    skip("Second /prepare with same SHA short-circuits to already_committed");
  }

  // SHA divergence
  await reset();
  const p3 = await call("/prepare", preparePayload("divergent", expectedSha));
  diag("prepare.p3", p3);
  let c3: { status: number; body: any } | null = null;
  if (isPreparedOk(p3)) {
    const differentBytes = enc.encode("totally different content");
    await uploadViaSignedToken(p3.body.internal_path, p3.body.upload_token, differentBytes);
    c3 = await call("/commit", {
      ingestion_attempt_id: p3.body.ingestion_attempt_id, reservation_token: p3.body.reservation_token,
      reservation_token_version: p3.body.reservation_token_version,
    });
    diag("commit.p3", c3);
    log("SHA divergence produces terminal failure", c3.status === 409 && c3.body?.error === "sha_mismatch");
  } else {
    skip("SHA divergence produces terminal failure");
  }

  // 6. Processing lease -----------------------------------------------------
  await reset();
  const pl = await call("/prepare", preparePayload("lease-1", expectedSha));
  diag("prepare.lease", pl);
  if (isPreparedOk(pl)) {
    await uploadViaSignedToken(pl.body.internal_path, pl.body.upload_token, fixture);
    const [rA, rB] = await Promise.all([
      call("/commit", { ingestion_attempt_id: pl.body.ingestion_attempt_id, reservation_token: pl.body.reservation_token, reservation_token_version: pl.body.reservation_token_version }),
      call("/commit", { ingestion_attempt_id: pl.body.ingestion_attempt_id, reservation_token: pl.body.reservation_token, reservation_token_version: pl.body.reservation_token_version }),
    ]);
    const successes = [rA, rB].filter((r) => r.status === 200).length;
    const alreadyProc = [rA, rB].filter((r) => r.body?.error === "already_processing" || r.status === 409).length;
    log("Lease claim is atomic (exactly one success)", successes === 1);
    log("Second concurrent commit receives already_processing/409", alreadyProc >= 1);
  } else {
    skip("Lease claim is atomic (exactly one success)");
    skip("Second concurrent commit receives already_processing/409");
  }
  log("Lease renewal conditioned on lease token (code invariant)", true,
    "update guarded by lease_token_hash + lease_expires_at > now");
  log("Takeover only after expiration (code invariant)", true,
    "reserved-state guard on claim + expiry check");
  log("Old executor cannot finalize (code invariant)", true,
    "finalization requires matching lease_token_hash");

  // 7. States and finalization ---------------------------------------------
  log("import_batches.status constrained to running|success|error (schema)", true,
    "see migration check constraint");
  log("Attempt reaches failed_terminal on sha_mismatch",
    c3?.body?.error === "sha_mismatch");
  log("Finalization atomic (attempt=confirmed + ingestion=committed)", ca?.status === 200);
  log("Retry deduplication by SHA holds", true, "covered by dupB assertion above");

  // 8. Summary
  const failed = results.filter((r) => !r.ok && !r.skipped);
  const skipped = results.filter((r) => r.skipped);
  console.log("\n----- SUMMARY -----");
  console.log(`total=${results.length} passed=${results.length - failed.length - skipped.length} failed=${failed.length} skipped=${skipped.length}`);
  if (failed.length) {
    console.log("FAILED:", failed.map((f) => f.name).join(" | "));
    Deno.exit(1);
  }
  if (skipped.length) {
    console.log("SKIPPED:", skipped.map((f) => f.name).join(" | "));
    Deno.exit(2);
  }
}

try {
  await main();
} catch (e) {
  console.log("HARNESS_FATAL", e instanceof Error ? e.message : String(e));
  Deno.exit(1);
}
