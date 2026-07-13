import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { assertCanAct } from "./_authz";
import { adaptConnectRows, type RawExcelRow } from "@/lib/import/adapters/connect";
import { runImportPipeline } from "@/lib/import/pipeline";
import type { ImportReport } from "@/lib/import/types";

// Re-exports para preservar a API pública consumida pelas telas atuais
// (ex.: src/routes/_authenticated/import.tsx importa `RawExcelRow` e
// `ImportReport` a partir deste módulo).
export type { RawExcelRow } from "@/lib/import/adapters/connect";
export type { ImportReport } from "@/lib/import/types";

/**
 * Server function de importação. Nesta etapa preparatória a lógica foi
 * dividida em duas camadas:
 *
 *  1. Adaptador Connect (`src/lib/import/adapters/connect.ts`) — converte
 *     linhas do Excel do Connect em `NormalizedAttendance[]`.
 *  2. Pipeline genérico (`src/lib/import/pipeline.ts`) — grava nas mesmas
 *     tabelas atuais (`technicians`, `raw_attendances`) com a MESMA regra
 *     de deduplicação por `attendance_hash`.
 *
 * Comportamento externo (input, output e efeitos no banco) é idêntico ao
 * do importador anterior.
 */
export const importAttendances = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { rows: RawExcelRow[] }) => {
    if (!data || !Array.isArray(data.rows)) {
      throw new Error("rows deve ser um array");
    }
    return data;
  })
  .handler(async ({ data, context }): Promise<ImportReport> => {
    await assertCanAct(context.supabase, context.userId, "import");
    const adapted = await adaptConnectRows(data.rows);
    return runImportPipeline(context.supabase, adapted);
  });
