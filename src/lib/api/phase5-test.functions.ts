import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { processPendingGeocoding } from "./geocoding.functions";
import { internalCalculateRouteKM } from "./routing.functions";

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
    manual: number;
    details: Array<{ address: string; status: string; coords?: { lat: number; lng: number } }>;
  };
  routing: {
    status: "success" | "failed" | "pending";
    totalDistanceMeters: number;
    waypointsCount: number;
    visitsFound: number;
    visitsIncluded: number;
    points: Array<{ label: string; address: string; lat: number; lng: number }>;
    error?: string;
  };
  timestamp: string;
}

/**
 * Executa o fluxo completo de teste da Fase 5 para um técnico e data específicos.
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
      geocoding: { total: 0, completed: 0, failed: 0, manual: 0, details: [] },
      routing: { status: "pending", totalDistanceMeters: 0, waypointsCount: 0, visitsFound: 0, visitsIncluded: 0, points: [] },
      timestamp: new Date().toISOString(),
    };

    // 1. Buscar Visitas do técnico na data
    const { data: visits, error: visitsErr } = await supabase
      .from("operational_visits")
      .select("id, address_id, normalized_address, start_time, snapshot_latitude, snapshot_longitude")
      .eq("technician_id", data.technicianId)
      .eq("registration_date", data.date)
      .order("start_time", { ascending: true, nullsFirst: true });

    if (visitsErr) throw new Error(`Erro ao buscar visitas: ${visitsErr.message}`);
    report.routing.visitsFound = visits?.length || 0;
    if (!visits || visits.length === 0) throw new Error("Nenhuma visita encontrada para este técnico nesta data.");

    // Verificar se as visitas precisam de backfill (se o endereço mestre agora tem coordenadas)
    const visitsNeedingCoords = visits.filter(v => !v.snapshot_latitude && v.address_id);
    if (visitsNeedingCoords.length > 0) {
      const addrIds = [...new Set(visitsNeedingCoords.map(v => v.address_id).filter((id): id is string => id !== null))];
      const { data: masterAddrs } = await supabase
        .from("addresses")
        .select("id, latitude, longitude")
        .in("id", addrIds);
      
      const addrMapForBackfill = new Map(masterAddrs?.map(a => [a.id, a]) || []);
      
      for (const v of visits) {
        if (!v.snapshot_latitude && v.address_id) {
          const m = addrMapForBackfill.get(v.address_id);
          if (m?.latitude && m?.longitude) {
            v.snapshot_latitude = m.latitude;
            v.snapshot_longitude = m.longitude;
            // Opcional: Persistir no banco se necessário, mas para o teste o objeto em memória já ajuda
            await supabase.from("operational_visits").update({
              snapshot_latitude: m.latitude,
              snapshot_longitude: m.longitude,
              geo_source: 'test_auto_backfill'
            }).eq("id", v.id);
          }
        }
      }
    }

    // 2. Validar endereço base do técnico
    const { data: tech, error: techErr } = await supabase
      .from("technicians")
      .select("base_address_id, addresses(latitude, longitude, geocoding_status)")
      .eq("id", data.technicianId)
      .single();

    if (techErr) throw new Error(`Erro ao buscar técnico: ${techErr.message}`);
    if (!tech?.base_address_id) {
      throw new Error("Técnico sem endereço base cadastrado.");
    }

    // @ts-ignore - Supabase join notation
    const baseGeo = tech.addresses;
    if (baseGeo && (!baseGeo.latitude || !baseGeo.longitude)) {
        throw new Error("Técnico possui endereço base cadastrado, mas a base ainda não possui coordenadas válidas. Corrija a GEO da base antes de calcular a rota.");
    }

    // 3. Geocodificação de endereços pendentes
    const uniqueAddressIds = [...new Set(visits.map((v) => v.address_id).filter((id): id is string => id !== null))];
    uniqueAddressIds.push(tech.base_address_id);

    report.geocoding.total = uniqueAddressIds.length;

    for (const addrId of uniqueAddressIds) {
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
          if (result.coords) {
            report.geocoding.completed++;
          } else {
            report.geocoding.failed++;
          }
          report.geocoding.details.push({ 
            address: addr.normalized_address || "Endereço sem nome", 
            status: result.coords ? "completed" : "failed", 
            coords: result.coords 
          });
        } else {
          report.geocoding.failed++;
          report.geocoding.details.push({ address: addr.normalized_address || "Endereço sem nome", status: "failed" });
        }
      } else {
        if (addr.geocoding_status === 'completed') report.geocoding.completed++;
        else if (addr.geocoding_status === 'manual') report.geocoding.manual++;
        else report.geocoding.failed++;

        report.geocoding.details.push({ 
          address: addr.normalized_address || "Endereço sem nome", 
          status: addr.geocoding_status || "unknown",
          coords: (addr.latitude && addr.longitude) ? { lat: addr.latitude, lng: addr.longitude } : undefined
        });
      }
    }

    // 3. Criação/Busca da Rota
    let { data: route } = await supabase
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
        })
        .select("id")
        .single();
      
      if (createRouteErr) throw createRouteErr;
      route = newRoute;
    }
    
    if (!route) throw new Error("Falha ao criar ou encontrar rota.");
    report.routeId = route.id;

    // 4. Montar Waypoints (Base -> Visitas -> Base)
    // Primeiro, limpamos waypoints antigos
    await supabase.from("route_waypoints").delete().eq("route_id", route.id);

    // Buscamos as coordenadas de todos os endereços envolvidos em paralelo
    const addressIds = [...uniqueAddressIds];
    const { data: addressesData } = await supabase
      .from("addresses")
      .select("id, full_address, latitude, longitude")
      .in("id", addressIds);

    const addrMap = new Map(addressesData?.map(a => [a.id, a]) || []);

    const waypointsToInsert = [];
    const routePoints: Array<{ label: string; address: string; lat: number; lng: number }> = [];
    let seq = 1;

    // Início: Base
    const baseAddr = addrMap.get(tech.base_address_id);
    if (baseAddr?.latitude && baseAddr?.longitude) {
        waypointsToInsert.push({
            route_id: route.id,
            operational_visit_id: visits[0].id, // Referência técnica obrigatória, mas os dados GEO são da BASE
            sequence_number: seq++,
            snapshot_latitude: baseAddr.latitude,
            snapshot_longitude: baseAddr.longitude,
            is_excluded: false
        });
        routePoints.push({
            label: "BASE (INÍCIO)",
            address: baseAddr.full_address || "Endereço Base",
            lat: baseAddr.latitude,
            lng: baseAddr.longitude
        });
    }

    // Intermediários: Visitas
    let visitsIncluded = 0;
    for (const v of visits) {
        // Agora usamos as coordenadas do objeto v (que podem ter sido atualizadas pelo backfill)
        if (v.snapshot_latitude && v.snapshot_longitude) {
            waypointsToInsert.push({
                route_id: route.id,
                operational_visit_id: v.id,
                sequence_number: seq++,
                snapshot_latitude: v.snapshot_latitude,
                snapshot_longitude: v.snapshot_longitude,
                is_excluded: false
            });
            routePoints.push({
                label: `VISITA (${v.id.substring(0,8)})`,
                address: v.normalized_address || "Endereço da Visita",
                lat: v.snapshot_latitude,
                lng: v.snapshot_longitude
            });
            visitsIncluded++;
        }
    }
    report.routing.visitsIncluded = visitsIncluded;

    // Fim: Retorno à Base
    if (baseAddr?.latitude && baseAddr?.longitude) {
        waypointsToInsert.push({
            route_id: route.id,
            operational_visit_id: visits[visits.length - 1].id, // Referência técnica para o ponto final
            sequence_number: seq++,
            snapshot_latitude: baseAddr.latitude,
            snapshot_longitude: baseAddr.longitude,
            is_excluded: false
        });
        routePoints.push({
            label: "BASE (FIM)",
            address: baseAddr.full_address || "Endereço Base",
            lat: baseAddr.latitude,
            lng: baseAddr.longitude
        });
    }

    report.routing.points = routePoints;

    if (waypointsToInsert.length > 0) {
        const { error: wpInsertErr } = await supabase.from("route_waypoints").insert(waypointsToInsert);
        if (wpInsertErr) throw wpInsertErr;
    }

    report.routing.waypointsCount = waypointsToInsert.length;

    // 5. Cálculo de KM via OSRM
    try {
        // @ts-ignore
        const routeResult = await internalCalculateRouteKM(supabase, route.id);
        if (routeResult.success) {
            report.routing.status = "success";
            report.routing.totalDistanceMeters = routeResult.totalDistanceMeters || 0;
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
