import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

/**
 * Admin Essencial v1-r2 — Endpoints legados de usuários.
 *
 * Autoridade de `role` e `status` está EXCLUSIVAMENTE nas três RPCs
 * SECURITY DEFINER da migration documental Admin Essencial (change_role,
 * disable_user, reactivate_user). Nenhum caminho neste arquivo pode gravar
 * `user_profiles.role` ou `user_profiles.status` — direta ou indiretamente.
 *
 * Provisionamento (invite, geração de link, sincronização de profile via
 * upsert) está TEMPORARIAMENTE DESABILITADO. Os endpoints permanecem como
 * stubs que rejeitam com `provisioning_temporarily_disabled`, sem tocar
 * Auth ou banco. Reset de senha por e-mail para usuários já registrados
 * continua permitido e é um fluxo independente.
 */

export type AppRole =
  | "admin"
  | "gerencia"
  | "coordenacao"
  | "supervisao"
  | "consulta"
  | "supervisor"; // legado

export const APP_ROLES: AppRole[] = [
  "admin",
  "gerencia",
  "coordenacao",
  "supervisao",
  "consulta",
];

export const ROLE_LABELS: Record<AppRole, string> = {
  admin: "Administrador",
  gerencia: "Gerência",
  coordenacao: "Coordenação",
  supervisao: "Supervisão",
  consulta: "Consulta",
  supervisor: "Supervisor (legado)",
};
export type UserStatus = "active" | "pending" | "disabled";

export interface UserProfileRow {
  id: string;
  auth_user_id: string;
  email: string;
  full_name: string | null;
  role: AppRole;
  status: UserStatus;
  last_login_at: string | null;
  created_at: string;
  updated_at: string;
}

const PROVISIONING_DISABLED_MESSAGE =
  "Novas contas são provisionadas temporariamente pelo processo administrativo.";

async function assertAdmin(supabase: any, userId: string) {
  const { data, error } = await supabase
    .from("user_profiles")
    .select("role, status")
    .eq("auth_user_id", userId)
    .maybeSingle();
  if (error) throw new Error(error.message);
  if (!data || data.role !== "admin" || data.status !== "active") {
    throw new Error("Forbidden: admin access required");
  }
}

/** Returns the current user's profile (for menu/role gating). */
export const getMyProfile = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { supabase, userId } = context;
    const { data, error } = await supabase
      .from("user_profiles")
      .select("*")
      .eq("auth_user_id", userId)
      .maybeSingle();
    if (error) throw new Error(error.message);
    return data as UserProfileRow | null;
  });

/** Touch last_login_at — called from client after sign-in. */
export const touchLastLogin = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { supabase, userId } = context;
    await supabase
      .from("user_profiles")
      .update({ last_login_at: new Date().toISOString() })
      .eq("auth_user_id", userId);
    return { ok: true };
  });

/** Admin: list all user profiles. */
export const listUsers = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await assertAdmin(context.supabase, context.userId);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { data, error } = await supabaseAdmin
      .from("user_profiles")
      .select("*")
      .order("created_at", { ascending: false });
    if (error) throw new Error(error.message);
    return (data ?? []) as UserProfileRow[];
  });

/**
 * @deprecated Provisionamento temporariamente desabilitado (Admin Essencial
 * v1-r2). O stub rejeita com `provisioning_temporarily_disabled` e não toca
 * Auth ou banco. Não remover a exportação enquanto código legado ainda
 * importar o símbolo; toda chamada resulta em erro exibido ao operador.
 */
export const inviteUser = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async () => {
    throw new Error(PROVISIONING_DISABLED_MESSAGE);
  });

/** Admin: send a password reset email (fluxo independente, permitido). */
export const sendPasswordReset = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { email: string; redirect_to?: string }) => d)
  .handler(async ({ data, context }) => {
    await assertAdmin(context.supabase, context.userId);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { error } = await supabaseAdmin.auth.resetPasswordForEmail(data.email, {
      redirectTo: data.redirect_to,
    });
    if (error) throw new Error(error.message);
    return { ok: true };
  });

