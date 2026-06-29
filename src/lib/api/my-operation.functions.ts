import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { getVisibleTechnicianIds } from "./_authz";

export type DayStatus =
  | "NO_DATA"
  | "PENDING"
  | "CALCULATED"
  | "APPROVED"
  | "PARTIAL";

export interface DayAggregate {
  date: string; // YYYY-MM-DD
  status: DayStatus;
  techs_with_movement: number;
  routes_total: number;
  routes_locked: number;
  routes_calculated: number;
  routes_draft: number;
  pending_techs: number;
  visits_total: number;
}

export interface MonthOverview {
  month: string; // YYYY-MM
  total_visible_technicians: number;
  days: Record<string, DayAggregate>;
}

function monthBounds(month: string): { start: string; end: string } {
  // month: YYYY-MM
  const [y, m] = month.split("-").map(Number);
  const startD = new Date(Date.UTC(y, m - 1, 1));
  const endD = new Date(Date.UTC(y, m, 0)); // last day
  const fmt = (d: Date) =>
    `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}-${String(
      d.getUTCDate(),
    ).padStart(2, "0")}`;
  return { start: fmt(startD), end: fmt(endD) };
}

/**
 * Visão mensal agregada por dia para a aba "Minha Operação".
 * Respeita o escopo de técnicos do usuário (admin/gerência veem tudo).
 */
export const getOperationMonthOverview = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { month: string }) => {
    if (!/^\d{4}-\d{2}$/.test(d?.month || "")) throw new Error("month inválido (YYYY-MM)");
    return d;
  })
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    const visible = await getVisibleTechnicianIds(supabase, userId);

    // Lista de técnicos visíveis (para contagem e validação de base).
    let techQuery = supabase
      .from("technicians")
      .select(
        `id, base_address_id,
         addresses!technicians_base_address_id_fkey ( latitude, longitude, geocoding_status )`,
      );
    if (visible) {
      const ids = Array.from(visible);
      if (ids.length === 0) {
        return {
          month: data.month,
          total_visible_technicians: 0,
          days: {},
        } as MonthOverview;
      }
      techQuery = techQuery.in("id", ids);
    }
    const { data: techs, error: techErr } = await techQuery;
    if (techErr) throw new Error(techErr.message);

    const baseStatusByTech = new Map<string, "OK" | "NO_BASE" | "NO_GEO">();
    (techs || []).forEach((t: any) => {
      const a = Array.isArray(t.addresses) ? t.addresses[0] : t.addresses;
      const hasBase = !!t.base_address_id;
      const hasGeo = !!(a && a.latitude != null && a.longitude != null);
      const okStatus = a && ["completed", "manual"].includes(a.geocoding_status || "");
      let s: "OK" | "NO_BASE" | "NO_GEO" = "NO_BASE";
      if (hasBase && hasGeo && okStatus) s = "OK";
      else if (hasBase && !hasGeo) s = "NO_GEO";
      baseStatusByTech.set(t.id, s);
    });

    const { start, end } = monthBounds(data.month);
    const techIds = Array.from(baseStatusByTech.keys());

    // Rotas do mês no escopo.
    let routesQuery = supabase
      .from("routes")
      .select("id, technician_id, route_date, status, total_km")
      .gte("route_date", start)
      .lte("route_date", end);
    if (visible) routesQuery = routesQuery.in("technician_id", techIds);
    const { data: routes, error: routesErr } = await routesQuery;
    if (routesErr) throw new Error(routesErr.message);

    // Visitas do mês no escopo (apenas o suficiente para contagem + GEO pendente).
    let visitsQuery = supabase
      .from("operational_visits")
      .select(
        `id, technician_id, registration_date, snapshot_latitude, snapshot_longitude,
         addresses ( latitude, longitude, geocoding_status )`,
      )
      .gte("registration_date", start)
      .lte("registration_date", end);
    if (visible) visitsQuery = visitsQuery.in("technician_id", techIds);
    const { data: visits, error: visitsErr } = await visitsQuery;
    if (visitsErr) throw new Error(visitsErr.message);

    type DayBucket = {
      visits: number;
      techsWithVisits: Set<string>;
      techsWithVisitGeoPending: Set<string>;
      routesByStatus: Record<string, number>;
      techsWithRoute: Set<string>;
    };
    const buckets = new Map<string, DayBucket>();
    const ensure = (date: string): DayBucket => {
      let b = buckets.get(date);
      if (!b) {
        b = {
          visits: 0,
          techsWithVisits: new Set(),
          techsWithVisitGeoPending: new Set(),
          routesByStatus: {},
          techsWithRoute: new Set(),
        };
        buckets.set(date, b);
      }
      return b;
    };

    (visits || []).forEach((v: any) => {
      const date = v.registration_date as string;
      const b = ensure(date);
      b.visits += 1;
      b.techsWithVisits.add(v.technician_id);
      const a = Array.isArray(v.addresses) ? v.addresses[0] : v.addresses;
      const hasSnap = v.snapshot_latitude != null && v.snapshot_longitude != null;
      const hasGeo = a && a.latitude != null && a.longitude != null && ["completed", "manual"].includes(a.geocoding_status || "");
      if (!hasSnap && !hasGeo) b.techsWithVisitGeoPending.add(v.technician_id);
    });

    (routes || []).forEach((r: any) => {
      const b = ensure(r.route_date);
      b.routesByStatus[r.status] = (b.routesByStatus[r.status] || 0) + 1;
      b.techsWithRoute.add(r.technician_id);
    });

    const days: Record<string, DayAggregate> = {};
    for (const [date, b] of buckets) {
      const techsActive = new Set<string>([...b.techsWithVisits, ...b.techsWithRoute]);
      const pendingTechs = new Set<string>();
      // pendentes: visita sem GEO, ou sem base, ou com visitas mas sem rota
      techsActive.forEach((tid) => {
        if (baseStatusByTech.get(tid) !== "OK") pendingTechs.add(tid);
        if (b.techsWithVisitGeoPending.has(tid)) pendingTechs.add(tid);
        if (b.techsWithVisits.has(tid) && !b.techsWithRoute.has(tid)) pendingTechs.add(tid);
      });

      const locked = b.routesByStatus["LOCKED"] || 0;
      const calculated = b.routesByStatus["CALCULATED"] || 0;
      const draft = (b.routesByStatus["DRAFT"] || 0) + (b.routesByStatus["READY_FOR_CALCULATION"] || 0);
      const total = locked + calculated + draft;

      let status: DayStatus;
      if (techsActive.size === 0) status = "NO_DATA";
      else {
        const hasPending = pendingTechs.size > 0;
        if (total === 0) status = "PENDING";
        else if (locked === total && !hasPending) status = "APPROVED";
        else if (calculated > 0 && locked === 0 && !hasPending) status = "CALCULATED";
        else if (locked > 0 && (calculated > 0 || draft > 0 || hasPending)) status = "PARTIAL";
        else if (hasPending) status = "PARTIAL";
        else status = "CALCULATED";
      }

      days[date] = {
        date,
        status,
        techs_with_movement: techsActive.size,
        routes_total: total,
        routes_locked: locked,
        routes_calculated: calculated,
        routes_draft: draft,
        pending_techs: pendingTechs.size,
        visits_total: b.visits,
      };
    }

    return {
      month: data.month,
      total_visible_technicians: techIds.length,
      days,
    } as MonthOverview;
  });
