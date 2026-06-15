import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { processPendingGeocoding, getOrCreateAddress } from "./geocoding.functions";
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
    divergent: number;
    details: Array<{ 
      address: string; 
      query_used?: string;
      status: string; 
      addressId?: string;
      coords?: { lat: number; lng: number };
      type: 'base' | 'visit';
      error?: string;
      // Adicionando componentes para auditoria
      street_name?: string;
      house_number?: string;
      neighborhood?: string;
      city?: string;
      city_geocoded?: string;
      nominatim_city?: string;
      audit_query?: string;
      provider?: string;
      nominatim_details?: any;
    }>;
  };
  routing: {
    status: "success" | "failed" | "pending" | "partial_success" | "success_with_warnings";
    totalDistanceMeters: number;
    waypointsCount: number;
    visitsFound: number;
    visitsIncluded: number;
    points: Array<{ 
      label: string; 
      address: string; 
      lat: number; 
      lng: number; 
      visitId?: string; 
      details?: any;
      city_excel?: string;
      city_geocoded?: string;
      nominatim_city?: string;
      audit_query?: string;
      type: string;
      status: string;
      technician?: string;
      original_address?: string;
      geocoding_address?: string;
      provider?: string;
      sequence_number?: number;
      nominatim_details?: any;
    }>;
    geometry?: string;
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
      geocoding: { total: 0, completed: 0, failed: 0, manual: 0, divergent: 0, details: [] },
      routing: { status: "pending", totalDistanceMeters: 0, waypointsCount: 0, visitsFound: 0, visitsIncluded: 0, points: [] },
      timestamp: new Date().toISOString(),
    };

    // 1. Buscar Visitas do técnico na data
    const { data: initialVisits, error: visitsErr } = await supabase
      .from("operational_visits")
      .select(`
        id, address_id, normalized_address, destination_address, start_time, 
        snapshot_latitude, snapshot_longitude,
        street_name, house_number, neighborhood, city, state, postal_code, full_geocode_address
      `)
      .eq("technician_id", data.technicianId)
      .eq("registration_date", data.date)
      .order("start_time", { ascending: true, nullsFirst: true });

    if (visitsErr) throw new Error(`Erro ao buscar visitas: ${visitsErr.message}`);
    report.routing.visitsFound = initialVisits?.length || 0;
    
    if (!initialVisits || initialVisits.length === 0) {
      throw new Error("Nenhuma visita encontrada para este técnico nesta data.");
    }

    // 2. Validar endereço base do técnico
    const { data: tech, error: techErr } = await supabase
      .from("technicians")
      .select("id, technician_name, base_address_id, addresses(id, latitude, longitude, geocoding_status, full_address, normalized_address)")
      .eq("id", data.technicianId)
      .single();

    if (techErr) throw new Error(`Erro ao buscar técnico: ${techErr.message}`);
    
    // Check if base address exists, is geocoded (lat/lng) and has valid status
    const { data: baseAddrRaw } = await supabase
      .from("addresses")
      .select("id, latitude, longitude, full_address, city, state, geocoding_status")
      .eq("id", tech?.base_address_id || '')
      .maybeSingle();

    const techLabel = `[id=${data.technicianId} | nome=${tech?.technician_name || 'desconhecido'} | base_address_id=${tech?.base_address_id || 'NULL'}]`;
    if (!tech?.base_address_id) {
      throw new Error(`Técnico SEM base vinculada. ${techLabel}. Vá em Cadastro de Base e vincule um endereço a este técnico.`);
    }
    if (!baseAddrRaw) {
      throw new Error(`Base do técnico aponta para endereço inexistente. ${techLabel}.`);
    }
    if (baseAddrRaw.latitude == null || baseAddrRaw.longitude == null) {
      throw new Error(`Base SEM geolocalização (lat/lng vazios). ${techLabel}. Endereço: "${baseAddrRaw.full_address || ''}".`);
    }
    const validStatus = ['completed', 'manual'];
    if (!baseAddrRaw.geocoding_status || !validStatus.includes(baseAddrRaw.geocoding_status)) {
      throw new Error(`Base com geocoding_status inválido: "${baseAddrRaw.geocoding_status || 'vazio'}" (esperado completed|manual). ${techLabel}.`);
    }


    // 3. Garantir address_id e Geocodificação de endereços envolvidos (Base + Visitas)
    for (const v of (initialVisits || [])) {
      if (!v.address_id && v.full_geocode_address) {
        // Tentar criar o address_id se estiver faltando
        const { data: existingAddr } = await supabase
          .from("addresses")
          .select("id")
          .eq("full_address", v.full_geocode_address)
          .maybeSingle();
        
        if (existingAddr) {
          v.address_id = existingAddr.id;
        } else {
          // Usar a função getOrCreateAddress para garantir que todos os campos sejam preenchidos
          const masterAddress = await getOrCreateAddress(
            supabase,
            v.normalized_address || v.full_geocode_address,
            v.full_geocode_address,
            {
              street_name: v.street_name,
              house_number: v.house_number,
              neighborhood: v.neighborhood,
              city: v.city,
              state: v.state,
              postal_code: v.postal_code
            }
          );
          
          if (masterAddress) {
            v.address_id = masterAddress.id;
          }
        }

        // Atualizar a visita com o novo address_id
        if (v.address_id) {
          await supabase.from("operational_visits").update({ address_id: v.address_id }).eq("id", v.id);
        }
      }
    }

    const visitAddressIds = [...new Set(initialVisits.map((v) => v.address_id).filter((id): id is string => id !== null))];
    const allAddressIds = [...new Set([tech.base_address_id, ...visitAddressIds])];
    
    console.log(`[Phase5Test] Endereços para processar: ${allAddressIds.length} (Base: ${tech.base_address_id}, Visitas: ${visitAddressIds.length})`);

    report.geocoding.total = allAddressIds.length;

    for (const addrId of allAddressIds) {
      const isBase = addrId === tech.base_address_id;
      const { data: addr } = await supabase
        .from("addresses")
        .select("id, normalized_address, geocoding_status, latitude, longitude, full_address, retry_count, street_name, house_number, neighborhood, city, geocoding_city, nominatim_city, geocoding_details, audit_query, last_error, full_geocode_address")
        .eq("id", addrId)
        .single();

      if (!addr) continue;

      let currentStatus = addr.geocoding_status;
      let currentLat = addr.latitude;
      let currentLng = addr.longitude;

      if (currentStatus === "pending" || currentStatus === "failed") {
        // Only re-process if not a manual correction
        const { data: checkManual } = await supabase
          .from("addresses")
          .select("manual_correction")
          .eq("id", addrId)
          .single();
          
        if (checkManual?.manual_correction) {
          console.log(`[Phase5Test] Pulando geocodificação de ${addrId} pois é uma correção manual.`);
          continue;
        }
        // Tentar geocodificar via Nominatim
        // @ts-ignore
        const result = await processPendingGeocoding({ data: { addressId: addrId }, context });
        
        if (result.success && result.coords) {
          currentStatus = result.status || "completed";
          currentLat = result.coords.lat;
          currentLng = result.coords.lng;
          
          if (currentStatus === 'GEO_SUSPEITA') report.geocoding.divergent++;
          else report.geocoding.completed++;
        } else {
          currentStatus = "failed";
          report.geocoding.failed++;
        }
        
        report.geocoding.details.push({ 
          address: addr.full_address || addr.normalized_address || "Endereço sem nome", 
          query_used: (addr as any).audit_query || addr.full_address,
          status: currentStatus, 
          addressId: addr.id,
          coords: (currentLat && currentLng) ? { lat: currentLat, lng: currentLng } : undefined,
          type: isBase ? 'base' : 'visit',
          error: result.success ? undefined : (result.message || addr.last_error || "Falha na geocodificação Nominatim"),
          // Auditoria
          street_name: (addr as any).street_name,
          house_number: (addr as any).house_number,
          neighborhood: (addr as any).neighborhood,
          city: (addr as any).city,
          city_geocoded: (addr as any).geocoding_city,
          nominatim_city: (addr as any).nominatim_city,
          nominatim_details: (addr as any).geocoding_details,
          audit_query: (addr as any).audit_query,
          provider: currentStatus === 'manual' ? 'manual' : 'nominatim'
        });
      } else {
        if (currentStatus === 'completed') report.geocoding.completed++;
        else if (currentStatus === 'manual') report.geocoding.manual++;
        else if (currentStatus === 'GEO_SUSPEITA') report.geocoding.divergent++;
        else report.geocoding.failed++;

        report.geocoding.details.push({ 
          address: addr.full_address || addr.normalized_address || "Endereço sem nome", 
          query_used: (addr as any).audit_query || addr.full_address,
          status: currentStatus || "unknown",
          addressId: addr.id,
          coords: (currentLat && currentLng) ? { lat: currentLat, lng: currentLng } : undefined,
          type: isBase ? 'base' : 'visit',
          error: currentStatus === 'failed' ? (addr.last_error || undefined) : undefined,
          // Auditoria
          street_name: (addr as any).street_name,
          house_number: (addr as any).house_number,
          neighborhood: (addr as any).neighborhood,
          city: (addr as any).city,
          city_geocoded: (addr as any).geocoding_city,
          nominatim_city: (addr as any).nominatim_city,
          nominatim_details: (addr as any).geocoding_details,
          audit_query: (addr as any).audit_query,
          provider: currentStatus === 'manual' ? 'manual' : 'nominatim'
        });
      }
    }

    // 4. Executar Backfill (Persistir coordenadas nas visitas)
    const { data: finalAddrs } = await supabase
      .from("addresses")
      .select("id, latitude, longitude, geocoding_status")
      .in("id", visitAddressIds);
    
    const finalAddrMap = new Map(finalAddrs?.map(a => [a.id, a]) || []);
    
    for (const v of initialVisits) {
      if (v.address_id) {
        const m = finalAddrMap.get(v.address_id);
        if (m?.latitude && m?.longitude && (!v.snapshot_latitude || !v.snapshot_longitude)) {
          // Se for uma correção manual vinda do mestre addresses, manter o flag manual
          const isManual = finalAddrMap.get(v.address_id)?.geocoding_status === 'manual';
          
          await supabase.from("operational_visits").update({
            snapshot_latitude: m.latitude,
            snapshot_longitude: m.longitude,
            geo_source: isManual ? 'manual' : 'test_phase5_backfill_v3'
          }).eq("id", v.id);
        }
      }
    }

    // 5. Re-consultar visitas após o backfill para ter dados atualizados
    const { data: visits, error: reVisitsErr } = await supabase
      .from("operational_visits")
      .select(`
        id, 
        address_id, 
        normalized_address, 
        destination_address,
        start_time, 
        snapshot_latitude, 
        snapshot_longitude,
        addresses(id, full_address, geocoding_status, latitude, longitude, city, geocoding_city, nominatim_city, geocoding_details, audit_query, full_geocode_address)
      `)
      .eq("technician_id", data.technicianId)
      .eq("registration_date", data.date)
      .order("start_time", { ascending: true, nullsFirst: true });

    if (reVisitsErr) throw new Error(`Erro ao re-buscar visitas: ${reVisitsErr.message}`);

    // 6. Criação/Busca da Rota
    let { data: route } = await supabase
      .from("routes")
      .select("*")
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
        .select("*")
        .single();
      
      if (createRouteErr) throw createRouteErr;
      route = newRoute;
    }
    
    if (!route) throw new Error("Falha ao criar ou encontrar rota.");
    report.routeId = route.id;

    if (route.status === 'LOCKED') {
      throw new Error("Rota bloqueada. Reabra a rota antes de recalcular.");
    }

    // 7. Montar Waypoints (Base -> Visitas -> Base)
    const { data: manualWps } = await supabase
      .from("route_waypoints")
      .select("id")
      .eq("route_id", route.id)
      .eq("geo_source", "manual");

    const hasManualAdjustments = (manualWps && manualWps.length > 0);

    if (!hasManualAdjustments) {
        await supabase.from("route_waypoints").delete().eq("route_id", route.id);
    } else {
        console.log(`[Phase5Test] Rota ${route.id} possui ajustes manuais. Pulando limpeza de waypoints.`);
        // Mesmo com ajustes manuais, precisamos retornar o relatório para as telas que esperam Phase5TestReport
        const kmResult = await internalCalculateRouteKM(supabase, route.id);
        
        // Buscar waypoints atuais para popular o relatório
        const { data: currentWps } = await supabase
          .from("route_waypoints")
          .select("*, operational_visits(*, addresses(*))")
          .eq("route_id", route.id)
          .order("sequence_number");

        report.routing.status = "success";
        report.routing.totalDistanceMeters = kmResult.success ? kmResult.totalDistanceMeters || 0 : 0;
        report.routing.geometry = kmResult.success ? kmResult.geometry : undefined;
        report.routing.waypointsCount = currentWps?.length || 0;
        report.routing.points = (currentWps || []).map(wp => ({
          label: wp.waypoint_type === 'VISIT' ? `VISITA (${wp.operational_visit_id?.substring(0,8)})` : `BASE (${wp.waypoint_type})`,
          address: wp.operational_visits?.normalized_address || "Endereço",
          lat: wp.snapshot_latitude || 0,
          lng: wp.snapshot_longitude || 0,
          visitId: wp.operational_visit_id || undefined,
          type: wp.waypoint_type === 'VISIT' ? 'visit' : 'base',
          status: wp.geo_source === 'manual' ? 'manual' : (wp.operational_visits?.addresses?.geocoding_status || 'completed'),
          sequence_number: wp.sequence_number,
          provider: wp.geo_source === 'manual' ? 'manual' : 'nominatim'
        }));

        return report;
    }

    // Re-buscar endereço base atualizado
    const { data: baseAddrUpdated } = await supabase
      .from("addresses")
      .select("id, full_address, latitude, longitude, city, geocoding_city, nominatim_city, geocoding_details, audit_query, geocoding_status, full_geocode_address")
      .eq("id", tech.base_address_id)
      .single();

    const waypointsToInsert: any[] = [];
    const routePoints: Array<any> = [];
    let seq = 1;

    // Início: Base
    if (baseAddrUpdated?.latitude && baseAddrUpdated?.longitude) {
        waypointsToInsert.push({
            route_id: route.id,
            operational_visit_id: null,
            waypoint_type: 'BASE_START',
            sequence_number: seq++,
            snapshot_latitude: baseAddrUpdated.latitude,
            snapshot_longitude: baseAddrUpdated.longitude,
            is_excluded: false
        });
        routePoints.push({
            label: "BASE (INÍCIO)",
            address: baseAddrUpdated.full_address || "Endereço Base",
            lat: baseAddrUpdated.latitude,
            lng: baseAddrUpdated.longitude,
            type: 'base',
            status: baseAddrUpdated.geocoding_status || 'completed',
            technician: tech.technician_name,
            original_address: baseAddrUpdated.full_address,
            geocoding_address: baseAddrUpdated.full_geocode_address,
            city_excel: baseAddrUpdated.city,
            city_geocoded: baseAddrUpdated.geocoding_city,
            nominatim_city: baseAddrUpdated.nominatim_city,
            nominatim_details: baseAddrUpdated.geocoding_details,
            audit_query: baseAddrUpdated.audit_query,
            provider: baseAddrUpdated.geocoding_status === 'manual' ? 'manual' : 'nominatim',
            sequence_number: seq - 1
        });
    }

    // Intermediários: Visitas
    let visitsIncluded = 0;
    for (const v of (visits || [])) {
        if (v.snapshot_latitude && v.snapshot_longitude) {
            waypointsToInsert.push({
                route_id: route.id,
                operational_visit_id: v.id,
                waypoint_type: 'VISIT',
                sequence_number: seq++,
                snapshot_latitude: v.snapshot_latitude,
                snapshot_longitude: v.snapshot_longitude,
                is_excluded: false
            });
            routePoints.push({
                label: `VISITA (${v.id.substring(0,8)})`,
                address: v.normalized_address || "Endereço da Visita",
                lat: v.snapshot_latitude,
                lng: v.snapshot_longitude,
                visitId: v.id,
                type: 'visit',
                status: (v.addresses as any)?.geocoding_status || 'completed',
                technician: tech.technician_name,
                original_address: v.destination_address || v.normalized_address,
                geocoding_address: (v.addresses as any)?.full_geocode_address,
                city_excel: (v.addresses as any)?.city,
                city_geocoded: (v.addresses as any)?.geocoding_city,
                nominatim_city: (v.addresses as any)?.nominatim_city,
                nominatim_details: (v.addresses as any)?.geocoding_details,
                audit_query: (v.addresses as any)?.audit_query,
                provider: (v.addresses as any)?.geocoding_status === 'manual' ? 'manual' : 'nominatim',
                sequence_number: seq - 1
            });
            visitsIncluded++;
        } else {
            // Detalhes da visita ignorada
            routePoints.push({
              label: `VISITA IGNORADA (${v.id.substring(0,8)})`,
              address: v.normalized_address || "Endereço da Visita",
              lat: 0,
              lng: 0,
              visitId: v.id,
              type: 'visit',
              status: (v.addresses as any)?.geocoding_status || 'failed',
              city_excel: (v.addresses as any)?.city,
              details: {
                operational_visit_id: v.id,
                address_id: v.address_id,
                geocoding_status: (v.addresses as any)?.geocoding_status,
                address_lat: (v.addresses as any)?.latitude,
                address_lng: (v.addresses as any)?.longitude,
                snapshot_latitude: v.snapshot_latitude,
                snapshot_longitude: v.snapshot_longitude,
                reason: "Falta de coordenadas válidas tanto no snapshot quanto no endereço mestre."
              }
            });
        }
    }
    report.routing.visitsIncluded = visitsIncluded;

    // Fim: Retorno à Base
    if (baseAddrUpdated?.latitude && baseAddrUpdated?.longitude) {
        waypointsToInsert.push({
            route_id: route.id,
            operational_visit_id: null,
            waypoint_type: 'BASE_END',
            sequence_number: seq++,
            snapshot_latitude: baseAddrUpdated.latitude,
            snapshot_longitude: baseAddrUpdated.longitude,
            is_excluded: false
        });
        routePoints.push({
            label: "BASE (FIM)",
            address: baseAddrUpdated.full_address || "Endereço Base",
            lat: baseAddrUpdated.latitude,
            lng: baseAddrUpdated.longitude,
            type: 'base',
            status: baseAddrUpdated.geocoding_status || 'completed',
            technician: tech.technician_name,
            original_address: baseAddrUpdated.full_address,
            geocoding_address: baseAddrUpdated.full_geocode_address,
            city_excel: baseAddrUpdated.city,
            city_geocoded: baseAddrUpdated.geocoding_city,
            nominatim_city: baseAddrUpdated.nominatim_city,
            nominatim_details: baseAddrUpdated.geocoding_details,
            audit_query: baseAddrUpdated.audit_query,
            provider: baseAddrUpdated.geocoding_status === 'manual' ? 'manual' : 'nominatim',
            sequence_number: seq - 1
        });
    }

    report.routing.points = routePoints;

    if (waypointsToInsert.length > 0) {
        const { error: insertWaypointsErr } = await supabase.from("route_waypoints").insert(waypointsToInsert);
        if (insertWaypointsErr) throw insertWaypointsErr;
        
        report.routing.waypointsCount = waypointsToInsert.length;
        
        // 8. Calcular KM Real via OSRM
        try {
          const routingResult = await internalCalculateRouteKM(supabase, route.id);
          if (routingResult.success && routingResult.totalDistanceMeters !== undefined) {
            report.routing.totalDistanceMeters = routingResult.totalDistanceMeters;
            report.routing.geometry = routingResult.geometry;
          } else {
            report.routing.error = routingResult.message;
          }
        } catch (routeErr: any) {
          console.error("[Phase5Test] Erro ao calcular rota:", routeErr);
          report.routing.error = "Erro no motor OSRM: " + routeErr.message;
        }
    }

    // 9. Definir Status da Rota considerando alertas
    const hasFailures = report.geocoding.failed > 0;
    const hasWarnings = report.geocoding.divergent > 0;
    
    if (hasFailures) {
      report.routing.status = "partial_success";
    } else if (hasWarnings) {
      report.routing.status = "success_with_warnings";
    } else {
      report.routing.status = "success";
    }

    // 10. Persistir na tabela de rotas para a tela operacional
    await supabase.from("routes").update({
      status: 'CALCULATED',
      total_operational_visits: visitsIncluded,
      total_visits_found: report.routing.visitsFound,
      has_geocoding_failures: hasFailures,
      has_geocoding_warnings: hasWarnings,
      total_km: report.routing.totalDistanceMeters / 1000,
      calculated_distance_meters: report.routing.totalDistanceMeters,
      route_geometry: report.routing.geometry,
      updated_at: new Date().toISOString()
    }).eq("id", route.id);


    return report;
  });
