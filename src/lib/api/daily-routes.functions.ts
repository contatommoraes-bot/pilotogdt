import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { internalCalculateRouteKM } from "./routing.functions";
import { getOrCreateAddress } from "./geocoding.functions";
import {
  assertCanAct,
  assertCanOperateRoute,
  assertCanSeeTechnician,
  getVisibleTechnicianIds,
} from "./_authz";


function normalizeAddress(s: string): string {
  return (s || "")
    .toString()
    .toUpperCase()
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/\s+/g, " ")
    .trim();
}


export const listDailyRoutes = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { date: string; supervisorId?: string; technicianId?: string; city?: string; routeStatus?: string; geoStatus?: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;

    // Escopo: admin/gerência veem todos; demais somente vinculados
    const visible = await getVisibleTechnicianIds(supabase, userId);

    // Buscar técnicos respeitando escopo
    let techQuery = supabase
      .from('technicians')
      .select(`
        id,
        technician_name,
        base_address_id,
        addresses!technicians_base_address_id_fkey (
          id, latitude, longitude, geocoding_status, full_address
        )
      `)
      .order('technician_name');

    if (data.technicianId) {
      if (visible && !visible.has(data.technicianId)) return [];
      techQuery = techQuery.eq('id', data.technicianId);
    } else if (visible) {
      const ids = Array.from(visible);
      if (ids.length === 0) return [];
      techQuery = techQuery.in('id', ids);
    }

    const { data: techs, error: techError } = await techQuery;
    if (techError) throw techError;


    // Buscar rotas na data
    let routesQuery = supabase
      .from('routes')
      .select(`
        *,
        technicians (id, technician_name)
      `)
      .eq('route_date', data.date);
    
    if (data.routeStatus) {
        routesQuery = routesQuery.eq('status', data.routeStatus as any);
    }

    const { data: routesOnDate, error: routesError } = await routesQuery;
    if (routesError) throw routesError;

    // Buscar técnicos com visitas na data (com info para contagem de GEO)
    const { data: visitsOnDate } = await supabase
      .from('operational_visits')
      .select(`
        id, technician_id, snapshot_latitude, snapshot_longitude,
        addresses ( latitude, longitude, geocoding_status )
      `)
      .eq('registration_date', data.date);

    const visitsByTech = new Map<string, { count: number; pending: number }>();
    (visitsOnDate || []).forEach((v: any) => {
      const cur = visitsByTech.get(v.technician_id) || { count: 0, pending: 0 };
      cur.count += 1;
      const addr: any = Array.isArray(v.addresses) ? v.addresses[0] : v.addresses;
      const hasSnapshot = v.snapshot_latitude != null && v.snapshot_longitude != null;
      const hasAddrGeo = addr && addr.latitude != null && addr.longitude != null && ['completed', 'manual'].includes(addr.geocoding_status || '');
      if (!hasSnapshot && !hasAddrGeo) cur.pending += 1;
      visitsByTech.set(v.technician_id, cur);
    });
    const techIdsWithVisits = Array.from(visitsByTech.keys());

    const results = techs
      .filter(t => {
          const hasRoute = routesOnDate?.some(r => r.technician_id === t.id);
          const hasVisits = techIdsWithVisits.includes(t.id);
          // Se houver filtro de técnico, já foi aplicado na query. 
          // Se não houver, mostramos quem tem movimento.
          return hasRoute || hasVisits || data.technicianId === t.id;
      })
      .map(tech => {
        const route = routesOnDate?.find(r => r.technician_id === tech.id);
        const hasVisits = techIdsWithVisits.includes(tech.id);
        const baseAddr: any = Array.isArray((tech as any).addresses) ? (tech as any).addresses[0] : (tech as any).addresses;
        const hasBaseId = !!tech.base_address_id;
        const hasBaseGeo = !!(baseAddr && baseAddr.latitude != null && baseAddr.longitude != null);
        const validStatus = baseAddr && ['completed', 'manual'].includes(baseAddr.geocoding_status || '');
        let baseStatus: 'OK' | 'NO_BASE' | 'NO_GEO' = 'NO_BASE';
        if (hasBaseId && hasBaseGeo && validStatus) baseStatus = 'OK';
        else if (hasBaseId && !hasBaseGeo) baseStatus = 'NO_GEO';

        const vStats = visitsByTech.get(tech.id) || { count: 0, pending: 0 };

        // Status derivado quando ainda não há rota persistida:
        //  - NO_VISITS: nenhuma visita no dia
        //  - PENDING_GEO: visitas com GEO pendentes (bloqueia cálculo)
        //  - READY_FOR_CALCULATION: base OK + visitas com GEO OK + sem rota
        let derivedStatus: string;
        if (route?.status) {
          derivedStatus = route.status;
        } else if (!hasVisits) {
          derivedStatus = 'NO_VISITS';
        } else if (vStats.pending > 0 || baseStatus !== 'OK') {
          derivedStatus = 'PENDING_GEO';
        } else {
          derivedStatus = 'READY_FOR_CALCULATION';
        }

        return {
          technician_id: tech.id,
          technician_name: tech.technician_name,
          base_address_id: tech.base_address_id,
          base_status: baseStatus,
          base_full_address: baseAddr?.full_address || null,
          route_id: route?.id || null,
          status: derivedStatus,
          has_geocoding_failures: route?.has_geocoding_failures || false,
          has_geocoding_warnings: route?.has_geocoding_warnings || false,
          total_km: route?.total_km || 0,
          total_visits: route?.total_operational_visits || vStats.count || 0,
          total_visits_found: route?.total_visits_found || 0,
          visits_count: vStats.count,
          visits_geo_pending: vStats.pending,

          updated_at: route?.updated_at || null,
          approved_at: route?.approved_at || null,
          locked_at: route?.locked_at || null
        };
      });

    return results;
  });

