import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { assertCanAct, assertCanOperateRoute } from "./_authz";
import crypto from "crypto";


/**
 * Interface para retorno do OSRM
 */
interface OSRMRouteResponse {
  code: string;
  routes: Array<{
    geometry: string;
    legs: Array<{
      steps: any[];
      distance: number;
      duration: number;
      summary: string;
    }>;
    distance: number;
    duration: number;
  }>;
  waypoints: any[];
}

/**
 * Calcula rota via OSRM (Open Source Routing Machine)
 */
const OSRM_ENDPOINTS = [
  "https://router.project-osrm.org/route/v1/driving",
  "https://routing.openstreetmap.de/routed-car/route/v1/driving",
];

export async function calculateRouteWithOSRM(
  coordinates: string,
): Promise<{ ok: true; data: OSRMRouteResponse } | { ok: false; httpStatus?: number; code?: string; message: string }> {
  let lastFailure: { ok: false; httpStatus?: number; code?: string; message: string } = {
    ok: false,
    message: "Não foi possível contatar o provedor de rota.",
  };

  for (const base of OSRM_ENDPOINTS) {
    try {
      // coordinates format: "lng,lat;lng,lat;lng,lat"
      const url = `${base}/${coordinates}?overview=full&geometries=polyline&steps=true`;

      const response = await fetch(url, {
        headers: {
          "User-Agent": "GDT-Roteirizacao/1.0 (+https://pilotogdt.lovable.app)",
          Accept: "application/json",
        },
      });
      const bodyText = await response.text();
      let parsed: any = null;
      try { parsed = JSON.parse(bodyText); } catch { /* not json */ }

      if (!response.ok) {
        console.error(`[OSRM] ${base} HTTP ${response.status} body=${bodyText.slice(0, 300)}`);
        if (response.status === 403 || response.status === 401) {
          lastFailure = { ok: false, httpStatus: response.status, message: "O provedor de rota recusou a requisição (HTTP 403). Tente novamente em alguns minutos." };
          continue; // tenta o próximo provedor
        }
        if (response.status === 429) {
          lastFailure = { ok: false, httpStatus: 429, message: "O provedor de rota está temporariamente indisponível (limite de requisições). Tente novamente em alguns minutos." };
          continue;
        }
        if (response.status >= 500) {
          lastFailure = { ok: false, httpStatus: response.status, message: "O provedor de rota está indisponível no momento. Tente novamente em alguns minutos." };
          continue;
        }
        return { ok: false, httpStatus: response.status, code: parsed?.code, message: parsed?.message || `Provedor de rota retornou HTTP ${response.status}.` };
      }

      const data = parsed as OSRMRouteResponse;
      if (!data || data.code !== "Ok") {
        console.error(`[OSRM] code=${data?.code} message=${(data as any)?.message}`);
        return { ok: false, httpStatus: response.status, code: data?.code, message: (data as any)?.message || `Provedor retornou ${data?.code || "erro"}.` };
      }
      return { ok: true, data };
    } catch (error: any) {
      console.error(`Falha no cálculo OSRM (${base}):`, error);
      lastFailure = { ok: false, message: `Não foi possível contatar o provedor de rota: ${error?.message || error}` };
    }
  }

  return lastFailure;
}



/**
 * Gera hash para cache de rota
 */
function generateRouteHash(coordinates: string, provider: string): string {
  return crypto.createHash("sha256").update(`${provider}:${coordinates}`).digest("hex");
}

/**
 * Lógica interna de cálculo de KM (pode ser chamada de dentro de outras Server Functions ou como endpoint)
 */
