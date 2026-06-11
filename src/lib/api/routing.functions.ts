import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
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
export async function calculateRouteWithOSRM(coordinates: string): Promise<OSRMRouteResponse | null> {
  try {
    // coordinates format: "lng,lat;lng,lat;lng,lat"
    const url = `http://router.project-osrm.org/route/v1/driving/${coordinates}?overview=full&geometries=polyline&steps=true`;
    
    const response = await fetch(url);
    if (!response.ok) {
      console.error(`Erro OSRM: ${response.status}`);
      return null;
    }

    const data: OSRMRouteResponse = await response.json();
    return data;
  } catch (error) {
    console.error("Falha no cálculo OSRM:", error);
    return null;
  }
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
    // 1. Verificar se a rota está LOCKED
    const { data: route, error: routeErr } = await supabase
      .from("routes")
      .select("id, status")
      .eq("id", routeId)
      .single();

    if (routeErr || !route) throw new Error("Rota não encontrada");
    if (route.status === 'LOCKED') return { success: false, message: "Rota está bloqueada para alterações." };

    // 2. Buscar waypoints ordenados que não estão excluídos
    const { data: waypoints, error: wpErr } = await supabase
      .from("route_waypoints")
      .select(`
        id, 
        sequence_number,
        snapshot_latitude,
        snapshot_longitude
      `)
      .eq("route_id", routeId)
      .eq("is_excluded", false)
      .order("sequence_number", { ascending: true });

    if (wpErr || !waypoints || waypoints.length < 2) {
      return { success: false, message: "Waypoints insuficientes para cálculo." };
    }

    // 3. Montar string de coordenadas para o OSRM
    const coordString = waypoints
      .map((wp: any) => `${wp.snapshot_longitude},${wp.snapshot_latitude}`)
      .join(";");

    const requestHash = generateRouteHash(coordString, "osrm");

    // 4. Verificar Cache
    const { data: cached } = await supabase
      .from("route_api_cache")
      .select("response_data")
      .eq("request_hash", requestHash)
      .maybeSingle();

    let routeData = cached?.response_data as unknown as OSRMRouteResponse | null;

    if (!routeData) {
      routeData = await calculateRouteWithOSRM(coordString);
      if (routeData && routeData.code === "Ok") {
        // Salvar no cache
        await supabase.from("route_api_cache").insert({
          request_hash: requestHash,
          provider: "osrm",
          response_data: routeData as any
        });
      }
    }

    if (!routeData || routeData.code !== "Ok") {
      return { success: false, message: "Falha ao obter dados de rota do provedor." };
    }

    // 5. Limpar valores antigos antes de atualizar (Ponto 8 do requisito)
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

    for (let i = 0; i < routeData.routes[0].legs.length; i++) {
      const leg = routeData.routes[0].legs[i];
      const nextWaypoint = waypoints[i + 1];
      
      totalDistance += leg.distance;

      updatePromises.push(
        supabase
          .from("route_waypoints")
          .update({
            leg_calculated_distance_meters: leg.distance,
            leg_calculated_duration_seconds: leg.duration
          })
          .eq("id", nextWaypoint.id)
      );
    }

    await Promise.all(updatePromises);

    // 7. Atualizar total na rota
    const { error: finalUpdateErr } = await supabase
      .from("routes")
      .update({
        calculated_distance_meters: totalDistance,
        total_km: totalDistance / 1000,
        route_geometry: routeData.routes[0].geometry,
        calculated_duration_seconds: routeData.routes[0].duration
      })
      .eq("id", routeId);

    if (finalUpdateErr) throw finalUpdateErr;

    return { 
      success: true, 
      totalDistanceMeters: totalDistance,
      geometry: routeData.routes[0].geometry
    };
}

/**
 * Função principal para processar o cálculo de KM de uma rota (Endpoint)
 */
export const calculateRouteKM = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { routeId: string }) => data)
  .handler(async ({ data, context }) => {
    return internalCalculateRouteKM(context.supabase, data.routeId);
  });
