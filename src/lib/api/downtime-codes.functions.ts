import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

export type DowntimeClassification = "productive" | "unproductive" | "unclassified";

export interface DowntimeCodeRow {
  id: string;
  code: string;
  description: string;
  classification: DowntimeClassification;
  requires_cop_validation: boolean;
  is_expurgo: boolean;
  active: boolean;
  notes: string | null;
  created_at: string;
  updated_at: string;
}

export interface DowntimeCodeAuditEntry {
  id: string;
  actor_user_id: string | null;
  action: string;
  created_at: string;
  details: any;
  actor_email: string | null;
  actor_full_name: string | null;
}

export interface DowntimeCodesFilters {
  q?: string;
  code?: string;
  classification?: "all" | DowntimeClassification;
  requires_cop?: "all" | "yes" | "no";
  is_expurgo?: "all" | "yes" | "no";
  status?: "all" | "active" | "inactive";
  only_unclassified?: boolean;
}

export const canManageDowntimeCodes = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc("can_perform_action", {
      _action: "manage_downtime_codes",
      _uid: context.userId,
    });
    if (error) throw new Error(error.message);
    return { allowed: Boolean(data) };
  });

export const listDowntimeCodes = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d?: DowntimeCodesFilters) => d ?? {})
  .handler(async ({ data, context }) => {
    let q = context.supabase.from("downtime_codes").select("*");
    if (data.q?.trim()) q = q.ilike("description", `%${data.q.trim()}%`);
    if (data.code?.trim()) q = q.ilike("code", `%${data.code.trim()}%`);
    if (data.classification && data.classification !== "all")
      q = q.eq("classification", data.classification);
    if (data.only_unclassified) q = q.eq("classification", "unclassified");
    if (data.requires_cop === "yes") q = q.eq("requires_cop_validation", true);
    else if (data.requires_cop === "no") q = q.eq("requires_cop_validation", false);
    if (data.is_expurgo === "yes") q = q.eq("is_expurgo", true);
    else if (data.is_expurgo === "no") q = q.eq("is_expurgo", false);
    if (data.status === "active") q = q.eq("active", true);
    else if (data.status === "inactive") q = q.eq("active", false);
    const { data: rows, error } = await q.order("code");
    if (error) throw new Error(error.message);
    return (rows ?? []) as DowntimeCodeRow[];
  });

export const createDowntimeCode = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: {
      code: string;
      description: string;
      classification: DowntimeClassification;
      requires_cop: boolean;
      is_expurgo: boolean;
      notes?: string;
      reason: string;
    }) => {
      if (!d.code?.trim()) throw new Error("Código é obrigatório.");
      if (!/^[0-9]+$/.test(d.code.trim())) throw new Error("Código deve ser numérico.");
      if (!d.description?.trim()) throw new Error("Descrição é obrigatória.");
      if (!d.reason?.trim()) throw new Error("Motivo é obrigatório.");
      return d;
    },
  )
  .handler(async ({ data, context }) => {
    const { data: id, error } = await context.supabase.rpc("rpc_downtime_code_create", {
      _code: data.code.trim(),
      _description: data.description,
      _classification: data.classification,
      _requires_cop: data.requires_cop,
      _is_expurgo: data.is_expurgo,
      _notes: data.notes ?? null,
      _reason: data.reason,
    });
    if (error) throw new Error(error.message);
    return { id: id as string };
  });

export const updateDowntimeCode = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: {
      id: string;
      description: string;
      classification: DowntimeClassification;
      requires_cop: boolean;
      is_expurgo: boolean;
      notes?: string;
      reason?: string;
    }) => {
      if (!d.id) throw new Error("id é obrigatório.");
      if (!d.description?.trim()) throw new Error("Descrição é obrigatória.");
      return d;
    },
  )
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_downtime_code_update", {
      _id: data.id,
      _description: data.description,
      _classification: data.classification,
      _requires_cop: data.requires_cop,
      _is_expurgo: data.is_expurgo,
      _notes: data.notes ?? null,
      _reason: data.reason ?? "",
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const setDowntimeCodeActive = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; active: boolean; reason: string }) => {
    if (!d.id) throw new Error("id é obrigatório.");
    if (!d.reason?.trim()) throw new Error("Motivo é obrigatório.");
    return d;
  })
  .handler(async ({ data, context }) => {
    const { error } = await context.supabase.rpc("rpc_downtime_code_set_active", {
      _id: data.id,
      _active: data.active,
      _reason: data.reason,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

export const listDowntimeCodeAudit = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; limit?: number }) => d)
  .handler(async ({ data, context }) => {
    const { data: rows, error } = await context.supabase
      .from("user_audit_log")
      .select("id, actor_user_id, action, created_at, details, actor_profile_id")
      .eq("target_downtime_code_id", data.id)
      .order("created_at", { ascending: false })
      .limit(data.limit ?? 100);
    if (error) throw new Error(error.message);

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
    })) as DowntimeCodeAuditEntry[];
  });