export const getTechnicianDayVisits = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { technicianId: string; date: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanSeeTechnician(supabase, userId, data.technicianId);
    const { data: tech } = await supabase
      .from('technicians')
      .select(`id, technician_name, base_address_id, addresses!technicians_base_address_id_fkey(full_address, latitude, longitude, geocoding_status)`)
      .eq('id', data.technicianId)
      .single();



    const { data: visits, error } = await supabase
      .from('operational_visits')
      .select(`
        id, work_order, contract_number, destination_address, normalized_address,
        start_time, end_time, snapshot_latitude, snapshot_longitude, address_id,
        addresses ( id, full_address, latitude, longitude, geocoding_status )
      `)
      .eq('technician_id', data.technicianId)
      .eq('registration_date', data.date)
      .order('start_time', { ascending: true });

    if (error) throw error;
    return { technician: tech, visits: visits || [] };
  });

export const getRouteDetails = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { routeId: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanOperateRoute(supabase, userId, data.routeId);



    const { data: route, error: routeErr } = await supabase
      .from('routes')
      .select(`
        *,
        technicians (
          id, 
          technician_name,
          addresses!technicians_base_address_id_fkey (
            full_address
          )
        )
      `)
      .eq('id', data.routeId)
      .single();

    if (routeErr) throw routeErr;

    const { data: waypoints, error: wpErr } = await supabase
      .from('route_waypoints')
      .select(`
        *,
        operational_visits (
          id, 
          address_id,
          normalized_address, 
          destination_address, 
          work_order, 
          contract_number,
          start_time,
          end_time,
          cod_summary,
          stop_reason,
          visit_type,
          street_name,
          house_number,
          neighborhood,
          city,
          state,
          postal_code,
          addresses (
            id, 
            full_address, 
            city, 
            geocoding_city, 
            nominatim_city, 
            geocoding_status, 
            latitude, 
            longitude,
            audit_query
          )
        )
      `)
      .eq('route_id', data.routeId)
      .order('sequence_number', { ascending: true });

    if (wpErr) throw wpErr;

    return {
      route,
      waypoints
    };
  });

