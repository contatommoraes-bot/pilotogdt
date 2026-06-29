import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

export type AppRoleAll =
  | "admin"
  | "gerencia"
  | "coordenacao"
  | "supervisao"
  | "supervisor" // legado
  | "consulta";

export interface AssignmentRow {
  id: string;
  user_profile_id: string;
  technician_id: string;
  active: boolean;
  assigned_by: string | null;
  created_at: string;
  updated_at: string;
}

export interface TeamUser {
  id: string;
  email: string;
  full_name: string | null;
  role: AppRoleAll;
  status: "active" | "pending" | "disabled";
}

export interface TeamTechnician {
  id: string;
  technician_name: string;
}

export interface AuditEntry {
  id: string;
  actor_user_id: string | null;
  actor_profile_id: string | null;
  action: string;
  target_user_profile_id: string | null;
  target_technician_id: string | null;
  details: Record<string, string | number | boolean | null>;
  created_at: string;
}

async function assertManagement(supabase: any, userId: string) {
  const { data, error } = await supabase
    .from("user_profiles")
    .select("role, status")
    .eq("auth_user_id", userId)
    .maybeSingle();
  if (error) throw new Error(error.message);
  if (!data || data.status !== "active") throw new Error("Forbidden");
  if (!["admin", "gerencia", "coordenacao"].includes(String(data.role))) {
    throw new Error("Forbidden: management access required");
  }
  return data.role as AppRoleAll;
}

async function getActorProfileId(supabase: any, userId: string): Promise<string | null> {
  const { data } = await supabase
    .from("user_profiles")
    .select("id")
    .eq("auth_user_id", userId)
    .maybeSingle();
  return data?.id ?? null;
}

/** List users — visible to management. */
export const listTeamUsers = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await assertManagement(context.supabase, context.userId);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { data, error } = await supabaseAdmin
      .from("user_profiles")
      .select("id,email,full_name,role,status")
      .order("full_name", { ascending: true });
    if (error) throw new Error(error.message);
    return (data ?? []) as TeamUser[];
  });

/** List technicians (id + name) for assignment UI. */
export const listTeamTechnicians = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await assertManagement(context.supabase, context.userId);
    const { data, error } = await context.supabase
      .from("technicians")
      .select("id,technician_name")
      .order("technician_name", { ascending: true });
    if (error) throw new Error(error.message);
    return (data ?? []) as TeamTechnician[];
  });

/** List all assignments (admin/coord/gerencia see all). */
export const listAssignments = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await assertManagement(context.supabase, context.userId);
    const { data, error } = await context.supabase
      .from("user_technician_assignments")
      .select("*")
      .order("created_at", { ascending: false });
    if (error) throw new Error(error.message);
    return (data ?? []) as AssignmentRow[];
  });

/** Assign a technician to a user profile (creates or reactivates). */
export const assignTechnician = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { user_profile_id: string; technician_id: string }) => {
    if (!d?.user_profile_id || !d?.technician_id) throw new Error("Parâmetros inválidos");
    return d;
  })
  .handler(async ({ data, context }) => {
    await assertManagement(context.supabase, context.userId);
    const actorProfileId = await getActorProfileId(context.supabase, context.userId);

    // Upsert behaviour: if exists inactive, reactivate.
    const { data: existing } = await context.supabase
      .from("user_technician_assignments")
      .select("id, active")
      .eq("user_profile_id", data.user_profile_id)
      .eq("technician_id", data.technician_id)
      .maybeSingle();

    if (existing) {
      if (!existing.active) {
        const { error } = await context.supabase
          .from("user_technician_assignments")
          .update({ active: true, assigned_by: actorProfileId })
          .eq("id", existing.id);
        if (error) throw new Error(error.message);
      }
      return { ok: true, id: existing.id, reactivated: !existing.active };
    }

    const { data: ins, error } = await context.supabase
      .from("user_technician_assignments")
      .insert({
        user_profile_id: data.user_profile_id,
        technician_id: data.technician_id,
        assigned_by: actorProfileId,
        active: true,
      })
      .select("id")
      .single();
    if (error) throw new Error(error.message);
    return { ok: true, id: ins.id, reactivated: false };
  });

/** Batch assign multiple technicians to a user profile.
 * Idempotent per pair: existing active pair → no-op; inactive → reactivate; missing → insert.
 */
export const assignTechniciansBatch = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { user_profile_id: string; technician_ids: string[] }) => {
    if (!d?.user_profile_id) throw new Error("user_profile_id obrigatório");
    if (!Array.isArray(d?.technician_ids) || d.technician_ids.length === 0) {
      throw new Error("Selecione ao menos um técnico");
    }
    return d;
  })
  .handler(async ({ data, context }) => {
    await assertManagement(context.supabase, context.userId);
    const actorProfileId = await getActorProfileId(context.supabase, context.userId);

    const techIds = Array.from(new Set(data.technician_ids));
    const { data: existing, error: exErr } = await context.supabase
      .from("user_technician_assignments")
      .select("id, technician_id, active")
      .eq("user_profile_id", data.user_profile_id)
      .in("technician_id", techIds);
    if (exErr) throw new Error(exErr.message);

    const existingByTech = new Map<string, { id: string; active: boolean }>();
    (existing ?? []).forEach((r: any) => existingByTech.set(r.technician_id, { id: r.id, active: r.active }));

    let created = 0;
    let reactivated = 0;
    let unchanged = 0;

    const toInsert: { user_profile_id: string; technician_id: string; assigned_by: string | null; active: boolean }[] = [];
    const toReactivate: string[] = [];

    for (const tid of techIds) {
      const ex = existingByTech.get(tid);
      if (!ex) toInsert.push({ user_profile_id: data.user_profile_id, technician_id: tid, assigned_by: actorProfileId, active: true });
      else if (!ex.active) toReactivate.push(ex.id);
      else unchanged++;
    }

    if (toInsert.length > 0) {
      const { error } = await context.supabase.from("user_technician_assignments").insert(toInsert);
      if (error) throw new Error(error.message);
      created = toInsert.length;
    }
    if (toReactivate.length > 0) {
      const { error } = await context.supabase
        .from("user_technician_assignments")
        .update({ active: true, assigned_by: actorProfileId })
        .in("id", toReactivate);
      if (error) throw new Error(error.message);
      reactivated = toReactivate.length;
    }

    return { ok: true, created, reactivated, unchanged };
  });

/** Soft-remove (inactivate) an assignment. */
export const unassignTechnician = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { assignment_id: string }) => d)
  .handler(async ({ data, context }) => {
    await assertManagement(context.supabase, context.userId);
    const { error } = await context.supabase
      .from("user_technician_assignments")
      .update({ active: false })
      .eq("id", data.assignment_id);
    if (error) throw new Error(error.message);
    return { ok: true };
  });

/** Last N audit entries (management only). */
export const listTeamAuditLog = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { limit?: number } | undefined) => d ?? {})
  .handler(async ({ data, context }) => {
    await assertManagement(context.supabase, context.userId);
    const limit = Math.min(Math.max(data?.limit ?? 50, 1), 200);
    const { data: rows, error } = await context.supabase
      .from("user_audit_log")
      .select("*")
      .order("created_at", { ascending: false })
      .limit(limit);
    if (error) throw new Error(error.message);
    return (rows ?? []) as AuditEntry[];
  });
