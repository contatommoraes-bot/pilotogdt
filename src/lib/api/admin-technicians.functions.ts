import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

export type GeoState = "valid" | "pending" | "failed" | "incomplete" | null;

export type TechnicianFlags = {
  no_base_address: boolean;
  no_area: boolean;
  no_supervisor: boolean;
  area_inactive: boolean;
  supervisor_ineligible: boolean;
  coordinator_ineligible: boolean;
  login_dup: boolean;
  possible_name_duplicate: boolean;
  inactive_recent: boolean;
  no_active_assignment: boolean;
};

export type AdminTechnicianRow = {
  id: string;
  technician_name: string;
  normalized_name?: string;
  login: string | null;
  segmento: string | null;
  operational_area_id: string | null;
  active: boolean;
  registration_source?: string;
  base_address_id: string | null;
  supervisor_profile_id?: string | null;
  coordinator_profile_id?: string | null;
  notes?: string | null;
  created_at?: string;
  updated_at?: string;
  geo_state: GeoState;
  flags?: TechnicianFlags;
};

export type AdminTechniciansListResult = {
  total: number;
  limit: number;
  offset: number;
  sort: string;
  dir: string;
  can_manage: boolean;
  is_mgmt: boolean;
  rows: AdminTechnicianRow[];
};

export type PendingKey =
  | "no_base_address"
  | "geo_pending"
  | "geo_failed"
  | "geo_incomplete"
  | "geo_valid"
  | "no_area"
  | "no_supervisor"
  | "area_inactive"
  | "supervisor_ineligible"
  | "coordinator_ineligible"
  | "login_dup"
  | "possible_name_duplicate"
  | "inactive_recent"
  | "no_active_assignment";

export type AdminTechniciansFilters = {
  search?: string;
  login?: string;
  segmento?: string;
  operational_area_id?: string;
  supervisor_profile_id?: string;
  coordinator_profile_id?: string;
  active?: boolean;
  pending?: PendingKey;
};

export const listAdminTechnicians = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d?: {
      filters?: AdminTechniciansFilters;
      sort?: string;
      dir?: "asc" | "desc";
      limit?: number;
      offset?: number;
    }) => d ?? {},
  )
  .handler(async ({ data, context }) => {
    const { data: res, error } = await context.supabase.rpc("rpc_admin_technicians_list", {
      _filters: (data.filters ?? {}) as any,
      _sort: data.sort ?? "technician_name",
      _dir: data.dir ?? "asc",
      _limit: data.limit ?? 50,
      _offset: data.offset ?? 0,
    });
    if (error) throw new Error(error.message);
    return res as unknown as AdminTechniciansListResult;
  });

export const setTechnicianActive = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; active: boolean; reason: string }) => {
    if (!d.id) throw new Error("id é obrigatório.");
    if (!d.reason?.trim() || d.reason.trim().length < 3)
      throw new Error("Motivo é obrigatório (mínimo 3 caracteres).");
    return d;
  })
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_technician_set_active", {
      _id: data.id,
      _active: data.active,
      _reason: data.reason,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const setTechnicianSupervisor = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; supervisor_profile_id: string | null; reason: string }) => {
    if (!d.id) throw new Error("id é obrigatório.");
    if (!d.reason?.trim() || d.reason.trim().length < 3)
      throw new Error("Motivo é obrigatório (mínimo 3 caracteres).");
    return d;
  })
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_technician_set_supervisor", {
      _id: data.id,
      _supervisor_profile_id: data.supervisor_profile_id as any,
      _reason: data.reason,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const setTechnicianCoordinator = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; coordinator_profile_id: string | null; reason: string }) => {
    if (!d.id) throw new Error("id é obrigatório.");
    if (!d.reason?.trim() || d.reason.trim().length < 3)
      throw new Error("Motivo é obrigatório (mínimo 3 caracteres).");
    return d;
  })
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_technician_set_coordinator", {
      _id: data.id,
      _coordinator_profile_id: data.coordinator_profile_id as any,
      _reason: data.reason,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const updateTechnicianAdmin = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: {
      id: string;
      operational_area_id?: string | null;
      segmento?: string | null;
      login?: string | null;
      notes?: string | null;
      reason: string;
    }) => {
      if (!d.id) throw new Error("id é obrigatório.");
      if (!d.reason?.trim() || d.reason.trim().length < 3)
        throw new Error("Motivo é obrigatório (mínimo 3 caracteres).");
      return d;
    },
  )
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_technician_update_admin", {
      _id: data.id,
      _operational_area_id: data.operational_area_id ?? null,
      _segmento: data.segmento ?? null,
      _login: data.login ?? null,
      _notes: data.notes ?? null,
      _reason: data.reason,
    } as any);
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const setTechnicianBaseAddressAdmin = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: { id: string; address_id: string | null; reason: string }) => {
      if (!d.id) throw new Error("id é obrigatório.");
      const r = (d.reason ?? "").trim();
      if (r.length < 3 || r.length > 500)
        throw new Error("Motivo obrigatório (3 a 500 caracteres).");
      return { ...d, reason: r };
    },
  )
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc(
      "rpc_technician_set_base_address_admin",
      {
        _id: data.id,
        _address_id: data.address_id as string,
        _reason: data.reason,
      } as any,
    );
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export type TechnicianAuditEntry = {
  id: string;
  actor_user_id: string | null;
  actor_profile_id: string | null;
  action: string;
  created_at: string;
  details: any;
  actor_email: string | null;
  actor_full_name: string | null;
};

