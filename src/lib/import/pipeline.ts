import type { SupabaseClient } from "@supabase/supabase-js";
import type { AdapterResult, ImportReport } from "./types";

/**
 * Pipeline genérico de importação (fonte-agnóstico).
 *
 * Recebe o resultado de qualquer adaptador (`AdapterResult`) e um cliente
 * Supabase autenticado, e persiste nas MESMAS tabelas do fluxo atual:
 *
 *  - technicians       (upsert de técnicos faltantes)
 *  - raw_attendances   (upsert com `onConflict: attendance_hash`)
 *
 * A consolidação em `operational_visits`, e a geração de `routes` /
 * `route_waypoints` continua acontecendo nos fluxos existentes
 * (consolidation.functions.ts / daily-routes.functions.ts) — este pipeline
 * não altera esse comportamento.
 *
 * Regras preservadas byte-a-byte do importador Connect original:
 *  - Dedup por `attendance_hash` (chunk de 200 na leitura, 500 no insert).
 *  - Diferença entre `slice.length` e `ins.length` conta como duplicata.
 *  - Contadores e warnings retornados no mesmo formato de `ImportReport`.
 */
export async function runImportPipeline(
  supabase: SupabaseClient,
  adapted: AdapterResult,
  batchId?: string,
  sourceIdentity?: { dataSourceId?: string | null; layoutVersion?: string | null },
): Promise<ImportReport> {
  const t0 = Date.now();

  const report: ImportReport = {
    totalRows: adapted.totalRows,
    imported: 0,
    duplicatesIgnored: 0,
    invalidCodDiscarded: adapted.invalidCodDiscarded,
    invalidRowsDiscarded: adapted.invalidRowsDiscarded,
    techniciansCreated: 0,
    techniciansCreatedNames: [],
    durationMs: 0,
    warnings: [...adapted.warnings],
  };

  const prepared = adapted.prepared;

  if (prepared.length === 0) {
    report.durationMs = Date.now() - t0;
    return report;
  }

  // 1) Garante técnicos: busca existentes, cria os faltantes.
  const uniqueTechs = Array.from(
    new Map(
      prepared.map((p) => [
        p.normalized_technician,
        {
          normalized_name: p.normalized_technician,
          technician_name: p.technician_name_original,
          registration_source: "import" as const,
        },
      ]),
    ).values(),
  );


  const { data: existingTechs, error: techSelErr } = await supabase
    .from("technicians")
    .select("id, normalized_name")
    .in(
      "normalized_name",
      uniqueTechs.map((t) => t.normalized_name),
    );
  if (techSelErr) throw new Error(`Erro lendo técnicos: ${techSelErr.message}`);

  const techMap = new Map<string, string>();
  for (const t of existingTechs ?? []) techMap.set(t.normalized_name, t.id);

  const missing = uniqueTechs.filter((t) => !techMap.has(t.normalized_name));
  if (missing.length > 0) {
    const { data: inserted, error: techInsErr } = await supabase
      .from("technicians")
      .insert(missing)
      .select("id, normalized_name, technician_name");
    if (techInsErr) throw new Error(`Erro criando técnicos: ${techInsErr.message}`);
    for (const t of inserted ?? []) {
      techMap.set(t.normalized_name, t.id);
      report.techniciansCreated++;
      report.techniciansCreatedNames.push(t.technician_name);
    }
  }

  // 2) Filtra hashes já existentes no banco (dedup).
  const allHashes = prepared.map((p) => p.attendance_hash);
  const existingHashes = new Set<string>();

  const chunkSize = 200;
  for (let i = 0; i < allHashes.length; i += chunkSize) {
    const slice = allHashes.slice(i, i + chunkSize);
    const { data: existing, error } = await supabase
      .from("raw_attendances")
      .select("attendance_hash")
      .in("attendance_hash", slice);

    if (error) {
      console.error(`[Import] Erro na query de duplicidade (chunk ${i}):`, error);
      throw new Error(
        `Erro na query Supabase (duplicidade): ${error.message} (Código: ${error.code || "N/A"})`,
      );
    }
    if (existing) {
      for (const e of existing) existingHashes.add(e.attendance_hash as string);
    }
  }

  // dedup também dentro do próprio batch
  const seenInBatch = new Set<string>();
  const toInsert: Record<string, unknown>[] = [];
  for (const p of prepared) {
    if (existingHashes.has(p.attendance_hash) || seenInBatch.has(p.attendance_hash)) {
      report.duplicatesIgnored++;
      continue;
    }
    seenInBatch.add(p.attendance_hash);
    toInsert.push({
      technician_id: techMap.get(p.normalized_technician)!,
      technician_name_original: p.technician_name_original,
      work_order: p.work_order,
      service_order: p.service_order,
      contract_number: p.contract_number,
      cod: p.cod,
      destination_address: p.destination_address,
      normalized_address: p.normalized_address,
      numero: p.numero,
      complemento: p.complemento,
      bairro: p.bairro,
      cidade: p.cidade,
      uf: p.uf,
      cep: p.cep,
      registration_date: p.registration_date,
      start_time: p.start_time,
      end_time: p.end_time,
      attendance_hash: p.attendance_hash,
      street_name: p.street_name,
      number_raw: p.number_raw,
      house_number: p.house_number,
      neighborhood: p.neighborhood,
      full_geocode_address: p.full_geocode_address,
      tipo_os_raw: p.tipo_os_raw ?? null,
      ...(batchId ? { import_batch_id: batchId } : {}),
      ...(sourceIdentity?.dataSourceId ? { data_source_id: sourceIdentity.dataSourceId } : {}),
      ...(sourceIdentity?.layoutVersion ? { source_layout_version: sourceIdentity.layoutVersion } : {}),
      // source_record_id permanece NULL para Connect nesta etapa.
    });
  }

  // 3) Insere em chunks. Usa onConflict para suportar duplicatas concorrentes silenciosamente.
  const insertChunk = 500;
  for (let i = 0; i < toInsert.length; i += insertChunk) {
    const slice = toInsert.slice(i, i + insertChunk);
    const { data: ins, error } = await supabase
      .from("raw_attendances")
      .upsert(slice, { onConflict: "attendance_hash", ignoreDuplicates: true })
      .select("id");
    if (error) throw new Error(`Erro inserindo registros: ${error.message}`);
    const insertedCount = ins?.length ?? 0;
    report.imported += insertedCount;
    const skipped = slice.length - insertedCount;
    if (skipped > 0) report.duplicatesIgnored += skipped;
  }

  report.durationMs = Date.now() - t0;
  return report;
}
