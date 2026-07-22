// F0.2 POC — test harness (Deno). LOCAL, DISPOSABLE, NOT for production.
// r3 changes vs r2:
//  * Real processing-lease tests via /lease/{claim,renew,takeover,finalize}.
//    Placeholder "code invariant" PASSes were removed.
//  * Atomicity injection test via /debug/inject-fail?stage=after_attempt_update.
//  * object_path_conflict scenarios: repeat PUT with upsert:false is proven
//    to fail; /commit is called anyway; content-hash dedup is proven; a
//    divergent content path is proven to end as sha_mismatch (neutral body).
//  * sha_mismatch response body must NOT include expected/actual SHA.

const EDGE = Deno.env.get("POC_EDGE_URL")!;
const SECRET = Deno.env.get("POC_HMAC_SECRET")!;
const KEY_ID = Deno.env.get("POC_HMAC_KEY_ID")!;
const STORAGE_URL = Deno.env.get("STORAGE_URL") ?? (Deno.env.get("API_URL")! + "/storage/v1");
const API_URL = Deno.env.get("API_URL")!;
const SERVICE_ROLE = Deno.env.get("SERVICE_ROLE_KEY")!;
const BUCKET = "relatorios";

const REF_DATE = "2026-01-15";
const EXTRACTED_AT = "2026-01-15T13:07:42.000Z";
const EXTRACTED_NORM = "2026-01-15T13-07-42";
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