export async function internalCalculateRouteKM(supabase: any, routeId: string) {
    console.log(`[internalCalculateRouteKM] Iniciando cálculo para rota: ${routeId}`);
    
    // 1. Verificar se a rota está LOCKED
    const { data: route, error: routeErr } = await supabase
      .from("routes")
      .select("id, status, technician_id")
      .eq("id", routeId)
      .single();

    if (routeErr || !route) {
      console.error(`[internalCalculateRouteKM] Erro ao buscar rota ${routeId}:`, routeErr);
      throw new Error("Rota não encontrada");
    }
    
    if (route.status === 'LOCKED') {
      console.warn(`[internalCalculateRouteKM] Rota ${routeId} está bloqueada (LOCKED).`);
      return { success: false, message: "Rota está bloqueada para alterações." };
    }

    // 2. Buscar waypoints ordenados que não estão excluídos
    const { data: waypoints, error: wpErr } = await supabase
      .from("route_waypoints")
      .select(`
        id, 
        sequence_number,
        snapshot_latitude,
        snapshot_longitude,
        waypoint_type,
        geo_source
      `)
      .eq("route_id", routeId)
      .eq("is_excluded", false)
      .order("sequence_number", { ascending: true });

    if (wpErr || !waypoints || waypoints.length < 2) {
      console.error(`[internalCalculateRouteKM] Waypoints insuficientes para rota ${routeId}:`, wpErr);
      return { success: false, message: "Waypoints insuficientes para cálculo." };
    }

    console.log(`[internalCalculateRouteKM] Rota ${routeId}: ${waypoints.length} waypoints ativos.`);

    // 3. Validar coordenadas antes de montar a chamada
    const invalid: Array<{ seq: number; type: string; lat: any; lng: any; reason: string }> = [];
    for (const wp of waypoints as any[]) {
      const lat = wp.snapshot_latitude;
      const lng = wp.snapshot_longitude;
      let reason = "";
      if (lat === null || lat === undefined || lng === null || lng === undefined) reason = "coordenada ausente";
      else if (typeof lat !== "number" || typeof lng !== "number" || !isFinite(lat) || !isFinite(lng)) reason = "coordenada não numérica";
      else if (lat < -90 || lat > 90 || lng < -180 || lng > 180) reason = "coordenada fora do intervalo válido";
      else if (lat === 0 && lng === 0) reason = "coordenada (0,0) inválida";
      if (reason) invalid.push({ seq: wp.sequence_number, type: wp.waypoint_type, lat, lng, reason });
    }
    if (invalid.length > 0) {
      const detalhe = invalid
        .map((w) => `#${w.seq} (${w.type}): ${w.reason}`)
        .join("; ");
      console.error(`[internalCalculateRouteKM] Coordenadas inválidas na rota ${routeId}: ${detalhe}`);
      return {
        success: false,
        errorType: "INVALID_COORDINATES",
        invalidWaypoints: invalid,
        message: `Há coordenada inválida na sequência da rota. Revise os pontos antes de recalcular. Pontos com problema: ${detalhe}.`,
      } as any;
    }

    // 4. Montar string de coordenadas para o OSRM
    const coordString = waypoints
      .map((wp: any) => `${wp.snapshot_longitude},${wp.snapshot_latitude}`)
      .join(";");

    console.log(`[internalCalculateRouteKM] Coordenadas para cálculo: ${coordString}`);

    const requestHash = generateRouteHash(coordString, "osrm");
    console.log(`[internalCalculateRouteKM] Request Hash: ${requestHash}`);

    // 5. Verificar Cache
    const { data: cached } = await supabase
      .from("route_api_cache")
      .select("response_data")
      .eq("request_hash", requestHash)
      .maybeSingle();

    let routeData = cached?.response_data as unknown as OSRMRouteResponse | null;
    let usedCache = false;

    if (routeData) {
      usedCache = true;
      console.log(`[internalCalculateRouteKM] Cache encontrado para hash ${requestHash}`);
    } else {
      console.log(`[internalCalculateRouteKM] Cache não encontrado. Chamando OSRM...`);
      const osrmResult = await calculateRouteWithOSRM(coordString);
      if (!osrmResult.ok) {
        // Mapear code do OSRM para mensagem clara
        const code = osrmResult.code;
        let message = osrmResult.message;
        let errorType = "PROVIDER_ERROR";
        if (code === "NoRoute") {
          errorType = "NO_ROUTE";
          message = "O provedor não encontrou caminho entre os pontos selecionados. Verifique se algum ponto está fora de uma via roteável.";
        } else if (code === "NoSegment") {
          errorType = "NO_SEGMENT";
          message = "Um dos pontos está fora de uma via roteável. Revise a geolocalização das visitas/base antes de recalcular.";
        } else if (code === "InvalidQuery" || code === "InvalidValue") {
          errorType = "INVALID_QUERY";
          message = "Payload inválido enviado ao provedor de rota. Verifique se todas as coordenadas estão corretas.";
        }
        console.error(`[internalCalculateRouteKM] Falha OSRM rota ${routeId}: ${errorType} - ${message}`);
        return { success: false, errorType, providerCode: code, message } as any;
      }
      routeData = osrmResult.data;
      // Salvar no cache
      await supabase.from("route_api_cache").insert({
        request_hash: requestHash,
        provider: "osrm",
        response_data: routeData as any,
      });
    }

    if (!routeData || routeData.code !== "Ok") {
      console.error(`[internalCalculateRouteKM] Cache inválido para rota ${routeId}`);
      return { success: false, message: "Resposta em cache inválida. Tente novamente." } as any;
    }

    console.log(`[internalCalculateRouteKM] Distância retornada pelo OSRM: ${routeData.routes[0].distance} metros (usou cache: ${usedCache})`);

    // 6. Limpar valores antigos antes de atualizar
    console.log(`[internalCalculateRouteKM] Limpando dados antigos da rota ${routeId}...`);
    await supabase
      .from("routes")
      .update({
        calculated_distance_meters: null,
        total_km: null,
        calculated_duration_seconds: null,
        route_geometry: null,
        calculation_log: "Aguardando recálculo após ajuste manual" as any
      })
      .eq("id", routeId);


    await supabase
      .from("route_waypoints")
      .update({
        leg_calculated_distance_meters: null,
        leg_calculated_duration_seconds: null
      })
      .eq("route_id", routeId);

    // 6. Atualizar cada trecho (leg) nos waypoints
    const updatePromises = [];
    let totalDistance = 0;
    let totalDuration = 0;

    // legs[i] é o trecho do waypoint[i] para o waypoint[i+1]
    for (let i = 0; i < routeData.routes[0].legs.length; i++) {
      const leg = routeData.routes[0].legs[i];
      const nextWaypoint = waypoints[i + 1];
      
      const legDistance = Math.round(leg.distance);
      const legDuration = Math.round(leg.duration);
      
      totalDistance += leg.distance;
      totalDuration += leg.duration;

      console.log(`[internalCalculateRouteKM] Trecho ${i+1}: Original Dist=${leg.distance}, Final=${legDistance} | Original Dur=${leg.duration}, Final=${legDuration}`);

      updatePromises.push(
        supabase
          .from("route_waypoints")
          .update({
            leg_calculated_distance_meters: legDistance,
            leg_calculated_duration_seconds: legDuration
          })
          .eq("id", nextWaypoint.id)
      );
    }

    await Promise.all(updatePromises);

    const finalDistance = Math.round(totalDistance);
    const finalDuration = Math.round(totalDuration);
    
    console.log(`[internalCalculateRouteKM] Total: Original Dist=${totalDistance}, Final=${finalDistance} | Original Dur=${totalDuration}, Final=${finalDuration}`);

    // 7. Atualizar total na rota e MUDAR STATUS para SUCCESS/CALCULATED
    const { data: userData } = await supabase.auth.getUser();
    
    const { error: finalUpdateErr } = await supabase
      .from("routes")
      .update({
        calculated_distance_meters: finalDistance,
        total_km: totalDistance / 1000,
        route_geometry: routeData.routes[0].geometry,
        calculated_duration_seconds: finalDuration,
        status: 'CALCULATED' as any, // Fundamental para refletir o sucesso no frontend
        calculation_log: `Calculado com sucesso via OSRM em ${new Date().toLocaleString('pt-BR')}${usedCache ? ' (via cache)' : ''}. Distância total: ${totalDistance.toFixed(2)}m (salvo como ${finalDistance}m)` as any,
        recalculated_at: new Date().toISOString(),
        recalculated_by_id: userData.user?.id,
        recalculated_by_name: userData.user?.email,
        updated_at: new Date().toISOString()
      })
      .eq("id", routeId);

    if (finalUpdateErr) {
      console.error(`[internalCalculateRouteKM] Erro ao atualizar totais na rota ${routeId}:`, finalUpdateErr);
      throw finalUpdateErr;
    }

    console.log(`[internalCalculateRouteKM] Cálculo concluído. Distância salva: ${totalDistance / 1000} KM.`);

    return { 
      success: true, 
      totalDistanceMeters: totalDistance,
      geometry: routeData.routes[0].geometry,
      usedCache
    };
}

/**
 * Função principal para processar o cálculo de KM de uma rota (Endpoint)
 */
export const calculateRouteKM = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { routeId: string }) => data)
  .handler(async ({ data, context }) => {
    await assertCanAct(context.supabase, context.userId, "calculate_route");
    await assertCanOperateRoute(context.supabase, context.userId, data.routeId);
    return internalCalculateRouteKM(context.supabase, data.routeId);
  });