export const approveRoute = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { routeId: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanAct(supabase, userId, "approve_route");
    await assertCanOperateRoute(supabase, userId, data.routeId);
    const { data: userData } = await supabase.auth.getUser();


    
    const { data: route } = await supabase
      .from('routes')
      .select('status, calculated_distance_meters, calculated_duration_seconds, route_geometry')
      .eq('id', data.routeId)
      .single();

    if (!route) throw new Error('Rota não encontrada.');
    if ((route as any).status === 'READY_FOR_CALCULATION') {
      throw new Error('Recalcule a rota antes de aprovar. A sequência foi alterada.');
    }
    if (!route.calculated_distance_meters || route.calculated_distance_meters <= 0) {
      throw new Error('Recalcule a rota antes de aprovar. A sequência foi alterada.');
    }
    if (!route.route_geometry) {
      throw new Error('Recalcule a rota antes de aprovar. A sequência foi alterada.');
    }

    const { error } = await supabase
      .from('routes')
      .update({
        status: 'LOCKED',
        approved_distance_meters: route?.calculated_distance_meters,
        approved_duration_seconds: route?.calculated_duration_seconds,
        approved_by_id: userData.user?.id,
        approved_by_name: userData.user?.email,
        approved_at: new Date().toISOString(),
        locked_by_id: userData.user?.id,
        locked_by_name: userData.user?.email,
        locked_at: new Date().toISOString()
      })
      .eq('id', data.routeId);

    if (error) throw error;
    return { success: true };
  });

export const excludeWaypoint = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { waypointId: string; reason: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanAct(supabase, userId, "exclude_waypoint");



    // 1. Buscar waypoint + status da rota (bloquear se LOCKED ou se for BASE)
    const { data: wp } = await supabase
      .from('route_waypoints')
      .select('route_id, waypoint_type, routes(status)')
      .eq('id', data.waypointId)
      .single();

    if (!wp) throw new Error('Waypoint não encontrado.');
    if (wp.route_id) await assertCanOperateRoute(supabase, userId, wp.route_id);
    const routeStatus = (wp as any).routes?.status;
    if (routeStatus === 'LOCKED') {

      throw new Error('Rota bloqueada. Reabra a rota antes de excluir paradas.');
    }
    if (wp.waypoint_type === 'BASE_START' || wp.waypoint_type === 'BASE_END') {
      throw new Error('Não é possível excluir a Base Início ou Base Fim.');
    }

    // 2. Marcar como excluído
    const { error } = await supabase
      .from('route_waypoints')
      .update({
        is_excluded: true,
        exclusion_reason: data.reason
      })
      .eq('id', data.waypointId);

    if (error) throw error;

    // 3. Invalidar KM/geometry/cache anterior e marcar rota como pronta para recálculo
    if (wp.route_id) {
      await supabase
        .from('routes')
        .update({
          status: 'READY_FOR_CALCULATION',
          total_km: null,
          calculated_distance_meters: null,
          calculated_duration_seconds: null,
          route_geometry: null,
          recalculation_requested_at: new Date().toISOString(),
          recalculation_reason: `Waypoint excluído (${data.reason})`
        })
        .eq('id', wp.route_id);
    }

    return { success: true };
  });

export const reorderWaypoints = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { routeId: string; waypoints: { id: string, sequence_number: number }[] }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanAct(supabase, userId, "edit_sequence");
    await assertCanOperateRoute(supabase, userId, data.routeId);


    // Existe UNIQUE (route_id, sequence_number). Atualizar direto gera conflito
    // quando duas posições são trocadas. Fase 1: mover tudo para um intervalo
    // temporário. Fase 2: aplicar a sequência final.
    const TEMP_OFFSET = 100000;

    for (const wp of data.waypoints) {
      const { error: e1 } = await supabase
        .from('route_waypoints')
        .update({ sequence_number: TEMP_OFFSET + wp.sequence_number })
        .eq('id', wp.id);
      if (e1) throw new Error(`Falha ao preparar reordenação (fase 1): ${e1.message}`);
    }

    for (const wp of data.waypoints) {
      const { error: e2 } = await supabase
        .from('route_waypoints')
        .update({
          sequence_number: wp.sequence_number,
          manually_reordered: true,
        })
        .eq('id', wp.id);
      if (e2) throw new Error(`Falha ao salvar reordenação (fase 2): ${e2.message}`);
    }

    // Invalidar KM/geometry e forçar recálculo
    await supabase
      .from('routes')
      .update({
        status: 'READY_FOR_CALCULATION',
        calculated_distance_meters: null,
        total_km: null,
        calculated_duration_seconds: null,
        route_geometry: null,
        calculation_log: 'Sequência alterada manualmente. Recalcule o KM antes de aprovar.' as any,
      })
      .eq('id', data.routeId);

    return { success: true };
  });