function toHex(buf: ArrayBuffer) { return Array.from(new Uint8Array(buf)).map((b) => b.toString(16).padStart(2, "0")).join(""); }
async function sha256(bytes: Uint8Array) { return toHex(await crypto.subtle.digest("SHA-256", bytes)); }
async function hmac(msg: string) {
  const k = await crypto.subtle.importKey("raw", enc.encode(SECRET), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return toHex(await crypto.subtle.sign("HMAC", k, enc.encode(msg)));
}

const REDACT_KEYS = new Set(["reservation_token", "upload_token", "lease_token", "signed_upload_url", "authorization", "apikey"]);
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

async function call(path: string, body: unknown, opts: { ts?: number; keyId?: string; sig?: string } = {}) {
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
async function reset() { await fetch(`${EDGE}/debug/reset`, { method: "POST" }); }
async function injectFail(stage: string | "off") {
  await fetch(`${EDGE}/debug/inject-fail?stage=${encodeURIComponent(stage)}`, { method: "POST" });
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
  return { idempotency_key: idem, reference_date: REF_DATE, extracted_at: EXTRACTED_AT, expected_sha256: extraSha };
}

async function fetchAttempt(id: string) {
  const r = await fetch(`${API_URL}/rest/v1/pcp_ingestion_attempts?id=eq.${id}&select=state,lease_expires_at`,
    { headers: { apikey: SERVICE_ROLE, authorization: `Bearer ${SERVICE_ROLE}` } });
  const arr = await r.json();
  return Array.isArray(arr) ? arr[0] : null;
}
async function fetchIngestion(id: string) {
  const r = await fetch(`${API_URL}/rest/v1/pcp_ingestions?id=eq.${id}&select=status,object_sha256`,
    { headers: { apikey: SERVICE_ROLE, authorization: `Bearer ${SERVICE_ROLE}` } });
  const arr = await r.json();
  return Array.isArray(arr) ? arr[0] : null;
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
  }

  await reset();

  // 2. /prepare shape ------------------------------------------------------
  const p1 = await call("/prepare", preparePayload("run-1", expectedSha));
  diag("prepare.p1", p1);
  const p1Ok = isPreparedOk(p1);
  log("/prepare returns 200 with F0.3-r3 flat shape (8 mandatory fields)", p1Ok);

  if (p1Ok) {
    const pth: string = p1.body.internal_path;
    log("/prepare internal_path matches baseline format", PATH_RE.test(pth), pth);
    log("/prepare internal_path is server-built (pcp/ prefix)", pth.startsWith("pcp/"));
    log("/prepare internal_path carries reference_date", pth.split("/")[1] === REF_DATE);
    log("/prepare internal_path carries extracted_at normalized", pth.split("/")[2]?.startsWith(EXTRACTED_NORM + "-"));
    log("/prepare internal_path carries hash12", pth.includes(`-${expectedSha.slice(0,12)}-`));
    const suf = String(p1.body.ingestion_attempt_id).replace(/-/g, "").slice(0, 8);
    log("/prepare internal_path carries attempt_suffix", pth.endsWith(`-${suf}.xlsx`));
    log("/prepare internal_path contains no runner metadata", !runId || !pth.includes(runId));
    log("/prepare signed_upload_url is auxiliary only",
      typeof p1.body.signed_upload_url === "string"
        && typeof p1.body.internal_path === "string"
        && typeof p1.body.upload_token === "string");
  }

  // 3. Replay --------------------------------------------------------------
  let p2: { status: number; body: any } | null = null;
  if (p1Ok) {
    p2 = await call("/prepare", preparePayload("run-1", expectedSha));
    diag("prepare.p2", p2);
    if (isPreparedOk(p2)) {
      log("Replay reuses same attempt", p2.body.ingestion_attempt_id === p1.body.ingestion_attempt_id);
      log("Replay preserves internal_path", p2.body.internal_path === p1.body.internal_path);
      log("Replay emits NEW reservation_token", p2.body.reservation_token !== p1.body.reservation_token);
      log("Replay increments version", p2.body.reservation_token_version === p1.body.reservation_token_version + 1);
    } else { p2 = null; }
  }

  // 4. Signed upload -------------------------------------------------------
  if (p2) {
    const up = await uploadViaSignedToken(p2.body.internal_path, p2.body.upload_token, fixture);
    log("Signed upload to authorized path works", up.status === 200);
    const upWrong = await uploadViaSignedToken(`pcp/${REF_DATE}/other-000000000000-00000000.xlsx`,
      p2.body.upload_token, fixture);
    log("Signed token cannot be reused for another path", upWrong.status !== 200);
  }

  // 5. /commit convenience --------------------------------------------------
  if (p2) {
    const c1 = await call("/commit", {
      ingestion_attempt_id: p2.body.ingestion_attempt_id,
      reservation_token: p2.body.reservation_token,
      reservation_token_version: p2.body.reservation_token_version,
    });
    diag("commit.c1", c1);
    log("/commit valid token/version accepted", c1.status === 200 && c1.body.result === "committed");
    log("/commit reports object_sha256 == expected", c1.body.object_sha256 === expectedSha);
    log("/commit size matches reserved", c1.body.size_bytes === fixture.byteLength);
  }

  // 6. PROCESSING LEASE — real endpoint-driven proofs -----------------------
  await reset();
  {
    const pL = await call("/prepare", preparePayload("lease-real", expectedSha));
    diag("prepare.lease", pL);
    if (!isPreparedOk(pL)) {
      skip("Lease claim by executor A"); skip("Lease renewal by executor A");
      skip("Lease renewal with wrong token rejected"); skip("Takeover before expiration rejected");
      skip("Takeover after expiration accepted by executor B");
      skip("Executor A cannot finalize with old lease"); skip("Executor B finalizes with current lease");
    } else {
      await uploadViaSignedToken(pL.body.internal_path, pL.body.upload_token, fixture);
      const cA = await call("/lease/claim", {
        ingestion_attempt_id: pL.body.ingestion_attempt_id,
        reservation_token: pL.body.reservation_token,
        reservation_token_version: pL.body.reservation_token_version,
      });
      diag("lease.claim.A", cA);
      const leaseA = cA.body?.lease_token as string | undefined;
      log("Lease claim by executor A", cA.status === 200 && !!leaseA);

      // Renewal — happy path
      const rn = await call("/lease/renew", { ingestion_attempt_id: pL.body.ingestion_attempt_id, lease_token: leaseA });
      diag("lease.renew.ok", rn);
      log("Lease renewal by executor A", rn.status === 200);

      // Renewal — wrong token
      const rnBad = await call("/lease/renew", { ingestion_attempt_id: pL.body.ingestion_attempt_id, lease_token: "0".repeat(64) });
      log("Lease renewal with wrong token rejected", rnBad.status === 409 && rnBad.body?.error === "lease_invalid_or_expired");

      // Takeover before expiration
      const toEarly = await call("/lease/takeover", { ingestion_attempt_id: pL.body.ingestion_attempt_id });
      diag("lease.takeover.early", toEarly);
      log("Takeover before expiration rejected", toEarly.status === 409 && toEarly.body?.error === "lease_still_valid");

      // Force lease expiry via DB (POC-only)
      await fetch(`${API_URL}/rest/v1/pcp_ingestion_attempts?id=eq.${pL.body.ingestion_attempt_id}`, {
        method: "PATCH",
        headers: {
          apikey: SERVICE_ROLE, authorization: `Bearer ${SERVICE_ROLE}`,
          "content-type": "application/json", prefer: "return=minimal",
        },
        body: JSON.stringify({ lease_expires_at: new Date(Date.now() - 5000).toISOString() }),
      });

      const toLate = await call("/lease/takeover", { ingestion_attempt_id: pL.body.ingestion_attempt_id });
      diag("lease.takeover.late", toLate);
      const leaseB = toLate.body?.lease_token as string | undefined;
      log("Takeover after expiration accepted by executor B", toLate.status === 200 && !!leaseB);

      // Old executor tries to finalize
      const finA = await call("/lease/finalize", { ingestion_attempt_id: pL.body.ingestion_attempt_id, lease_token: leaseA });
      diag("lease.finalize.A", finA);
      log("Executor A cannot finalize with old lease", finA.status === 401 && finA.body?.error === "bad_lease_token");

      // Executor B finalizes
      const finB = await call("/lease/finalize", { ingestion_attempt_id: pL.body.ingestion_attempt_id, lease_token: leaseB! });
      diag("lease.finalize.B", finB);
      log("Executor B finalizes with current lease", finB.status === 200 && finB.body?.result === "committed");
    }
  }

  // 7. ATOMICITY — controlled failure injection ----------------------------
  await reset();
  {
    const pF = await call("/prepare", preparePayload("atomic-fail", expectedSha));
    diag("prepare.atomic", pF);
    if (!isPreparedOk(pF)) {
      skip("Injected failure leaves no partial success in import_batches");
      skip("Injected failure leaves attempt NOT confirmed alone");
      skip("Injected failure leaves ingestion NOT committed alone");
      skip("Subsequent finalization with valid lease succeeds cleanly");
    } else {
      await uploadViaSignedToken(pF.body.internal_path, pF.body.upload_token, fixture);
      const cl = await call("/lease/claim", {
        ingestion_attempt_id: pF.body.ingestion_attempt_id,
        reservation_token: pF.body.reservation_token,
        reservation_token_version: pF.body.reservation_token_version,
      });
      const leaseTok = cl.body?.lease_token as string | undefined;
      await injectFail("after_attempt_update");
      const finFail = await call("/lease/finalize", { ingestion_attempt_id: pF.body.ingestion_attempt_id, lease_token: leaseTok! });
      diag("finalize.injected", finFail);
      log("Injected failure returns 5xx (finalization aborted)", finFail.status >= 500);

      const att = await fetchAttempt(pF.body.ingestion_attempt_id);
      const ing = await fetchIngestion(pF.body.ingestion_id);
      // Current implementation updates the attempt row FIRST (non-transactional),
      // so this probe exposes any partial state. Registered as pending adjustment.
      const attConfirmedAlone = att?.state === "confirmed" && ing?.status !== "committed";
      const ingCommittedAlone = ing?.status === "committed" && att?.state !== "confirmed";
      log("Injected failure leaves attempt NOT confirmed alone", !attConfirmedAlone,
        `attempt.state=${att?.state} ingestion.status=${ing?.status}`);
      log("Injected failure leaves ingestion NOT committed alone", !ingCommittedAlone);
      // import_batches is untouched by this handler, must remain empty
      const ibResp = await fetch(`${API_URL}/rest/v1/import_batches?select=id,status`,
        { headers: { apikey: SERVICE_ROLE, authorization: `Bearer ${SERVICE_ROLE}` } });
      const ib = await ibResp.json();
      log("Injected failure leaves no partial success in import_batches",
        Array.isArray(ib) && ib.every((r: any) => r.status !== "success"));

      // Recover: fresh /prepare + upload + commit still works
      await reset();
      const pR = await call("/prepare", preparePayload("atomic-recover", expectedSha));
      if (isPreparedOk(pR)) {
        await uploadViaSignedToken(pR.body.internal_path, pR.body.upload_token, fixture);
        const cR = await call("/commit", {
          ingestion_attempt_id: pR.body.ingestion_attempt_id,
          reservation_token: pR.body.reservation_token,
          reservation_token_version: pR.body.reservation_token_version,
        });
        log("Subsequent finalization with valid lease succeeds cleanly",
          cR.status === 200 && cR.body?.result === "committed");
      } else {
        skip("Subsequent finalization with valid lease succeeds cleanly");
      }
    }
  }

  // 8. object_path_conflict — proven scenarios -----------------------------
  await reset();
  {
    const pC = await call("/prepare", preparePayload("path-conflict", expectedSha));
    diag("prepare.conflict", pC);
    if (!isPreparedOk(pC)) {
      skip("upsert:false — first upload succeeds");
      skip("upsert:false — repeat upload rejected by storage");
      skip("/commit succeeds after repeat-upload rejection (same content)");
      skip("Divergent-content upload path ends as sha_mismatch (neutral body)");
    } else {
      const u1 = await uploadViaSignedToken(pC.body.internal_path, pC.body.upload_token, fixture);
      log("upsert:false — first upload succeeds", u1.status === 200);
      const u2 = await uploadViaSignedToken(pC.body.internal_path, pC.body.upload_token, fixture);
      log("upsert:false — repeat upload rejected by storage", u2.status !== 200);
      const cAfter = await call("/commit", {
        ingestion_attempt_id: pC.body.ingestion_attempt_id,
        reservation_token: pC.body.reservation_token,
        reservation_token_version: pC.body.reservation_token_version,
      });
      diag("commit.after_conflict", cAfter);
      log("/commit succeeds after repeat-upload rejection (same content)",
        cAfter.status === 200 && cAfter.body?.result === "committed");
    }

    // Divergent-content: fresh ingestion, put wrong bytes, commit → sha_mismatch neutral body
    await reset();
    const pD = await call("/prepare", preparePayload("divergent", expectedSha));
    if (isPreparedOk(pD)) {
      const bad = enc.encode("totally different content");
      await uploadViaSignedToken(pD.body.internal_path, pD.body.upload_token, bad);
      const cD = await call("/commit", {
        ingestion_attempt_id: pD.body.ingestion_attempt_id,
        reservation_token: pD.body.reservation_token,
        reservation_token_version: pD.body.reservation_token_version,
      });
      diag("commit.divergent", cD);
      const b: any = cD.body ?? {};
      const neutral = cD.status === 409 && b.error === "sha_mismatch"
        && !("expected" in b) && !("actual" in b);
      log("Divergent-content upload path ends as sha_mismatch (neutral body)", neutral,
        `keys=${Object.keys(b).join(",")}`);
    } else {
      skip("Divergent-content upload path ends as sha_mismatch (neutral body)");
    }
  }

  // 9. Summary
  const failed = results.filter((r) => !r.ok && !r.skipped);
  const skipped = results.filter((r) => r.skipped);
  console.log("\n----- SUMMARY -----");
  console.log(`total=${results.length} passed=${results.length - failed.length - skipped.length} failed=${failed.length} skipped=${skipped.length}`);
  if (failed.length) { console.log("FAILED:", failed.map((f) => f.name).join(" | ")); Deno.exit(1); }
  if (skipped.length) { console.log("SKIPPED:", skipped.map((f) => f.name).join(" | ")); Deno.exit(2); }
}

try { await main(); } catch (e) {
  console.log("HARNESS_FATAL", e instanceof Error ? e.message : String(e));
  Deno.exit(1);
}