/**
 * Admin: atualiza APENAS dados não-autoritativos do perfil.
 *
 * Contrato Admin Essencial v1-r2: aceita somente `{ id, full_name? }`.
 * Qualquer payload contendo `role` ou `status` é rejeitado explicitamente
 * na validação — não é ignorado silenciosamente. Mutações de role/status
 * ocorrem exclusivamente pelas RPCs SECURITY DEFINER
 * (`rpc_admin_essential_change_role`, `rpc_admin_essential_disable_user`,
 * `rpc_admin_essential_reactivate_user`).
 */
export const updateUserProfile = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { id: string; full_name?: string }) => {
    if (!d || typeof d !== "object") throw new Error("Payload inválido.");
    if (!d.id || typeof d.id !== "string") throw new Error("id obrigatório.");
    const forbidden = ["role", "status"];
    for (const k of forbidden) {
      if (Object.prototype.hasOwnProperty.call(d, k)) {
        throw new Error(
          "Campo não permitido nesta rota: alterações de perfil/status usam Admin / Usuários.",
        );
      }
    }
    if (d.full_name !== undefined && typeof d.full_name !== "string") {
      throw new Error("full_name inválido.");
    }
    return { id: d.id, full_name: d.full_name };
  })
  .handler(async ({ data, context }) => {
    await assertAdmin(context.supabase, context.userId);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const patch: { full_name?: string } = {};
    if (typeof data.full_name === "string") patch.full_name = data.full_name;
    if (Object.keys(patch).length === 0) return { ok: true };
    const { error } = await supabaseAdmin.from("user_profiles").update(patch).eq("id", data.id);
    if (error) throw new Error(error.message);
    return { ok: true };
  });

/**
 * @deprecated Geração de link de acesso temporariamente desabilitada
 * (Admin Essencial v1-r2). Stub rejeita com
 * `provisioning_temporarily_disabled` sem chamar Auth ou banco. Nunca
 * retorna `action_link`.
 */
export const generateAccessLink = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async () => {
    throw new Error(PROVISIONING_DISABLED_MESSAGE);
  });

export interface ExtraPermissionRow {
  permission: string;
  active: boolean;
  grant_reason: string | null;
  granted_by: string | null;
  granted_at: string | null;
  revoke_reason: string | null;
  revoked_by: string | null;
  revoked_at: string | null;
  updated_at: string;
}

/** Admin: list extra permissions of a target user_profile. */
export const listUserExtraPermissions = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { user_profile_id: string }) => {
    if (!d?.user_profile_id) throw new Error("user_profile_id obrigatório");
    return d;
  })
  .handler(async ({ data, context }) => {
    const { supabase } = context;
    const { data: rows, error } = await supabase.rpc("rpc_admin_extra_permission_list", {
      _target_profile_id: data.user_profile_id,
    });
    if (error) throw new Error(error.message);
    return (rows ?? []) as ExtraPermissionRow[];
  });

/** Admin: grant or revoke an extra permission (currently only manage_technicians). */
export const setUserExtraPermission = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: {
      user_profile_id: string;
      permission: "manage_technicians";
      grant: boolean;
      reason: string;
    }) => {
      if (!d?.user_profile_id) throw new Error("user_profile_id obrigatório");
      if (d.permission !== "manage_technicians")
        throw new Error("Permissão não suportada nesta versão");
      const reason = (d.reason ?? "").trim();
      if (reason.length < 3 || reason.length > 500)
        throw new Error("Motivo obrigatório (3 a 500 caracteres).");
      return { ...d, reason };
    },
  )
  .handler(async ({ data, context }) => {
    const { supabase } = context;
    const { data: res, error } = await supabase.rpc("rpc_admin_extra_permission_set", {
      _target_profile_id: data.user_profile_id,
      _permission: data.permission,
      _grant: data.grant,
      _reason: data.reason,
    });
    if (error) throw new Error(error.message);
    return res as { ok: boolean; permission: string; active: boolean };
  });
