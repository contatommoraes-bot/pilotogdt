import type { SupabaseClient } from "@supabase/supabase-js";
import { supabaseAdmin } from "@/integrations/supabase/client.server";
import { parseConnectXlsx } from "./parse-connect-xlsx";
import { importConnectRows, sanitizeImportError } from "./import-service";
import { recoverPendingImportRows } from "./retry-recovery";
import type { ImportReport } from "./types";

const BUCKET = "relatorios";
const SHA256 = /^[a-f0-9]{64}$/;
const DATE = /^\d{4}-\d{2}-\d{2}$/;

export type ConnectManifest = {
  status: "success";
  reference_date: string;
  extracted_at: string;
  row_count: number;
  size_bytes: number;
  sha256: string;
  storage_path: string;
  github_run_id: string | null;
};

export function parseConnectManifest(value: unknown): ConnectManifest {
  if (!value || typeof value !== "object") throw new Error("manifest_invalid");
  const m = value as Record<string, unknown>;
  if (m.status !== "success") throw new Error("manifest_status_invalid");
  if (
    typeof m.reference_date !== "string" ||
    !DATE.test(m.reference_date) ||
    Number.isNaN(Date.parse(`${m.reference_date}T00:00:00Z`))
  )
    throw new Error("manifest_reference_date_invalid");
  if (typeof m.extracted_at !== "string" || Number.isNaN(Date.parse(m.extracted_at)))
    throw new Error("manifest_extracted_at_invalid");
  if (!Number.isInteger(m.row_count) || (m.row_count as number) < 0)
    throw new Error("manifest_row_count_invalid");
  if (!Number.isInteger(m.size_bytes) || (m.size_bytes as number) <= 0)
    throw new Error("manifest_size_invalid");
  if (typeof m.sha256 !== "string" || !SHA256.test(m.sha256))
    throw new Error("manifest_sha256_invalid");
  if (typeof m.storage_path !== "string") throw new Error("manifest_storage_path_invalid");
  const objectPath = normalizeHistoricalStoragePath(m.storage_path);
  if (!objectPath.startsWith(`pcp/${m.reference_date}/`))
    throw new Error("storage_path_reference_date_mismatch");
  if (m.github_run_id !== null && typeof m.github_run_id !== "string")
    throw new Error("manifest_run_id_invalid");
  return m as ConnectManifest;
}

export function normalizeHistoricalStoragePath(storagePath: string): string {
  const prefix = `${BUCKET}/`;
  if (!storagePath.startsWith(prefix)) throw new Error("storage_path_bucket_invalid");
  const path = storagePath.slice(prefix.length);
  if (!/^pcp\/\d{4}-\d{2}-\d{2}\/[A-Za-z0-9._-]+\.xlsx$/.test(path) || path.includes("..")) {
    throw new Error("storage_path_not_allowed");
  }
  return path;
}

export async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", Uint8Array.from(bytes));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}

export async function validateHistoricalBytes(
  bytes: Uint8Array,
  manifest: Pick<ConnectManifest, "size_bytes" | "sha256">,
): Promise<void> {
  if (bytes.byteLength !== manifest.size_bytes) throw new Error("xlsx_size_mismatch");
  if ((await sha256Hex(bytes)) !== manifest.sha256) throw new Error("xlsx_sha256_mismatch");
}

type SourceAccessResponse = { manifest: unknown; signed_url: unknown };

export function parseSourceAccessResponse(value: unknown): {
  manifest: ConnectManifest;
  signedUrl: string;
} {
  if (!value || typeof value !== "object") throw new Error("source_response_invalid");
  const response = value as SourceAccessResponse;
  const manifest = parseConnectManifest(response.manifest);
  if (typeof response.signed_url !== "string") throw new Error("source_signed_url_invalid");
  const signedUrl = new URL(response.signed_url);
  if (signedUrl.protocol !== "https:") throw new Error("source_signed_url_invalid");
  return { manifest, signedUrl: signedUrl.toString() };
}

async function fetchSourceExtraction(): Promise<{ manifest: ConnectManifest; signedUrl: string }> {
  const url = process.env.PCP_SOURCE_ACCESS_URL;
  const token = process.env.PCP_SOURCE_ACCESS_TOKEN;
  if (!url || !token) throw new Error("automatic_import_not_configured");
  const response = await fetch(url, {
    method: "POST",
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: "{}",
    redirect: "error",
  });
  if (!response.ok) throw new Error("source_access_failed");
  return parseSourceAccessResponse(await response.json());
}

