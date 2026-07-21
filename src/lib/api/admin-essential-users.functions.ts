import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

/**
 * Admin Essencial v1-r1 — Adaptador de Usuários.
 *
 * Encapsula a autoridade TEMPORÁRIA de role/status em `public.user_profiles`.
 * A UI NUNCA consulta `user_profiles.role` / `user_profiles.status` diretamente:
 * consome APENAS as DTOs deste adaptador.
 *
 * Substituição futura por `public.user_roles` deve alterar somente este arquivo,
 * preservando os tipos de saída (`EssentialUserRow`) e as assinaturas exportadas.
 *
 * Contrato de retorno das mutações — idêntico ao SQL:
 *   { ok, noop, reason_code, target_profile_id, before, after }
 */

// -----------------------------------------------------------------------------
// Contratos
// -----------------------------------------------------------------------------

export type AssignableRole = "admin" | "gerencia" | "coordenacao" | "supervisao";
export type LegacyRole = "supervisor" | "consulta";
export type AnyRole = AssignableRole | LegacyRole;

export type UserStatus = "active" | "pending" | "disabled";

export const ASSIGNABLE_ROLES: readonly AssignableRole[] = [
  "admin",
  "gerencia",
  "coordenacao",
  "supervisao",
] as const;

export const LEGACY_ROLES: readonly LegacyRole[] = ["supervisor", "consulta"] as const;

export const ROLE_LABELS: Record<AnyRole, string> = {
  admin: "Administrador",
  gerencia: "Gerência",
  coordenacao: "Coordenação",
  supervisao: "Supervisão",
  supervisor: "Supervisor",
  consulta: "Consulta",
};

export function isLegacyRole(r: string): r is LegacyRole {
  return (LEGACY_ROLES as readonly string[]).includes(r);
}

export function isAssignableRole(r: string): r is AssignableRole {
  return (ASSIGNABLE_ROLES as readonly string[]).includes(r);
}

export interface EssentialAssignedTechnician {
  assignment_id: string;
  technician_id: string;
  technician_name: string;
}

export interface EssentialUserRow {
  profile_id: string;
  auth_user_id: string;
  email: string;
  full_name: string | null;
  role: AnyRole;
  role_is_legacy: boolean;
  status: UserStatus;
  created_at: string;
  updated_at: string;
  last_login_at: string | null;
  technicians: EssentialAssignedTechnician[];
}

export interface MutationResult {
  ok: boolean;
  noop: boolean;
  reason_code: string | null;
  target_profile_id: string | null;
  before: Record<string, string | null> | null;
  after: Record<string, string | null> | null;
}

// -----------------------------------------------------------------------------
// Helpers internos
// -----------------------------------------------------------------------------

async function assertAdminActor(supabase: any, userId: string) {
  const { data, error } = await supabase
    .from("user_profiles")
    .select("id, role, status")
    .eq("auth_user_id", userId)
    .maybeSingle();
  if (error) throw new Error(error.message);
  if (!data || data.role !== "admin" || data.status !== "active") {
    throw new Error("Acesso não autorizado.");
  }
  return data as { id: string; role: AnyRole; status: UserStatus };
}

function normalizeReason(input: unknown): string {
  const s = typeof input === "string" ? input.trim() : "";
  if (s.length < 3 || s.length > 500) {
    throw new Error("Motivo obrigatório entre 3 e 500 caracteres.");
  }
  return s;
}

/**
 * Traduz erros brutos do Postgres/Supabase em mensagens seguras. Registra o
 * erro cru apenas no console do servidor; nunca vaza para a UI.
 */
function translateRpcError(err: unknown): Error {
  const raw = (err as { message?: string })?.message ?? String(err);
  // eslint-disable-next-line no-console
  console.error("[admin-essential] rpc error:", raw);
  if (/rpc_response_invalid/i.test(raw)) {
    return new Error("Não foi possível confirmar o resultado da operação.");
  }
  if (/admin_pool_would_be_empty/i.test(raw)) {
    return new Error("Operação bloqueada: deixaria o sistema sem administrador ativo.");
  }
  if (/forbidden_actor|unauthenticated/i.test(raw)) {
    return new Error("Acesso não autorizado.");
  }
  if (/target_not_found/i.test(raw)) return new Error("Usuário-alvo não encontrado.");
  if (/role_not_assignable/i.test(raw)) return new Error("Perfil de destino inválido.");
  if (/reason_length_invalid/i.test(raw)) {
    return new Error("Motivo obrigatório entre 3 e 500 caracteres.");
  }
  if (/reactivate_transition_forbidden/i.test(raw)) {
    return new Error(
      "Usuários com acesso pendente devem concluir o primeiro acesso; não podem ser reativados por esta ação.",
    );
  }
  if (/status_transition_invalid/i.test(raw)) {
    return new Error("Transição de status não permitida.");
  }
  return new Error("Não foi possível concluir a operação.");
}

/**
 * Validação estrita do envelope retornado pelas RPCs SECURITY DEFINER.
 * Não confia em ausência silenciosa: qualquer desvio do contrato produz
 * `rpc_response_invalid`, traduzido pelo chamador para mensagem segura.
 */
