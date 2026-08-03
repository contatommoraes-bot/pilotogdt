import type { SupabaseClient } from "@supabase/supabase-js";
import type { ImportReport } from "./types";

/**
 * Helpers finos que invocam as RPCs SECURITY DEFINER de controle de lotes
 * de importação. Toda a lógica de permissão vive nas RPCs
 * (`fn_open_import_batch`, `fn_close_import_batch_success`,
 * `fn_close_import_batch_error`), que verificam
 * `can_perform_action('import', auth.uid())`.
 *
 * Este módulo NÃO usa `supabaseAdmin` e não muda hash/dedup/consolidação.
 */

export type OpenBatchInput = {
  sourceCode: string; // ex.: 'connect'
  layoutVersion?: string | null;
  fileName?: string | null;
  fileHash?: string | null;
  totalRows: number;
};

export async function openBatch(supabase: SupabaseClient, input: OpenBatchInput): Promise<string> {
  const { data, error } = await supabase.rpc("fn_open_import_batch", {
    _source_code: input.sourceCode,
    _layout_version: input.layoutVersion ?? null,
    _file_name: input.fileName ?? null,
    _file_hash: input.fileHash ?? null,
    _total_rows: input.totalRows,
  });
  if (error) throw new Error(`Falha ao abrir lote de importação: ${error.message}`);
  if (!data || typeof data !== "string") {
    throw new Error("Falha ao abrir lote de importação: retorno inválido.");
  }
  return data;
}

/**
 * Lê identidade da fonte (data_source_id, layout_version) a partir do lote
 * recém-aberto, sem alterar a assinatura da RPC já validada.
 * Etapa 3: usada para propagar identidade de origem ao pipeline.
 */
export async function fetchBatchIdentity(
  supabase: SupabaseClient,
  batchId: string,
): Promise<{ dataSourceId: string | null; layoutVersion: string | null; status: string | null }> {
  const { data, error } = await supabase
    .from("import_batches")
    .select("data_source_id, layout_version, status")
    .eq("id", batchId)
    .maybeSingle();
  if (error) {
    console.warn(`[Import] Não foi possível ler identidade do lote ${batchId}: ${error.message}`);
    return { dataSourceId: null, layoutVersion: null, status: null };
  }
  return {
    dataSourceId: (data?.data_source_id as string | null) ?? null,
    layoutVersion: (data?.layout_version as string | null) ?? null,
    status: (data?.status as string | null) ?? null,
  };
}

export async function markBatchProcessing(
  supabase: SupabaseClient,
  batchId: string,
): Promise<void> {
  const { error } = await supabase.rpc("fn_mark_import_batch_processing", {
    _batch_id: batchId,
  });
  if (error) throw new Error(`Falha ao reservar lote ${batchId}: ${error.message}`);
}

export async function closeBatchSuccess(
  supabase: SupabaseClient,
  batchId: string,
  report: ImportReport,
): Promise<void> {
  const { error } = await supabase.rpc("fn_close_import_batch_success", {
    _batch_id: batchId,
    _report: reportToJson(report),
  });
  if (error) {
    throw new Error(`Falha ao finalizar lote ${batchId}: ${error.message}`);
  }
}

export async function closeBatchError(
  supabase: SupabaseClient,
  batchId: string,
  message: string,
  partialReport?: ImportReport,
): Promise<void> {
  const { error } = await supabase.rpc("fn_close_import_batch_error", {
    _batch_id: batchId,
    _error: message.slice(0, 4000),
    _partial_report: partialReport ? reportToJson(partialReport) : null,
  });
  if (error) {
    // best-effort: não mascaramos o erro original do pipeline
    console.error(`[Import] Falha ao registrar erro no lote ${batchId}:`, error.message);
  }
}

function reportToJson(report: ImportReport): Record<string, unknown> {
  return {
    totalRows: report.totalRows,
    imported: report.imported,
    duplicatesIgnored: report.duplicatesIgnored,
    invalidCodDiscarded: report.invalidCodDiscarded,
    invalidRowsDiscarded: report.invalidRowsDiscarded,
    techniciansCreated: report.techniciansCreated,
    warnings: report.warnings,
    durationMs: report.durationMs,
  };
}