export const updateWaypointGeo = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { 
    addressId: string; 
    latitude: number; 
    longitude: number; 
    reason: string; 
    routeId: string;
    waypointId?: string;
    visitId?: string;
  }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanAct(supabase, userId, "fix_geo");
    const { data: userData } = await supabase.auth.getUser();


    // Log temporário para debug conforme solicitado
    console.log("[updateWaypointGeo] Dados recebidos:", {
      addressId: data.addressId,
      routeId: data.routeId,
      waypointId: data.waypointId,
      visitId: data.visitId,
      newLat: data.latitude,
      newLng: data.longitude
    });

    // Validar UUIDs para evitar erro de sintaxe
    const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    
    if (!data.addressId || !uuidRegex.test(data.addressId)) {
      throw new Error("ID de endereço inválido (UUID esperado)");
    }
    
    if (!data.routeId || !uuidRegex.test(data.routeId)) {
      throw new Error("ID de rota inválido (UUID esperado)");
    }

    await assertCanOperateRoute(supabase, userId, data.routeId);



    // 1. Buscar GEO atual para histórico
    const { data: oldAddr } = await supabase
      .from('addresses')
      .select('latitude, longitude')
      .eq('id', data.addressId)
      .single();

    // 2. Atualizar addresses
    const { error: addrErr } = await supabase
      .from('addresses')
      .update({
        latitude: data.latitude,
        longitude: data.longitude,
        geocoding_status: 'manual',
        manual_correction: true,
        last_geocoded_at: new Date().toISOString()
      })
      .eq('id', data.addressId);
    
    if (addrErr) throw addrErr;

    // 3. Atualizar snapshot no waypoint se fornecido
    if (data.waypointId && uuidRegex.test(data.waypointId)) {
      await supabase
        .from('route_waypoints')
        .update({
          snapshot_latitude: data.latitude,
          snapshot_longitude: data.longitude,
          adjustment_reason: data.reason,
          geo_source: 'manual'
        })
        .eq('id', data.waypointId);
    }

    // 4. Atualizar snapshot na visita se fornecida
    if (data.visitId && uuidRegex.test(data.visitId)) {
      await supabase
        .from('operational_visits')
        .update({
          snapshot_latitude: data.latitude,
          snapshot_longitude: data.longitude,
          geo_source: 'manual'
        })
        .eq('id', data.visitId);
    }

    // 5. Registrar correção
    await supabase.from('address_corrections').insert({
      address_id: data.addressId,
      old_latitude: oldAddr?.latitude,
      old_longitude: oldAddr?.longitude,
      new_latitude: data.latitude,
      new_longitude: data.longitude,
      correction_reason: data.reason,
      corrected_by: userData.user?.id
    });

    // 6. Marcar rota para recálculo
    await supabase
      .from('routes')
        .update({ 
          status: 'READY_FOR_CALCULATION' as any,
          calculated_distance_meters: null,
          total_km: null,
          calculated_duration_seconds: null,
          calculation_log: "Aguardando recálculo após ajuste manual" as any
        })
      .eq('id', data.routeId);

    return { success: true };
  });

