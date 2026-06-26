import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { getVisibleTechnicianIds } from "./_authz";


export type ConsolidatedFilters = {
  startDate: string;
  endDate: string;
  technicianId?: string;
  routeStatus?: string;
};

export type DayDetail = {
  route_id: string;
  route_date: string;
  status: string;
  km: number;
  km_source: "approved" | "calculated" | "none";
  total_visits: number;
  total_visits_found: number;
  has_geocoding_failures: boolean;
  has_geocoding_warnings: boolean;
};

export type TechnicianSummary = {
  technician_id: string;
  technician_name: string;
  days_with_route: number;
  total_km: number;
  approved_km: number;
  pending_km: number;
  avg_km_per_day: number;
  total_visits: number;
  total_visits_found: number;
  avg_km_per_visit: number;
  routes_total: number;
  routes_locked: number;
  routes_pending: number;
  routes_geo_failures: number;
  days: DayDetail[];
};

export type ConsolidatedReport = {
  filters: ConsolidatedFilters;
  totals: {
    total_km: number;
    approved_km: number;
    pending_km: number;
    technicians: number;
    routes_total: number;
    routes_locked: number;
    routes_pending: number;
    routes_geo_failures: number;
    visits_total: number;
    avg_km_per_route: number;
    avg_km_per_technician: number;
  };
  byTechnician: TechnicianSummary[];
};

function effectiveKm(row: any): { km: number; source: DayDetail["km_source"] } {
  const approved = row.approved_distance_meters != null ? Number(row.approved_distance_meters) : null;
  const calc = row.calculated_distance_meters != null ? Number(row.calculated_distance_meters) : null;
  if (row.status === "LOCKED" && approved != null) return { km: approved / 1000, source: "approved" };
  if (calc != null) return { km: calc / 1000, source: "calculated" };
  if (approved != null) return { km: approved / 1000, source: "approved" };
  return { km: 0, source: "none" };
}

