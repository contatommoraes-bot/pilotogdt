import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

export interface ServiceGroupRow {
  id: string;
  tipo_os: string;
  grupo_os: string;
  segmento: string | null;
  active: boolean;
  notes: string | null;
  created_at: string;
  updated_at: string;
}

export interface ServiceGroupAuditEntry {
  id: string;
  actor_user_id: string | null;
  action: string;
  created_at: string;
  details: any;
  actor_email: string | null;
  actor_full_name: string | null;
}

export interface ServiceGroupsFilters {
  q?: string;
  grupo?: string;
  segmento?: string;
  status?: "all" | "active" | "inactive";
  only_unmapped?: boolean; // sem grupo (não usado no list; usar listUnmappedTipoOs)
}

export const canManageServiceGroups = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc("can_perform_action", {
      _action: "manage_service_groups",
      _uid: context.userId,
    });
    if (error) throw new Error(error.message);
    return { allowed: Boolean(data) };
  });

export const listServiceGroups = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d?: ServiceGroupsFilters) => d ?? {})
  .handler(async ({ data, context }) => {
    let q = context.supabase.from("service_groups").select("*");
    if (data.q?.trim()) {
      const term = `%${data.q.trim()}%`;
      q = q.or(`tipo_os.ilike.${term},grupo_os.ilike.${term},notes.ilike.${term}`);
    }
    if (data.grupo?.trim()) q = q.eq("grupo_os", data.grupo.trim());
    if (data.segmento?.trim()) q = q.eq("segmento", data.segmento.trim());
    if (data.status === "active") q = q.eq("active", true);
    else if (data.status === "inactive") q = q.eq("active", false);
    const { data: rows, error } = await q.order("tipo_os");
    if (error) throw new Error(error.message);
    return (rows ?? []) as ServiceGroupRow[];
  });

export const listServiceGroupOptions = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase
      .from("service_groups")
      .select("grupo_os, segmento")
      .order("grupo_os");
    if (error) throw new Error(error.message);
    const grupos = Array.from(new Set((data ?? []).map((r: any) => r.grupo_os).filter(Boolean))).sort();
    const segmentos = Array.from(new Set((data ?? []).map((r: any) => r.segmento).filter(Boolean))).sort();
    return { grupos: grupos as string[], segmentos: segmentos as string[] };
  });

export const createServiceGroup = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: {
      tipo_os: string;
      grupo_os: string;
      segmento?: string;
      notes?: string;
      reason: string;
    }) => {
      if (!d.tipo_os?.trim()) throw new Error("Tipo OS é obrigatório.");
      if (!d.grupo_os?.trim()) throw new Error("Grupo OS é obrigatório.");
      if (!d.reason?.trim()) throw new Error("Motivo é obrigatório.");
      return d;
    },
  )
  .handler(async ({ data, context }) => {
    const { data: id, error } = await context.supabase.rpc("rpc_service_group_create", {
      _tipo_os: data.tipo_os,
      _grupo_os: data.grupo_os,
      _segmento: data.segmento ?? "",
      _notes: data.notes ?? "",
      _reason: data.reason,
    });
    if (error) throw new Error(error.message);
    return { id: id as string };
  });