export const addManualStop = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { 
    routeId: string; 
    technicianId: string; 
    date: string; 
    stopType: string; 
    address: string; 
    latitude: number; 
    longitude: number; 
    notes: string;
    sequenceNumber: number;
  }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanAct(supabase, userId, "add_manual_stop");
    await assertCanOperateRoute(supabase, userId, data.routeId);
    await assertCanSeeTechnician(supabase, userId, data.technicianId);

    // 0. Validar rota: não permitir adicionar parada em rota LOCKED

    const { data: route, error: routeErr } = await supabase
      .from('routes')
      .select('id, status')
      .eq('id', data.routeId)
      .single();
    if (routeErr) throw routeErr;
    if (route?.status === 'LOCKED') {
      throw new Error('Rota bloqueada. Reabra a rota antes de adicionar paradas.');
    }

    // 1. Buscar ou criar endereço (idempotente) — evita duplicate key
    const normalized = normalizeAddress(data.address);
    const masterAddr = await getOrCreateAddress(
      supabase,
      normalized,
      data.address,
    );

    if (
      data.latitude != null &&
      data.longitude != null &&
      (masterAddr.created || masterAddr.latitude == null || masterAddr.longitude == null)
    ) {
      await supabase
        .from('addresses')
        .update({
          latitude: data.latitude,
          longitude: data.longitude,
          geocoding_status: 'manual',
          manual_correction: true,
          last_geocoded_at: new Date().toISOString(),
        })
        .eq('id', masterAddr.id);
    }
    const addr = { id: masterAddr.id };

    // 2. Buscar visita existente equivalente (idempotência) — o índice único
    // uq_operational_visits_composite_v2 cobre (technician_id, registration_date,
    // coalesce(contract_number,''), normalized_address, coalesce(start_time),
    // coalesce(end_time)) WHERE work_order IS NULL.
    let visit: { id: string } | null = null;
    const { data: existingVisit, error: existingErr } = await supabase
      .from('operational_visits')
      .select('id')
      .eq('technician_id', data.technicianId)
      .eq('registration_date', data.date)
      .eq('normalized_address', normalized)
      .is('work_order', null)
      .is('contract_number', null)
      .is('start_time', null)
      .is('end_time', null)
      .limit(1)
      .maybeSingle();
    if (existingErr) {
      console.error('[addManualStop] Falha ao buscar visita existente:', existingErr);
      throw new Error(`Falha ao verificar visita existente: ${existingErr.message}`);
    }

    if (existingVisit) {
      // Reutilizar apenas o id — não atualizar snapshots/endereço (trigger de imutabilidade)
      visit = { id: existingVisit.id };

    } else {
      const { data: created, error: visitErr } = await supabase
        .from('operational_visits')
        .insert({
          technician_id: data.technicianId,
          address_id: addr.id,
          registration_date: data.date,
          visit_type: 'manual_stop',
          stop_reason: data.stopType,
          destination_address: data.address,
          normalized_address: normalized,
          cod_summary: data.notes,
          snapshot_latitude: data.latitude,
          snapshot_longitude: data.longitude,
          source_rule: 'wo_grouping' as any,
        })
        .select('id')
        .single();
      if (visitErr) {
        console.error('[addManualStop] Falha ao criar visita da parada:', visitErr);
        throw new Error(
          `Falha ao criar visita da parada (${data.stopType}): ${visitErr.message || visitErr.details || visitErr.hint || 'erro desconhecido'}`
        );
      }
      visit = created;
    }

    if (!visit) throw new Error('Falha ao resolver visita operacional da parada.');

    // 3. Verificar se já existe waypoint dessa visita nesta rota (idempotência)

    const { data: existingWp, error: existingWpErr } = await supabase
      .from('route_waypoints')
      .select('id, sequence_number')
      .eq('route_id', data.routeId)
      .eq('operational_visit_id', visit.id)
      .limit(1)
      .maybeSingle();
    if (existingWpErr) {
      console.error('[addManualStop] Falha ao verificar waypoint existente:', existingWpErr);
      throw new Error(`Falha ao verificar parada existente na rota: ${existingWpErr.message}`);
    }

    // Definir posição alvo. Garantir que BASE_START fique em 1 e BASE_END fique como último.
    const { data: allWps, error: wpListErr } = await supabase
      .from('route_waypoints')
      .select('id, sequence_number, waypoint_type, operational_visit_id')
      .eq('route_id', data.routeId)
      .order('sequence_number', { ascending: true });
    if (wpListErr) {
      console.error('[addManualStop] Falha ao listar waypoints:', wpListErr);
      throw new Error(`Falha ao ler sequência da rota: ${wpListErr.message}`);
    }

    const wpList = (allWps || []).filter((w) => !existingWp || w.id !== existingWp.id);
    const baseEnd = wpList.find((w) => w.waypoint_type === 'BASE_END');
    const maxNonEnd = wpList
      .filter((w) => w.waypoint_type !== 'BASE_END')
      .reduce((acc, w) => Math.max(acc, w.sequence_number || 0), 1);

    let target = data.sequenceNumber;
    if (!target || target < 2) target = baseEnd ? baseEnd.sequence_number : maxNonEnd + 1;
    if (baseEnd && target > baseEnd.sequence_number) target = baseEnd.sequence_number;

    if (existingWp) {
      // Reativar se estava excluído (item ficara em "Itens removidos da rota")
      const { error: reactivateErr } = await supabase
        .from('route_waypoints')
        .update({ is_excluded: false, exclusion_reason: null })
        .eq('id', existingWp.id);
      if (reactivateErr) {
        console.error('[addManualStop] Falha ao reativar waypoint da parada:', reactivateErr);
        throw new Error(`Falha ao reativar parada existente: ${reactivateErr.message}`);
      }
      // Garantir posição pedida (se diferente)
      if (existingWp.sequence_number !== target) {
        // Mover temporariamente para posição "livre" para não colidir com o unique
        const parkSeq = (wpList.reduce((acc, w) => Math.max(acc, w.sequence_number || 0), 0)) + 1000;
        await supabase.from('route_waypoints').update({ sequence_number: parkSeq }).eq('id', existingWp.id);
        const toShift = wpList.filter((w) => (w.sequence_number || 0) >= target);
        for (const wp of [...toShift].sort((a, b) => (b.sequence_number || 0) - (a.sequence_number || 0))) {
          const { error: shiftErr } = await supabase
            .from('route_waypoints')
            .update({ sequence_number: (wp.sequence_number || 0) + 1 })
            .eq('id', wp.id);
          if (shiftErr) {
            console.error('[addManualStop] Falha ao reordenar waypoints:', shiftErr);
            throw new Error(`Falha ao reordenar paradas da rota: ${shiftErr.message}`);
          }
        }
        await supabase.from('route_waypoints').update({ sequence_number: target }).eq('id', existingWp.id);
      }
    } else {
      // Empurrar para frente quem estiver em >= target
      const toShift = wpList.filter((w) => (w.sequence_number || 0) >= target);
      for (const wp of [...toShift].sort((a, b) => (b.sequence_number || 0) - (a.sequence_number || 0))) {
        const { error: shiftErr } = await supabase
          .from('route_waypoints')
          .update({ sequence_number: (wp.sequence_number || 0) + 1 })
          .eq('id', wp.id);
        if (shiftErr) {
          console.error('[addManualStop] Falha ao reordenar waypoints:', shiftErr);
          throw new Error(`Falha ao reordenar paradas da rota: ${shiftErr.message}`);
        }
      }

      // 4. Criar waypoint do tipo MANUAL_STOP
      const { error: wpErr } = await supabase
        .from('route_waypoints')
        .insert({
          route_id: data.routeId,
          operational_visit_id: visit.id,
          sequence_number: target,
          waypoint_type: 'MANUAL_STOP',
          snapshot_latitude: data.latitude,
          snapshot_longitude: data.longitude,
        });
      if (wpErr) {
        console.error('[addManualStop] Falha ao criar waypoint da parada:', wpErr);
        throw new Error(`Falha ao inserir parada na sequência: ${wpErr.message || wpErr.details || 'erro desconhecido'}`);
      }
    }


    // 5. Marcar rota como precisa recalcular e invalidar KM anterior
    const { error: routeUpdErr } = await supabase
      .from('routes')
      .update({
        status: 'READY_FOR_CALCULATION',
        total_km: null,
        calculated_distance_meters: null,
        calculated_duration_seconds: null,
        route_geometry: null,
        recalculation_requested_at: new Date().toISOString(),
        recalculation_reason: `Parada manual adicionada (${data.stopType})`
      })
      .eq('id', data.routeId);
    if (routeUpdErr) {
      console.error('[addManualStop] Falha ao marcar rota para recálculo:', routeUpdErr);
      throw new Error(`Falha ao atualizar rota para recálculo: ${routeUpdErr.message}`);
    }

    return { success: true, sequence_number: target };
  });


export const reopenRoute = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { routeId: string; reason: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanAct(supabase, userId, "reopen_route");
    await assertCanOperateRoute(supabase, userId, data.routeId);
    const { data: userData } = await supabase.auth.getUser();


    const { error } = await supabase
      .from('routes')
      .update({
        status: 'READY_FOR_CALCULATION', // Volta para pronto para cálculo ou rascunho
        reopened_at: new Date().toISOString(),
        reopened_by_id: userData.user?.id,
        reopened_by_name: userData.user?.email,
        reopen_reason: data.reason
      })
      .eq('id', data.routeId);

    if (error) throw error;
    return { success: true };
  });