export const getConsolidatedRoutes = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: ConsolidatedFilters) => data)
  .handler(async ({ data, context }): Promise<ConsolidatedReport> => {
    const { supabase, userId } = context;

    const visible = await getVisibleTechnicianIds(supabase, userId);

    let q = supabase
      .from("routes")
      .select(`
        id, technician_id, route_date, status,
        total_km, calculated_distance_meters, approved_distance_meters,
        total_operational_visits, total_visits_found,
        has_geocoding_failures, has_geocoding_warnings,
        technicians ( id, technician_name )
      `)
      .gte("route_date", data.startDate)
      .lte("route_date", data.endDate)
      .order("route_date", { ascending: true });

    if (data.technicianId) {
      if (visible && !visible.has(data.technicianId)) {
        return {
          filters: data,
          totals: {
            total_km: 0, approved_km: 0, pending_km: 0,
            technicians: 0, routes_total: 0, routes_locked: 0,
            routes_pending: 0, routes_geo_failures: 0, visits_total: 0,
            avg_km_per_route: 0, avg_km_per_technician: 0,
          },
          byTechnician: [],
        };
      }
      q = q.eq("technician_id", data.technicianId);
    } else if (visible) {
      const ids = Array.from(visible);
      if (ids.length === 0) {
        return {
          filters: data,
          totals: {
            total_km: 0, approved_km: 0, pending_km: 0,
            technicians: 0, routes_total: 0, routes_locked: 0,
            routes_pending: 0, routes_geo_failures: 0, visits_total: 0,
            avg_km_per_route: 0, avg_km_per_technician: 0,
          },
          byTechnician: [],
        };
      }
      q = q.in("technician_id", ids);
    }

    if (data.routeStatus) q = q.eq("status", data.routeStatus as any);


    const { data: rows, error } = await q;
    if (error) throw error;

    // Fallback: count visits from route_waypoints (active VISIT waypoints)
    // when routes.total_visits_found is null/0 but waypoints exist.
    const routeIds = (rows || []).map((r: any) => r.id);
    const wpCountByRoute = new Map<string, number>();
    if (routeIds.length > 0) {
      const { data: wps, error: wpErr } = await supabase
        .from("route_waypoints")
        .select("route_id, operational_visit_id, is_excluded")
        .in("route_id", routeIds)
        .eq("is_excluded", false)
        .not("operational_visit_id", "is", null);
      if (wpErr) throw wpErr;
      for (const w of wps || []) {
        wpCountByRoute.set(w.route_id, (wpCountByRoute.get(w.route_id) || 0) + 1);
      }
    }

    const byTech = new Map<string, TechnicianSummary>();
    let totalKm = 0;
    let approvedKm = 0;
    let pendingKm = 0;
    let visitsTotal = 0;
    let routesLocked = 0;
    let routesPending = 0;
    let routesGeoFail = 0;

    for (const r of rows || []) {
      const techId = r.technician_id;
      const techName = (r as any).technicians?.technician_name ?? "—";
      const { km, source } = effectiveKm(r);
      const isLocked = r.status === "LOCKED";
      const isPending = (r.status as string) === "PENDING" || r.status === "DRAFT" || r.status === "READY_FOR_CALCULATION";

      let entry = byTech.get(techId);
      if (!entry) {
        entry = {
          technician_id: techId,
          technician_name: techName,
          days_with_route: 0,
          total_km: 0,
          approved_km: 0,
          pending_km: 0,
          avg_km_per_day: 0,
          total_visits: 0,
          total_visits_found: 0,
          avg_km_per_visit: 0,
          routes_total: 0,
          routes_locked: 0,
          routes_pending: 0,
          routes_geo_failures: 0,
          days: [],
        };
        byTech.set(techId, entry);
      }

      const dbFound = Number(r.total_visits_found || 0);
      const dbTotal = Number(r.total_operational_visits || 0);
      const wpCount = wpCountByRoute.get(r.id) || 0;
      // Fallback: when total_visits_found is null/0, use active waypoint count
      const visitsFound = dbFound > 0 ? dbFound : wpCount;
      // Total visits: prefer DB value; if 0 but waypoints exist, use waypoint count
      const visitsTotalRow = dbTotal > 0 ? dbTotal : wpCount;

      entry.days.push({
        route_id: r.id,
        route_date: r.route_date,
        status: r.status,
        km,
        km_source: source,
        total_visits: visitsTotalRow,
        total_visits_found: visitsFound,
        has_geocoding_failures: !!r.has_geocoding_failures,
        has_geocoding_warnings: !!r.has_geocoding_warnings,
      });

      entry.routes_total += 1;
      entry.days_with_route += 1;
      entry.total_km += km;
      entry.total_visits += visitsTotalRow;
      entry.total_visits_found += visitsFound;
      if (isLocked) {
        entry.routes_locked += 1;
        entry.approved_km += km;
        approvedKm += km;
        routesLocked += 1;
      } else {
        entry.pending_km += km;
        pendingKm += km;
      }
      if (isPending) { entry.routes_pending += 1; routesPending += 1; }
      if (r.has_geocoding_failures) { entry.routes_geo_failures += 1; routesGeoFail += 1; }

      totalKm += km;
      visitsTotal += visitsTotalRow;
    }

    const list = Array.from(byTech.values()).map((t) => {
      t.avg_km_per_day = t.days_with_route ? t.total_km / t.days_with_route : 0;
      t.avg_km_per_visit = t.total_visits ? t.total_km / t.total_visits : 0;
      t.days.sort((a, b) => a.route_date.localeCompare(b.route_date));
      return t;
    });
    list.sort((a, b) => b.total_km - a.total_km);

    const routesCount = (rows || []).length;

    return {
      filters: data,
      totals: {
        total_km: totalKm,
        approved_km: approvedKm,
        pending_km: pendingKm,
        technicians: byTech.size,
        routes_total: routesCount,
        routes_locked: routesLocked,
        routes_pending: routesPending,
        routes_geo_failures: routesGeoFail,
        visits_total: visitsTotal,
        avg_km_per_route: routesCount ? totalKm / routesCount : 0,
        avg_km_per_technician: byTech.size ? totalKm / byTech.size : 0,
      },
      byTechnician: list,
    };
  });

export const listTechniciansLite = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const visible = await getVisibleTechnicianIds(context.supabase, context.userId);
    let q = context.supabase
      .from("technicians")
      .select("id, technician_name")
      .order("technician_name");
    if (visible) {
      const ids = Array.from(visible);
      if (ids.length === 0) return [];
      q = q.in("id", ids);
    }
    const { data, error } = await q;
    if (error) throw error;
    return data || [];
  });

