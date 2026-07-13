import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { getOrCreateAddress } from "./geocoding.functions";
import { assertCanAct } from "./_authz";


export type ConsolidationReport = {
  totalRawProcessed: number;
  totalVisitsCreated: number;
  totalVisitsReused: number;
  addressesCreated: number;
  addressesReused: number;
  linksUpdated: number;
  totalAnomalies: number;
  durationMs: number;
  alreadyConsolidatedSkipped: number;
  discardedAlreadyConsolidatedWO: number;
  rawMarkedConsolidated: number;
};

export const previewConsolidation = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { supabase } = context;
    const [pending, done, discarded] = await Promise.all([
      supabase
        .from("raw_attendances")
        .select("id", { count: "exact", head: true })
        .is("operational_visit_id", null)
        .or("consolidation_status.is.null,consolidation_status.eq.pending"),
      supabase
        .from("raw_attendances")
        .select("id", { count: "exact", head: true })
        .not("operational_visit_id", "is", null),
      supabase
        .from("raw_attendances")
        .select("id", { count: "exact", head: true })
        .eq("consolidation_status", "discarded"),
    ]);
    return {
      newRawCount: pending.count || 0,
      alreadyConsolidatedCount: done.count || 0,
      discardedCount: discarded.count || 0,
    };
  });

