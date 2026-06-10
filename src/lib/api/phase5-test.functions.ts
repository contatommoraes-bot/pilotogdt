import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { processPendingGeocoding } from "./geocoding.functions";
import { calculateRouteKM } from "./routing.functions";

/**
 * Interface do relatório de teste da Fase 5
 */
export interface Phase5TestReport {
  technicianId: string;
  date: string;
  routeId: string | null;
  geocoding: {
    total: number;
    completed: number;
    failed: number;
    details: Array<{ address: string; status: string; coords?: { lat: number; lng: number } }>;
  };
  routing: {
    status: "success" | "failed" | "pending";
    totalDistanceMeters: number;
    waypointsCount: number;
    error?: string;
  };
  timestamp: string;
}

/**
 * Executa o fluxo completo de teste da Fase 5 para um técnico e data específicos.
 * 1. Identifica visitas consolidadas.
 * 2. Geocodifica endereços pendentes via Nominatim.
 * 3. Cria a rota e waypoints (Base -> Visitas -> Base).
 * 4. Calcula KM via OSRM.
 */
export const runPhase5Test = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { technicianId: string; date: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase } = context;
    const report: Phase5TestReport = {
      technicianId: data.technicianId,
      date: data.date,
      routeId: null,
      geocoding: { total: 0, completed: 0, failed: 0, details: [] },
      routing: { status: "pending", totalDistanceMeters: 0, waypointsCount: 0 },
      timestamp: new Date().toISOString(),
    };

    // 1. Buscar Visitas do técnico na data
    const { data: visits, error: visitsErr } = await supabase
      .from("operational_visits")
      .select("id, address_id, normalized_address, start_time")
      .eq("technician_id", data.technicianId)
      .eq("registration_date", data.date)
      .order("start_time", { ascending: true, nullsFirst: true });

    if (visitsErr) throw new Error(`Erro ao buscar visitas: ${visitsErr.message}`);
    if (!visits || visits.length === 0) throw new Error("Nenhuma visita encontrada para este técnico nesta data.");

    // 2. Geocodificação de endereços pendentes
    const uniqueAddressIds = [...new Set(visits.map((v) => v.address_id))];
    
    // Buscar também o endereço base do técnico
    const { data: tech } = await supabase
      .from("technicians")
      .select("base_address_id")
      .eq("id", data.technicianId)
      .single();

    if (tech?.base_address_id) {
      uniqueAddressIds.push(tech.base_address_id);
    }

    report.geocoding.total = uniqueAddressIds.length;

    for (const addrId of uniqueAddressIds) {
      if (!addrId) continue;
      
      const { data: addr } = await supabase
        .from("addresses")
        .select("normalized_address, geocoding_status, latitude, longitude")
        .eq("id", addrId)
        .single();

      if (!addr) continue;

      if (addr.geocoding_status === "pending") {
        // @ts-ignore
        const result = await processPendingGeocoding({ data: { addressId: addrId }, context });
        if (result.success) {
          report.geocoding.completed++;
          report.geocoding.details.push({ 
            address: addr.normalized_address, 
            status: "completed", 
            coords: result.coords 
          });
        } else {
          report.geocoding.failed++;
          report.geocoding.details.push({ address: addr.normalized_address, status: "failed" });
        }
      } else {
        report.geocoding.completed++;
        report.geocoding.details.push({ 
          address: addr.normalized_address, 
          status: addr.geocoding_status,
          coords: { lat: addr.latitude, lng: addr.longitude }
        });
      }
    }

    // 3. Criação/Busca da Rota
    let { data: route, error: routeErr } = await supabase
      .from("routes")
      .select("id")
      .eq("technician_id", data.technicianId)
      .eq("route_date", data.date)
      .maybeSingle();

    if (!route) {
      const { data: newRoute, error: createRouteErr } = await supabase
        .from("routes")
        .insert({
          technician_id: data.technicianId,
          route_date: data.date,
          status: "DRAFT",
          base_address_snapshot: "Endereço Base", // Simplificado para teste
        })
        .select("id")
        .single();
      
      if (createRouteErr) throw createRouteErr;
      route = newRoute;
    }
    
    report.routeId = route.id;

    // 4. Montar Waypoints (Base -> Visitas -> Base)
    // Primeiro, limpar waypoints existentes para o teste ser limpo (se não estiver LOCKED)
    await supabase.from("route_waypoints").delete().eq("route_id", route.id);

    const waypointsToInsert = [];
    let seq = 1;

    // Início: Base
    if (tech?.base_address_id) {
        const { data: baseAddr } = await supabase.from("addresses").select("latitude, longitude").eq("id", tech.base_address_id).single();
        if (baseAddr?.latitude) {
            waypointsToInsert.push({
                route_id: route.id,
                operational_visit_id: visits[0].id, // Referência arbitrária para o ponto inicial (mudar se necessário)
                sequence_number: seq++,
                snapshot_latitude: baseAddr.latitude,
                snapshot_longitude: baseAddr.longitude,
            });
        }
    }

    // Intermediários: Visitas
    for (const v of visits) {
        const { data: vAddr } = await supabase.from("addresses").select("latitude, longitude").eq("id", v.address_id).single();
        if (vAddr?.latitude) {
            waypointsToInsert.push({
                route_id: route.id,
                operational_visit_id: v.id,
                sequence_number: seq++,
                snapshot_latitude: vAddr.latitude,
                snapshot_longitude: vAddr.longitude,
            });
        }
    }

    // Fim: Retorno à Base (opcional, mas solicitado pelo fluxo Base -> Visitas -> Base)
    if (tech?.base_address_id) {
        const { data: baseAddr } = await supabase.from("addresses").select("latitude, longitude").eq("id", tech.base_address_id).single();
        if (baseAddr?.latitude) {
            waypointsToInsert.push({
                route_id: route.id,
                operational_visit_id: visits[visits.length - 1].id,
                sequence_number: seq++,
                snapshot_latitude: baseAddr.latitude,
                snapshot_longitude: baseAddr.longitude,
            });
        }
    }

    if (waypointsToInsert.length > 0) {
        const { error: wpInsertErr } = await supabase.from("route_waypoints").insert(waypointsToInsert);
        if (wpInsertErr) throw wpInsertErr;
    }

    report.routing.waypointsCount = waypointsToInsert.length;

    // 5. Cálculo de KM via OSRM
    try {
        // @ts-ignore
        const routeResult = await calculateRouteKM({ data: { routeId: route.id }, context });
        if (routeResult.success) {
            report.routing.status = "success";
            report.routing.totalDistanceMeters = routeResult.totalDistanceMeters;
        } else {
            report.routing.status = "failed";
            report.routing.error = routeResult.message;
        }
    } catch (e: any) {
        report.routing.status = "failed";
        report.routing.error = e.message;
    }

    return report;
  });
