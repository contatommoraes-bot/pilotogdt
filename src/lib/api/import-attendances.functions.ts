import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { assertCanAct } from "./_authz";
import type { RawExcelRow } from "@/lib/import/adapters/connect";
import { importConnectRows } from "@/lib/import/import-service";
import {
  openBatch,
  closeBatchSuccess,
  closeBatchError,
  fetchBatchIdentity,
  markBatchProcessing,
} from "@/lib/import/batch";
import type { ImportReport } from "@/lib/import/types";
import { recoverPendingImportRows } from "@/lib/import/retry-recovery";

// Re-exports para preservar a API pública consumida pelas telas atuais
// (ex.: src/routes/_authenticated/import.tsx importa `RawExcelRow` e
// `ImportReport` a partir deste módulo).
export type { RawExcelRow } from "@/lib/import/adapters/connect";
export type { ImportReport } from "@/lib/import/types";

/**
 * Server function de importação. Nesta etapa preparatória a lógica foi
 * dividida em três camadas:
 *
 *  1. Adaptador Connect (`src/lib/import/adapters/connect.ts`) — converte
 *     linhas do Excel do Connect em `NormalizedAttendance[]`.
 *  2. Pipeline genérico (`src/lib/import/pipeline.ts`) — grava nas mesmas
 *     tabelas atuais (`technicians`, `raw_attendances`) com a MESMA regra
 *     de deduplicação por `attendance_hash`.
 *  3. Controle de lote (`src/lib/import/batch.ts`) — abre/fecha um registro
 *     em `import_batches` para rastreabilidade. As gravações passam por
 *     RPCs SECURITY DEFINER que exigem `can_perform_action('import')`.
 *
 * Comportamento externo (input rows, output ImportReport, efeitos em
 * technicians/raw_attendances) permanece idêntico ao do importador anterior.
 * Campos extras opcionais (`fileName`, `fileHash`, `layoutVersion`) são
 * retro-compatíveis: a tela atual continua enviando apenas `rows`.
 */
export const importAttendances = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (data: {
      rows: RawExcelRow[];
      fileName?: string;
      fileHash?: string;
      layoutVersion?: string;
    }) => {
      if (!data || !Array.isArray(data.rows)) {
        throw new Error("rows deve ser um array");
      }
      return data;
    },
  )
  .handler(async ({ data, context }): Promise<ImportReport> => {
    await assertCanAct(context.supabase, context.userId, "import");

    // Padrão do layout Connect quando não vier da tela.
    const effectiveLayoutVersion = data.layoutVersion ?? "connect-v1";

    // 1) Abre lote. Se falhar aqui, aborta antes de gravar em raw_attendances.
    const batchId = await openBatch(context.supabase, {
      sourceCode: "connect",
      layoutVersion: effectiveLayoutVersion,
      fileName: data.fileName ?? null,
      fileHash: data.fileHash ?? null,
      totalRows: data.rows.length,
    });

    // Etapa 3: resolve identidade da fonte (data_source_id + layout_version)
    // a partir do lote recém-aberto, sem alterar a assinatura da RPC.
    const identity = await fetchBatchIdentity(context.supabase, batchId);

    return importConnectRows(context.supabase, data.rows, {
      batchId,
      dataSourceId: identity.dataSourceId,
      layoutVersion: identity.layoutVersion ?? effectiveLayoutVersion,
      duplicate: identity.status === "duplicate",
      recoverPending:
        data.fileHash && identity.dataSourceId
          ? (attendanceHashes) =>
              recoverPendingImportRows(context.supabase, {
                batchId,
                dataSourceId: identity.dataSourceId!,
                fileHash: data.fileHash!,
                attendanceHashes,
              })
          : undefined,
      markProcessing: () => markBatchProcessing(context.supabase, batchId),
      markSuccess: (report) => closeBatchSuccess(context.supabase, batchId, report),
      markError: (message, report) => closeBatchError(context.supabase, batchId, message, report),
    });
  });