export const listTechnicianAudit = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; limit?: number; offset?: number }) => {
    if (!d.id) throw new Error("id é obrigatório.");
    return d;
  })
  .handler(async ({ data, context }): Promise<TechnicianAuditEntry[]> => {
    const { data: res, error } = await context.supabase.rpc("rpc_technician_audit", {
      _technician_id: data.id,
      _limit: data.limit ?? 50,
      _offset: data.offset ?? 0,
    } as any);
    if (error) throw new Error(error.message);
    // RPC returns { total, limit, offset, rows: [...] } — extract rows.
    const raw = res as any;
    const rows: any[] = Array.isArray(raw) ? raw : Array.isArray(raw?.rows) ? raw.rows : [];
    const profileIds = Array.from(
      new Set(rows.map((r) => r.actor_profile_id).filter(Boolean)),
    ) as string[];
    const profileMap = new Map<string, { email: string | null; full_name: string | null }>();
    if (profileIds.length > 0) {
      const { data: profs } = await context.supabase
        .from("user_profiles")
        .select("id, email, full_name")
        .in("id", profileIds);
      for (const p of (profs ?? []) as any[]) {
        profileMap.set(p.id, { email: p.email, full_name: p.full_name });
      }
    }
    return rows.map((r) => ({
      id: r.id,
      actor_user_id: r.actor_user_id ?? null,
      actor_profile_id: r.actor_profile_id ?? null,
      action: r.action,
      created_at: r.created_at,
      details: r.details,
      actor_email: r.actor_profile_id ? profileMap.get(r.actor_profile_id)?.email ?? null : null,
      actor_full_name: r.actor_profile_id
        ? profileMap.get(r.actor_profile_id)?.full_name ?? null
        : null,
    })) as TechnicianAuditEntry[];
  });

export type EligibleProfile = {
  id: string;
  full_name: string | null;
  email: string;
  role: string;
};

/** Perfis elegíveis como supervisor responsável (mesmo conjunto da RPC de gravação). */
export const listEligibleSupervisors = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase
      .from("user_profiles")
      .select("id, full_name, email, role")
      .eq("status", "active")
      .in("role", ["supervisao", "supervisor", "coordenacao", "gerencia", "admin"])
      .order("full_name");
    if (error) throw new Error(error.message);
    return (data ?? []) as EligibleProfile[];
  });

/** Perfis elegíveis como coordenador responsável. */
export const listEligibleCoordinators = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase
      .from("user_profiles")
      .select("id, full_name, email, role")
      .eq("status", "active")
      .in("role", ["coordenacao", "gerencia", "admin"])
      .order("full_name");
    if (error) throw new Error(error.message);
    return (data ?? []) as EligibleProfile[];
  });

export type TechnicianAccessProfile = {
  id: string;
  full_name: string | null;
  email: string | null;
  role: string;
  status: string;
  assigned_at?: string;
};

export type TechnicianAccessInfo = {
  responsible: Omit<TechnicianAccessProfile, "assigned_at"> | null;
  coordinator: Omit<TechnicianAccessProfile, "assigned_at"> | null;
  access: TechnicianAccessProfile[];
};

/**
 * Retorna o supervisor responsável oficial (0..1) e a lista de supervisores
 * com acesso (relação muitos-para-muitos vinda de Gestão de Equipes).
 */
export const getTechnicianAccessInfo = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string }) => {
    if (!d.id) throw new Error("id é obrigatório.");
    return d;
  })
  .handler(async ({ data, context }): Promise<TechnicianAccessInfo> => {
    const { data: res, error } = await context.supabase.rpc(
      "rpc_technician_access_info",
      { _technician_id: data.id } as any,
    );
    if (error) throw new Error(error.message);
    const raw = res as any;
    return {
      responsible: raw?.responsible ?? null,
      coordinator: raw?.coordinator ?? null,
      access: Array.isArray(raw?.access) ? raw.access : [],
    };
  });

