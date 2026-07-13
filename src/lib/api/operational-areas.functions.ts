import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

export interface OperationalAreaRow {
  id: string;
  name: string;
  city: string;
  state: string;
  lat_min: number;
  lat_max: number;
  lng_min: number;
  lng_max: number;
  active: boolean;
  created_at: string;
  updated_at: string;
}

export interface OperationalAreaAuditEntry {
  id: string;
  actor_user_id: string | null;
  action: string;
  created_at: string;
  details: Record<string, unknown>;
  actor_email?: string | null;
  actor_full_name?: string | null;
}

export type CoordinateTestResult =
  | { status: "inside"; area: OperationalAreaRow }
  | { status: "outside"; area: OperationalAreaRow }
  | { status: "no_area" };

/** List with optional filters (visible to any active profile via RLS). */
export const listOperationalAreas = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d?: { city?: string; state?: string; status?: "all" | "active" | "inactive"; q?: string }) =>
      d ?? {},
  )
  .handler(async ({ data, context }) => {
    let q = context.supabase.from("operational_areas").select("*");
    if (data.city && data.city.trim()) q = q.ilike("city", `%${data.city.trim()}%`);
    if (data.state && data.state.trim()) q = q.ilike("state", `%${data.state.trim()}%`);
    if (data.status === "active") q = q.eq("active", true);
    else if (data.status === "inactive") q = q.eq("active", false);
    if (data.q && data.q.trim()) q = q.ilike("name", `%${data.q.trim()}%`);
    const { data: rows, error } = await q.order("state").order("city");
    if (error) throw new Error(error.message);
    return (rows ?? []) as OperationalAreaRow[];
  });

export const getOperationalArea = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string }) => d)
  .handler(async ({ data, context }) => {
    const { data: row, error } = await context.supabase
      .from("operational_areas")
      .select("*")
      .eq("id", data.id)
      .maybeSingle();
    if (error) throw new Error(error.message);
    return row as OperationalAreaRow | null;
  });

export const createOperationalArea = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: {
      name: string;
      city: string;
      state: string;
      lat_min: number;
      lat_max: number;
      lng_min: number;
      lng_max: number;
      reason: string;
    }) => {
      if (!d.name?.trim()) throw new Error("Nome é obrigatório.");
      if (!d.city?.trim()) throw new Error("Cidade é obrigatória.");
      if (!d.state?.trim()) throw new Error("UF é obrigatória.");
      if (!d.reason?.trim()) throw new Error("Motivo é obrigatório.");
      if (d.lat_min >= d.lat_max) throw new Error("lat_min deve ser menor que lat_max.");
      if (d.lng_min >= d.lng_max) throw new Error("lng_min deve ser menor que lng_max.");
      return d;
    },
  )
  .handler(async ({ data, context }) => {
    const { data: id, error } = await context.supabase.rpc("rpc_operational_area_create", {
      _name: data.name,
      _city: data.city,
      _state: data.state,
      _lat_min: data.lat_min,
      _lat_max: data.lat_max,
      _lng_min: data.lng_min,
      _lng_max: data.lng_max,
      _reason: data.reason,
    });
    if (error) throw new Error(error.message);
    return { id: id as string };
  });

export const updateOperationalArea = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: {
      id: string;
      name: string;
      city: string;
      state: string;
      lat_min: number;
      lat_max: number;
      lng_min: number;
      lng_max: number;
      reason?: string;
    }) => {
      if (!d.id) throw new Error("id é obrigatório.");
      if (d.lat_min >= d.lat_max) throw new Error("lat_min deve ser menor que lat_max.");
      if (d.lng_min >= d.lng_max) throw new Error("lng_min deve ser menor que lng_max.");
      return d;
    },
  )
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_operational_area_update", {
      _id: data.id,
      _name: data.name,
      _city: data.city,
      _state: data.state,
      _lat_min: data.lat_min,
      _lat_max: data.lat_max,
      _lng_min: data.lng_min,
      _lng_max: data.lng_max,
      _reason: data.reason ?? null,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const setOperationalAreaActive = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: { id: string; active: boolean; reason: string; force?: boolean }) => {
      if (!d.id) throw new Error("id é obrigatório.");
      if (!d.reason?.trim()) throw new Error("Motivo é obrigatório.");
      return d;
    },
  )
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_operational_area_set_active", {
      _id: data.id,
      _active: data.active,
      _reason: data.reason,
      _force: data.force ?? false,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const testCoordinate = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { city: string; state: string; lat: number; lng: number }) => {
    if (!d.city?.trim() || !d.state?.trim()) throw new Error("Cidade e UF são obrigatórias.");
    if (Number.isNaN(d.lat) || Number.isNaN(d.lng)) throw new Error("Coordenada inválida.");
    return d;
  })
  .handler(async ({ data, context }): Promise<CoordinateTestResult> => {
    const { data: area, error } = await context.supabase
      .from("operational_areas")
      .select("*")
      .eq("active", true)
      .ilike("city", data.city.trim())
      .ilike("state", data.state.trim())
      .maybeSingle();
    if (error) throw new Error(error.message);
    if (!area) return { status: "no_area" };
    const inside =
      data.lat >= area.lat_min &&
      data.lat <= area.lat_max &&
      data.lng >= area.lng_min &&
      data.lng <= area.lng_max;
    return { status: inside ? "inside" : "outside", area: area as OperationalAreaRow };
  });

export const listOperationalAreaAudit = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; limit?: number }) => d)
  .handler(async ({ data, context }) => {
    const { data: rows, error } = await context.supabase
      .from("user_audit_log")
      .select("id, actor_user_id, action, created_at, details, actor_profile_id")
      .eq("target_operational_area_id", data.id)
      .order("created_at", { ascending: false })
      .limit(data.limit ?? 50);
    if (error) throw new Error(error.message);

    // Enrich with actor identity
    const actorIds = Array.from(
      new Set((rows ?? []).map((r: any) => r.actor_profile_id).filter(Boolean)),
    );
    const emails: Record<string, { email: string | null; full_name: string | null }> = {};
    if (actorIds.length > 0) {
      const { data: profiles } = await context.supabase
        .from("user_profiles")
        .select("id, email, full_name")
        .in("id", actorIds as string[]);
      for (const p of profiles ?? []) {
        emails[(p as any).id] = {
          email: (p as any).email ?? null,
          full_name: (p as any).full_name ?? null,
        };
      }
    }

    return (rows ?? []).map((r: any) => ({
      id: r.id,
      actor_user_id: r.actor_user_id,
      action: r.action,
      created_at: r.created_at,
      details: r.details ?? {},
      actor_email: r.actor_profile_id ? (emails[r.actor_profile_id]?.email ?? null) : null,
      actor_full_name: r.actor_profile_id
        ? (emails[r.actor_profile_id]?.full_name ?? null)
        : null,
    })) as OperationalAreaAuditEntry[];
  });