export const consolidateAttendances = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await assertCanAct(context.supabase, context.userId, "consolidate");
    const t0 = Date.now();
    const { supabase } = context;


    // 1) Buscar apenas atendimentos brutos ainda pendentes de consolidação.
    //    Fila = operational_visit_id IS NULL AND consolidation_status pending/null.
    const { data: rawData, error: fetchErr } = await supabase
      .from("raw_attendances")
      .select("*")
      .is("operational_visit_id", null)
      .or("consolidation_status.is.null,consolidation_status.eq.pending");

    if (fetchErr) throw new Error(`Erro ao buscar dados brutos: ${fetchErr.message}`);

    // Conta raw_attendances já consolidados (informativo — não reprocessados)
    const { count: skippedCount } = await supabase
      .from("raw_attendances")
      .select("id", { count: "exact", head: true })
      .not("operational_visit_id", "is", null);

    const report: ConsolidationReport = {
      totalRawProcessed: rawData?.length || 0,
      totalVisitsCreated: 0,
      totalVisitsReused: 0,
      addressesCreated: 0,
      addressesReused: 0,
      linksUpdated: 0,
      totalAnomalies: 0,
      durationMs: 0,
      alreadyConsolidatedSkipped: skippedCount || 0,
      discardedAlreadyConsolidatedWO: 0,
      rawMarkedConsolidated: 0,
    };

    if (!rawData || rawData.length === 0) {
      report.durationMs = Date.now() - t0;
      return report;
    }

    // Helpers de marcação (não tocam attendance_hash, import_batch_id nem operational_visit_id
    // além do que o fluxo já fazia).
    async function markConsolidated(rawIds: string[], visitId: string) {
      const { error } = await supabase
        .from("raw_attendances")
        .update({
          operational_visit_id: visitId,
          consolidation_status: "consolidated",
          consolidation_processed_at: new Date().toISOString(),
        })
        .in("id", rawIds);
      if (error) {
        console.error(`Erro ao vincular raw_attendances à visita ${visitId}:`, error);
        return 0;
      }
      report.linksUpdated += rawIds.length;
      report.rawMarkedConsolidated += rawIds.length;
      return rawIds.length;
    }

    async function markDiscarded(rawIds: string[], reason: string) {
      const { error } = await supabase
        .from("raw_attendances")
        .update({
          consolidation_status: "discarded",
          consolidation_discard_reason: reason,
          consolidation_processed_at: new Date().toISOString(),
        })
        .in("id", rawIds);
      if (error) {
        console.error(`Erro ao marcar raw_attendances como discarded (${reason}):`, error);
        return 0;
      }
      return rawIds.length;
    }

    // 2) Agrupar por WO (Regra 1) e Agrupamento Composto (Regra 2-7)

    type GroupKey = string;
    type AttendanceGroup = {
      type: "WO" | "COMPOSITE";
      technician_id: string;
      registration_date: string;
      work_order: string | null;
      contract_number: string | null;
      normalized_address: string;
      destination_address: string;
      address_id: string | null;
      start_time: string | null;
      end_time: string | null;
      rawIds: string[];
      street_name?: string | null;
      house_number?: string | null;
      neighborhood?: string | null;
      city?: string | null;
      state?: string | null;
      postal_code?: string | null;
      full_geocode_address?: string | null;
    };

    const groups = new Map<GroupKey, AttendanceGroup>();

    for (const r of rawData) {
      let key: string;
      let type: "WO" | "COMPOSITE";

      if (r.work_order) {
        type = "WO";
        key = `WO|${r.technician_id}|${r.registration_date}|${r.work_order}`;
      } else {
        type = "COMPOSITE";
        key = `COMP|${r.technician_id}|${r.registration_date}|${r.contract_number ?? ""}|${r.normalized_address}|${r.start_time ?? "00:00:00"}|${r.end_time ?? "00:00:00"}`;
      }

      const existing = groups.get(key);
      if (existing) {
        existing.rawIds.push(r.id);
        if (type === "WO") {
          if (r.start_time && (!existing.start_time || r.start_time < existing.start_time)) {
            existing.start_time = r.start_time;
          }
          if (r.end_time && (!existing.end_time || r.end_time > existing.end_time)) {
            existing.end_time = r.end_time;
          }
        }
      } else {
        groups.set(key, {
          type,
          technician_id: r.technician_id,
          registration_date: r.registration_date,
          work_order: r.work_order,
          contract_number: r.contract_number,
          normalized_address: r.normalized_address,
          destination_address: r.destination_address,
          address_id: r.address_id,
          start_time: r.start_time,
          end_time: r.end_time,
          rawIds: [r.id],
          street_name: r.street_name,
          house_number: r.house_number,
          neighborhood: r.neighborhood,
          city: r.cidade,
          state: r.uf,
          postal_code: r.cep,
          full_geocode_address: r.full_geocode_address
        });
      }
    }

    // 3) Processar grupos
    for (const group of groups.values()) {
      const totalOS = group.rawIds.length;
      const isAnomaly = totalOS > 10;
      const anomalyReason = isAnomaly ? "WO_WITH_MORE_THAN_10_OS" : null;

      // Regra A (solução A): quando há WO, ela é globalmente única em
      // operational_visits. Se já existir uma visita com essa WO em OUTRO
      // técnico/data/endereço, isso é reatribuição — NÃO tentar INSERT
      // (colidiria com uq_operational_visits_work_order). Marcar como
      // discarded para sair da fila de consolidação.
      if (group.work_order) {
        const { data: woVisit } = await supabase
          .from("operational_visits")
          .select("id, technician_id, registration_date, normalized_address")
          .eq("work_order", group.work_order)
          .maybeSingle();

        if (woVisit) {
          const sameTech = woVisit.technician_id === group.technician_id;
          const sameDate = woVisit.registration_date === group.registration_date;
          const sameAddr = (woVisit.normalized_address ?? "") === (group.normalized_address ?? "");

          if (sameTech && sameDate && sameAddr) {
            // Reutilização legítima (idempotência).
            report.totalVisitsReused++;
            await markConsolidated(group.rawIds, woVisit.id);
            continue;
          }

          // Reatribuição de WO — descartar por regra operacional.
          const discarded = await markDiscarded(
            group.rawIds,
            "wo_already_consolidated_other_technician_or_date",
          );
          report.discardedAlreadyConsolidatedWO += discarded;
          continue;
        }
      }

      if (isAnomaly) report.totalAnomalies++;

      // A) Endereço mestre
      const masterAddress = await getOrCreateAddress(
        supabase,
        group.normalized_address || "ENDERECO_DESCONHECIDO",
        group.destination_address || "ENDERECO_DESCONHECIDO",
        {
          street_name: group.street_name,
          house_number: group.house_number,
          neighborhood: group.neighborhood,
          city: group.city,
          state: group.state,
          postal_code: group.postal_code
        }
      );

      if (masterAddress.created) report.addressesCreated++;
      else report.addressesReused++;

      // B) Tentar encontrar visita existente para idempotência (fluxo composite
      //    ou WO ainda inexistente).
      let query = supabase
        .from("operational_visits")
        .select("id")
        .eq("technician_id", group.technician_id)
        .eq("registration_date", group.registration_date)
        .eq("normalized_address", group.normalized_address);

      if (group.work_order) {
        query = query.eq("work_order", group.work_order);
      } else {
        query = query.is("work_order", null);

        if (group.contract_number) query = query.eq("contract_number", group.contract_number);
        else query = query.is("contract_number", null);

        if (group.start_time) query = query.eq("start_time", group.start_time);
        else query = query.is("start_time", null);

        if (group.end_time) query = query.eq("end_time", group.end_time);
        else query = query.is("end_time", null);
      }

      const { data: existingVisit } = await query.maybeSingle();

      let visitId: string;

      if (existingVisit) {
        visitId = existingVisit.id;
        report.totalVisitsReused++;
      } else {
        // C) Inserir nova visita
        const { data: newVisit, error: visitErr } = await supabase
          .from("operational_visits")
          .insert({
            technician_id: group.technician_id,
            registration_date: group.registration_date,
            work_order: group.work_order,
            contract_number: group.contract_number,
            destination_address: group.destination_address,
            normalized_address: group.normalized_address,
            address_id: masterAddress.id,
            start_time: group.start_time,
            end_time: group.end_time,
            total_service_orders: totalOS,
            source_rule: group.type === "WO" ? "wo_grouping" : "composite_grouping",
            visit_anomaly: isAnomaly,
            anomaly_reason: anomalyReason,
            street_name: group.street_name,
            house_number: group.house_number,
            neighborhood: group.neighborhood,
            city: group.city,
            state: group.state,
            postal_code: group.postal_code,
            full_geocode_address: group.full_geocode_address
          })
          .select("id")
          .single();

        if (visitErr) {
          console.error("Erro ao criar visita:", visitErr);
          continue;
        }
        visitId = newVisit.id;
        report.totalVisitsCreated++;
      }

      // 4) Vincular os raw_attendances + marcar consolidados.
      await markConsolidated(group.rawIds, visitId);
    }

    report.durationMs = Date.now() - t0;
    return report;
  });