export async function reserveAutomaticBatch(
  manifest: ConnectManifest,
  fileName: string,
  client?: SupabaseClient,
) {
  const db = client ?? (supabaseAdmin as unknown as SupabaseClient);
  const { data: source, error: sourceError } = await db
    .from("data_sources")
    .select("id")
    .eq("code", "connect")
    .eq("active", true)
    .single();
  if (sourceError || !source) throw new Error("data_source_connect_unavailable");
  const base = {
    data_source_id: source.id,
    layout_version: "connect-v1",
    file_name: fileName,
    file_hash: manifest.sha256,
    imported_by: null,
    origin: "automatic",
    total_rows: manifest.row_count,
  };
  const { data, error } = await db
    .from("import_batches")
    .insert({ ...base, status: "detected" })
    .select("id")
    .single();
  if (!error && data)
    return { id: data.id as string, sourceId: source.id as string, duplicate: false };
  if (error?.code !== "23505") throw new Error("automatic_batch_reservation_failed");
  const existing = await db
    .from("import_batches")
    .select("id")
    .eq("data_source_id", source.id)
    .eq("file_hash", manifest.sha256)
    .in("status", ["detected", "processing", "success"])
    .limit(1)
    .maybeSingle();
  if (existing.error) throw new Error("automatic_batch_lookup_failed");
  if (existing.data)
    return { id: existing.data.id as string, sourceId: source.id as string, duplicate: true };

  // A conflicting attempt may have changed to error before this lookup.
  const retry = await db
    .from("import_batches")
    .insert({ ...base, status: "detected" })
    .select("id")
    .single();
  if (retry.error || !retry.data) throw new Error("automatic_batch_reservation_failed");
  return { id: retry.data.id as string, sourceId: source.id as string, duplicate: false };
}

export async function runAutomaticConnectImport(): Promise<{
  status: string;
  batchId: string;
  report?: ImportReport;
}> {
  const source = await fetchSourceExtraction();
  const manifest = source.manifest;
  const objectPath = normalizeHistoricalStoragePath(manifest.storage_path);
  const fileName = objectPath.split("/").at(-1)!;
  const reservation = await reserveAutomaticBatch(manifest, fileName);
  if (reservation.duplicate) return { status: "duplicate", batchId: reservation.id };

  const db = supabaseAdmin as unknown as SupabaseClient;
  const markError = async (message: string) => {
    await db
      .from("import_batches")
      .update({
        status: "error",
        finished_at: new Date().toISOString(),
        error_message: sanitizeImportError(message),
      })
      .eq("id", reservation.id)
      .in("status", ["detected", "processing"]);
  };
  try {
    const download = await fetch(source.signedUrl, { method: "GET", redirect: "error" });
    if (!download.ok) throw new Error("historical_xlsx_download_failed");
    const bytes = new Uint8Array(await download.arrayBuffer());
    await validateHistoricalBytes(bytes, manifest);
    const parsed = parseConnectXlsx(bytes);
    if (!parsed.ok) throw new Error(`xlsx_parse_${parsed.error}`);

    const report = await importConnectRows(db, parsed.rows, {
      batchId: reservation.id,
      dataSourceId: reservation.sourceId,
      layoutVersion: "connect-v1",
      duplicate: false,
      recoverPending: (attendanceHashes) =>
        recoverPendingImportRows(db, {
          batchId: reservation.id,
          dataSourceId: reservation.sourceId,
          fileHash: manifest.sha256,
          attendanceHashes,
        }),
      markProcessing: async () => {
        const r = await db
          .from("import_batches")
          .update({ status: "processing" })
          .eq("id", reservation.id)
          .eq("status", "detected")
          .select("id");
        if (r.error || r.data?.length !== 1) throw new Error("automatic_batch_lock_lost");
      },
      markSuccess: async (r) => {
        const q = await db
          .from("import_batches")
          .update({
            status: "success",
            finished_at: new Date().toISOString(),
            total_rows: r.totalRows,
            imported_rows: r.imported,
            duplicates_ignored: r.duplicatesIgnored,
            invalid_cod_discarded: r.invalidCodDiscarded,
            invalid_rows_discarded: r.invalidRowsDiscarded,
            technicians_created: r.techniciansCreated,
            warnings: r.warnings,
            duration_ms: r.durationMs,
            error_message: null,
          })
          .eq("id", reservation.id)
          .eq("status", "processing");
        if (q.error) throw new Error("automatic_batch_finalize_failed");
      },
      markError,
    });
    return { status: "success", batchId: reservation.id, report };
  } catch (error) {
    await markError(sanitizeImportError(error));
    throw error;
  }
}

export async function getLastValidAutomaticImport() {
  const db = supabaseAdmin as unknown as SupabaseClient;
  const { data, error } = await db
    .from("import_batches")
    .select("id, file_name, file_hash, finished_at, total_rows, imported_rows")
    .eq("origin", "automatic")
    .eq("status", "success")
    .order("finished_at", { ascending: false })
    .limit(1)
    .maybeSingle();
  if (error) throw new Error("last_automatic_import_unavailable");
  return data;
}

export async function isValidAutomaticImportToken(provided: string | null): Promise<boolean> {
  const expected = process.env.PCP_AUTO_IMPORT_TOKEN;
  if (!provided?.startsWith("Bearer ") || !expected) return false;
  const a = new TextEncoder().encode(provided.slice(7));
  const b = new TextEncoder().encode(expected);
  const [ha, hb] = await Promise.all([
    crypto.subtle.digest("SHA-256", a),
    crypto.subtle.digest("SHA-256", b),
  ]);
  const aa = new Uint8Array(ha),
    bb = new Uint8Array(hb);
  if (aa.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < aa.length; i++) diff |= aa[i] ^ bb[i];
  return diff === 0;
}
