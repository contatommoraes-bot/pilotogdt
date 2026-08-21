import type { SupabaseClient } from "@supabase/supabase-js";
import { adaptConnectRows, type RawExcelRow } from "./adapters/connect";
import { runImportPipeline } from "./pipeline";
import type { ImportReport } from "./types";

export type ImportBatchController = {
  batchId: string;
  dataSourceId: string | null;
  layoutVersion: string;
  duplicate: boolean;
  markProcessing(): Promise<void>;
  markSuccess(report: ImportReport): Promise<void>;
  markError(message: string, report?: ImportReport): Promise<void>;
  recoverPending?(attendanceHashes: string[]): Promise<number | void>;
};

export function sanitizeImportError(error: unknown): string {
  const raw = error instanceof Error ? error.message : String(error);
  return raw
    .replace(/(?:Bearer\s+)[A-Za-z0-9._~-]+/gi, "Bearer [redacted]")
    .replace(/https?:\/\/[^\s/@]+:[^\s/@]+@/gi, "https://[redacted]@")
    .slice(0, 1000);
}

/** Unidade compartilhada pelos fluxos manual e automatico. */
export async function importConnectRows(
  supabase: SupabaseClient,
  rows: RawExcelRow[],
  batch: ImportBatchController,
  dependencies: { adapt?: typeof adaptConnectRows; pipeline?: typeof runImportPipeline } = {},
): Promise<ImportReport> {
  if (batch.duplicate) {
    return {
      totalRows: rows.length,
      imported: 0,
      duplicatesIgnored: rows.length,
      invalidCodDiscarded: 0,
      invalidRowsDiscarded: 0,
      techniciansCreated: 0,
      techniciansCreatedNames: [],
      durationMs: 0,
      warnings: ["Arquivo ignorado: mesmo hash ja importado ou em processamento."],
    };
  }

  try {
    await batch.markProcessing();
    const adapted = await (dependencies.adapt ?? adaptConnectRows)(rows);
    await batch.recoverPending?.(adapted.prepared.map((row) => row.attendance_hash));
    const report = await (dependencies.pipeline ?? runImportPipeline)(
      supabase,
      adapted,
      batch.batchId,
      {
        dataSourceId: batch.dataSourceId,
        layoutVersion: batch.layoutVersion,
      },
    );
    await batch.markSuccess(report);
    return report;
  } catch (error) {
    const safe = sanitizeImportError(error);
    await batch.markError(safe).catch(() => undefined);
    throw new Error(safe);
  }
}