function normalizeMutation(res: unknown): MutationResult {
  const isNullableStr = (v: unknown) => v === null || typeof v === "string";
  const isNullableObj = (v: unknown) => v === null || (typeof v === "object" && !Array.isArray(v));

  if (res === null || typeof res !== "object" || Array.isArray(res)) {
    throw new Error("rpc_response_invalid");
  }
  const r = res as Record<string, unknown>;
  if (r.ok !== true) throw new Error("rpc_response_invalid");
  if (typeof r.noop !== "boolean") throw new Error("rpc_response_invalid");
  if (!isNullableStr(r.reason_code)) throw new Error("rpc_response_invalid");
  if (!isNullableStr(r.target_profile_id)) throw new Error("rpc_response_invalid");
  if (!isNullableObj(r.before)) throw new Error("rpc_response_invalid");
  if (!isNullableObj(r.after)) throw new Error("rpc_response_invalid");

  return {
    ok: true,
    noop: r.noop,
    reason_code: (r.reason_code as string | null) ?? null,
    target_profile_id: (r.target_profile_id as string | null) ?? null,
    before: (r.before as Record<string, string | null> | null) ?? null,
    after: (r.after as Record<string, string | null> | null) ?? null,
  };
}

// -----------------------------------------------------------------------------
// Listagem
// -----------------------------------------------------------------------------

export const listEssentialUsers = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }): Promise<EssentialUserRow[]> => {
    await assertAdminActor(context.supabase, context.userId);

    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");

    const { data: profiles, error: pErr } = await supabaseAdmin
      .from("user_profiles")
      .select(
        "id, auth_user_id, email, full_name, role, status, last_login_at, created_at, updated_at",
      )
      .order("created_at", { ascending: false });
    if (pErr) {
      // eslint-disable-next-line no-console
      console.error("[admin-essential] listEssentialUsers profiles error", pErr);
      throw new Error("Não foi possível carregar a lista de usuários.");
    }

    const profileIds = (profiles ?? []).map((p) => p.id);
    const assignmentsByProfile = new Map<string, EssentialAssignedTechnician[]>();

    if (profileIds.length > 0) {
      const { data: asns, error: aErr } = await supabaseAdmin
        .from("user_technician_assignments")
        .select("id, user_profile_id, technician_id, active, technicians(technician_name)")
        .in("user_profile_id", profileIds)
        .eq("active", true);
      if (aErr) {
        // eslint-disable-next-line no-console
        console.error("[admin-essential] listEssentialUsers assignments error", aErr);
        throw new Error("Não foi possível carregar os vínculos de técnicos.");
      }
      for (const a of asns ?? []) {
        const row: EssentialAssignedTechnician = {
          assignment_id: (a as any).id,
          technician_id: (a as any).technician_id,
          technician_name: (a as any).technicians?.technician_name ?? "(técnico sem nome)",
        };
        const list = assignmentsByProfile.get((a as any).user_profile_id) ?? [];
        list.push(row);
        assignmentsByProfile.set((a as any).user_profile_id, list);
      }
    }

    return (profiles ?? []).map((p) => {
      const role = p.role as AnyRole;
      return {
        profile_id: p.id,
        auth_user_id: p.auth_user_id,
        email: p.email,
        full_name: p.full_name,
        role,
        role_is_legacy: isLegacyRole(String(role)),
        status: p.status as UserStatus,
        created_at: p.created_at,
        updated_at: p.updated_at,
        last_login_at: p.last_login_at,
        technicians: (assignmentsByProfile.get(p.id) ?? []).sort((a, b) =>
          a.technician_name.localeCompare(b.technician_name, "pt-BR"),
        ),
      } satisfies EssentialUserRow;
    });
  });

// -----------------------------------------------------------------------------
// Mutações via RPCs SECURITY DEFINER
// -----------------------------------------------------------------------------

export const changeUserRole = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { target_profile_id: string; new_role: AssignableRole; reason: string }) => {
    if (!d?.target_profile_id) throw new Error("target_profile_id obrigatório.");
    if (!isAssignableRole(d?.new_role)) {
      throw new Error("Perfil de destino inválido.");
    }
    return { ...d, reason: normalizeReason(d?.reason) };
  })
  .handler(async ({ data, context }): Promise<MutationResult> => {
    const { data: res, error } = await (context.supabase as any).rpc(
      "rpc_admin_essential_change_role",
      {
        _target_profile_id: data.target_profile_id,
        _new_role: data.new_role,
        _reason: data.reason,
      },
    );
    if (error) throw translateRpcError(error);
    try {
      return normalizeMutation(res);
    } catch (e) {
      throw translateRpcError(e);
    }
  });

export const disableUser = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { target_profile_id: string; reason: string }) => {
    if (!d?.target_profile_id) throw new Error("target_profile_id obrigatório.");
    return { ...d, reason: normalizeReason(d?.reason) };
  })
  .handler(async ({ data, context }): Promise<MutationResult> => {
    const { data: res, error } = await (context.supabase as any).rpc(
      "rpc_admin_essential_disable_user",
      {
        _target_profile_id: data.target_profile_id,
        _reason: data.reason,
      },
    );
    if (error) throw translateRpcError(error);
    try {
      return normalizeMutation(res);
    } catch (e) {
      throw translateRpcError(e);
    }
  });

export const reactivateUser = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { target_profile_id: string; reason: string }) => {
    if (!d?.target_profile_id) throw new Error("target_profile_id obrigatório.");
    return { ...d, reason: normalizeReason(d?.reason) };
  })
  .handler(async ({ data, context }): Promise<MutationResult> => {
    const { data: res, error } = await (context.supabase as any).rpc(
      "rpc_admin_essential_reactivate_user",
      {
        _target_profile_id: data.target_profile_id,
        _reason: data.reason,
      },
    );
    if (error) throw translateRpcError(error);
    try {
      return normalizeMutation(res);
    } catch (e) {
      throw translateRpcError(e);
    }
  });
