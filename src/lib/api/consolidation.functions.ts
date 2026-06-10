import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { getOrCreateAddress } from "./geocoding.functions";

export type ConsolidationReport = {
  totalRawProcessed: number;
  totalVisitsCreated: number;
  visitsWithWO: number;
  visitsWithoutWO: number;
  totalAnomalies: number;
  durationMs: number;
};

export const consolidateAttendances = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const t0 = Date.now();
    const { supabase } = context;

    // 1) Buscar todos os atendimentos brutos ainda não consolidados
    // Importante: buscamos em lotes se necessário, mas para simplificar aqui pegaremos os pendentes.
    const { data: rawData, error: fetchErr } = await supabase
      .from("raw_attendances")
      .select("*")
      .is("operational_visit_id", null);

    if (fetchErr) throw new Error(`Erro ao buscar dados brutos: ${fetchErr.message}`);
    if (!rawData || rawData.length === 0) {
      return {
        totalRawProcessed: 0,
        totalVisitsCreated: 0,
        visitsWithWO: 0,
        visitsWithoutWO: 0,
        totalAnomalies: 0,
        durationMs: Date.now() - t0,
      };
    }

    const report: ConsolidationReport = {
      totalRawProcessed: rawData.length,
      totalVisitsCreated: 0,
      visitsWithWO: 0,
      visitsWithoutWO: 0,
      totalAnomalies: 0,
      durationMs: 0,
    };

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
    };

    const groups = new Map<GroupKey, AttendanceGroup>();

    for (const r of rawData) {
      let key: string;
      let type: "WO" | "COMPOSITE";

      if (r.work_order) {
        // Regra 1: 1 WO = 1 visita
        type = "WO";
        key = `WO|${r.work_order}`;
      } else {
        // Regra 2-6: Agrupamento composto sem WO
        type = "COMPOSITE";
        // Chave: técnico + data + contrato + endereço + início + fim
        key = `COMP|${r.technician_id}|${r.registration_date}|${r.contract_number ?? ""}|${r.normalized_address}|${r.start_time ?? "00:00:00"}|${r.end_time ?? "00:00:00"}`;
      }

      const existing = groups.get(key);
      if (existing) {
        existing.rawIds.push(r.id);
        // Atualiza horários se for WO (start = MIN, end = MAX)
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
        });
      }
    }

    // 3) Criar as visitas operacionais
    for (const group of groups.values()) {
      const totalOS = group.rawIds.length;
      const isAnomaly = totalOS > 10;
      const anomalyReason = isAnomaly ? "WO_WITH_MORE_THAN_10_OS" : null;

      if (isAnomaly) report.totalAnomalies++;

      // Garantir endereço mestre persistido
      const masterAddress = await getOrCreateAddress(
        supabase,
        group.normalized_address,
        group.destination_address
      );

      // Inserir visita
      const { data: visit, error: visitErr } = await supabase
        .from("operational_visits")
        .insert({
          technician_id: group.technician_id,
          registration_date: group.registration_date,
          work_order: group.work_order,
          contract_number: group.contract_number,
          destination_address: group.destination_address,
          normalized_address: group.normalized_address,
          address_id: masterAddress.id, // Usa o ID do endereço mestre
          start_time: group.start_time,
          end_time: group.end_time,
          total_service_orders: totalOS,
          source_rule: group.type === "WO" ? "wo_grouping" : "composite_grouping",
          visit_anomaly: isAnomaly,
          anomaly_reason: anomalyReason,
        })
        .select("id")
        .single();

      if (visitErr) {
        // Se falhar por unicidade (corrida concorrente), tentamos buscar o ID existente
        // Mas como estamos processando os nulos, o risco é baixo.
        console.error("Erro ao criar visita:", visitErr);
        continue;
      }

      const visitId = visit.id;
      report.totalVisitsCreated++;
      if (group.type === "WO") report.visitsWithWO++;
      else report.visitsWithoutWO++;

      // 4) Vincular os raw_attendances
      const { error: updateErr } = await supabase
        .from("raw_attendances")
        .update({ operational_visit_id: visitId })
        .in("id", group.rawIds);

      if (updateErr) {
        console.error(`Erro ao vincular raw_attendances à visita ${visitId}:`, updateErr);
      }
    }

    report.durationMs = Date.now() - t0;
    return report;
  });