export const updateServiceGroup = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: {
      id: string;
      grupo_os: string;
      segmento?: string;
      notes?: string;
      reason?: string;
    }) => {
      if (!d.id) throw new Error("id é obrigatório.");
      if (!d.grupo_os?.trim()) throw new Error("Grupo OS é obrigatório.");
      return d;
    },
  )
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_service_group_update", {
      _id: data.id,
      _grupo_os: data.grupo_os,
      _segmento: data.segmento ?? "",
      _notes: data.notes ?? "",
      _reason: data.reason ?? "",
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const updateServiceGroupTipoOs = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; tipo_os: string; reason: string }) => {
    if (!d.id) throw new Error("id é obrigatório.");
    if (!d.tipo_os?.trim()) throw new Error("Tipo OS é obrigatório.");
    if (!d.reason?.trim()) throw new Error("Motivo é obrigatório.");
    return d;
  })
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_service_group_update_tipo_os", {
      _id: data.id,
      _tipo_os: data.tipo_os,
      _reason: data.reason,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const setServiceGroupActive = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; active: boolean; reason: string }) => {
    if (!d.id) throw new Error("id é obrigatório.");
    if (!d.reason?.trim()) throw new Error("Motivo é obrigatório.");
    return d;
  })
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_service_group_set_active", {
      _id: data.id,
      _active: data.active,
      _reason: data.reason,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const listServiceGroupAudit = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; limit?: number }) => d)
  .handler(async ({ data, context }) => {
    const { data: rows, error } = await context.supabase
      .from("user_audit_log")
      .select("id, actor_user_id, action, created_at, details, actor_profile_id")
      .eq("target_service_group_id", data.id)
      .order("created_at", { ascending: false })
      .limit(data.limit ?? 100);
    if (error) throw new Error(error.message);

    const actorIds = Array.from(
      new Set((rows ?? []).map((r: any) => r.actor_profile_id).filter(Boolean)),
    );
    const info: Record<string, { email: string | null; full_name: string | null }> = {};
    if (actorIds.length > 0) {
      const { data: profiles } = await context.supabase
        .from("user_profiles")
        .select("id, email, full_name")
        .in("id", actorIds as string[]);
      for (const p of profiles ?? []) {
        info[(p as any).id] = {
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
      actor_email: r.actor_profile_id ? (info[r.actor_profile_id]?.email ?? null) : null,
      actor_full_name: r.actor_profile_id
        ? (info[r.actor_profile_id]?.full_name ?? null)
        : null,
    })) as ServiceGroupAuditEntry[];
  });

/**
 * Tipos OS distintos observados em raw_attendances.tipo_os_raw.
 * Não bloqueia importação; apenas alimenta o painel Admin.
 */
export const listDistinctTipoOs = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    // Buscamos até 5000 registros distintos via seleção ampla e agrupamos no cliente.
    // Como a coluna é indexada com predicado, o custo é baixo.
    const { data, error } = await context.supabase
      .from("raw_attendances")
      .select("tipo_os_raw")
      .not("tipo_os_raw", "is", null)
      .limit(50000);
    if (error) throw new Error(error.message);
    const counts = new Map<string, number>();
    for (const r of data ?? []) {
      const t = (r as any).tipo_os_raw as string | null;
      if (!t) continue;
      counts.set(t, (counts.get(t) ?? 0) + 1);
    }
    return Array.from(counts.entries())
      .map(([tipo_os, occurrences]) => ({ tipo_os, occurrences }))
      .sort((a, b) => b.occurrences - a.occurrences);
  });

/**
 * Tipos OS observados em raw_attendances.tipo_os_raw que não possuem
 * de/para ativo em service_groups. Não bloqueia importação.
 */
export const listUnmappedTipoOs = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const [distinctRes, mappedRes] = await Promise.all([
      context.supabase
        .from("raw_attendances")
        .select("tipo_os_raw")
        .not("tipo_os_raw", "is", null)
        .limit(50000),
      context.supabase
        .from("service_groups")
        .select("tipo_os, active")
        .eq("active", true),
    ]);
    if (distinctRes.error) throw new Error(distinctRes.error.message);
    if (mappedRes.error) throw new Error(mappedRes.error.message);
    const mapped = new Set((mappedRes.data ?? []).map((r: any) => r.tipo_os));
    const counts = new Map<string, number>();
    for (const r of distinctRes.data ?? []) {
      const t = (r as any).tipo_os_raw as string | null;
      if (!t) continue;
      if (mapped.has(t)) continue;
      counts.set(t, (counts.get(t) ?? 0) + 1);
    }
    return Array.from(counts.entries())
      .map(([tipo_os, occurrences]) => ({ tipo_os, occurrences }))
      .sort((a, b) => b.occurrences - a.occurrences);
  });
