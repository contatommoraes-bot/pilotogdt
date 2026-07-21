import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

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

/** Admin: invite a new user via email. */
export const inviteUser = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { email: string; full_name?: string; role: AppRole; redirect_to?: string }) => {
    if (!d?.email || !/^.+@.+\..+$/.test(d.email)) throw new Error("E-mail inválido");
    if (!APP_ROLES.includes(d.role) && d.role !== "supervisor") throw new Error("Perfil inválido");
    return d;
  })
  .handler(async ({ data, context }) => {
    await assertAdmin(context.supabase, context.userId);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");

    console.log("[inviteUser] start", { email: data.email, redirect_to: data.redirect_to });

    // Try invite first; if user already exists, fall back to ensuring a profile row.
    const { data: invited, error: inviteErr } =
      await supabaseAdmin.auth.admin.inviteUserByEmail(data.email, {
        data: { full_name: data.full_name ?? null },
        redirectTo: data.redirect_to,
      });

    if (inviteErr) {
      console.error("[inviteUser] inviteUserByEmail error", inviteErr);
    }

    let authUserId: string | null = invited?.user?.id ?? null;

    if (inviteErr && !authUserId) {
      // Maybe user already exists — look them up.
      const { data: list, error: listErr } = await supabaseAdmin.auth.admin.listUsers({ page: 1, perPage: 200 });
      if (listErr) console.error("[inviteUser] listUsers error", listErr);
      const found = list?.users?.find((u) => u.email?.toLowerCase() === data.email.toLowerCase());
      if (!found) {
        throw new Error(
          `Erro do Supabase ao enviar convite: ${inviteErr.message}. ` +
            `Verifique SMTP do projeto e se /set-password está nas Redirect URLs.`,
        );
      }
      authUserId = found.id;
    }
    if (!authUserId) throw new Error("Falha ao criar convite (sem ID de usuário retornado).");

    const { error: upErr } = await supabaseAdmin
      .from("user_profiles")
      .upsert(
        {
          auth_user_id: authUserId,
          email: data.email,
          full_name: data.full_name ?? null,
          role: data.role,
          status: "active",
          created_by: context.userId,
        },
        { onConflict: "auth_user_id" },
      );
    if (upErr) throw new Error(`Erro ao salvar perfil: ${upErr.message}`);
    console.log("[inviteUser] success", { authUserId });
    return { ok: true, auth_user_id: authUserId };
  });


/** Admin: send a password reset email. */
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
 * Admin: atualiza apenas dados não-autoritativos do perfil (ex.: full_name).
 *
 * Admin Essencial v1-r1: escritas em `role` e `status` foram removidas deste
 * caminho e agora ocorrem EXCLUSIVAMENTE pelas RPCs SECURITY DEFINER
 * (`rpc_admin_essential_change_role`, `rpc_admin_essential_disable_user`,
 * `rpc_admin_essential_reactivate_user`), consumidas via
 * `@/lib/api/admin-essential-users.functions`. Qualquer valor de `role` ou
 * `status` enviado a esta função é ignorado.
 */
export const updateUserProfile = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: { id: string; role?: AppRole; status?: UserStatus; full_name?: string }) => d,
  )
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
 * Admin: gera link de acesso (definição ou redefinição de senha) sem depender
 * do e-mail de convite chegar ao colaborador. O link expira conforme política
 * do Supabase Auth (recovery default ~1h, invite ~24h). Auditoria registrada.
 */
export const generateAccessLink = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { email: string; type?: "recovery" | "invite"; redirect_to?: string }) => {
    if (!d?.email || !/^.+@.+\..+$/.test(d.email)) throw new Error("E-mail inválido");
    return { ...d, type: d.type ?? "recovery" };
  })
  .handler(async ({ data, context }) => {
    await assertAdmin(context.supabase, context.userId);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");

    console.log("[generateAccessLink] start", { email: data.email, requested_type: data.type, redirect_to: data.redirect_to });

    // 1) Verifica se o e-mail já existe no Auth (paginado)
    const emailLower = data.email.toLowerCase();
    let existingUser: any = null;
    try {
      for (let page = 1; page <= 20; page++) {
        const { data: list, error: listErr } = await supabaseAdmin.auth.admin.listUsers({ page, perPage: 200 });
        if (listErr) throw listErr;
        const found = list?.users?.find((u) => u.email?.toLowerCase() === emailLower);
        if (found) { existingUser = found; break; }
        if (!list?.users || list.users.length < 200) break;
      }
    } catch (e: any) {
      console.error("[generateAccessLink] listUsers error", e);
      throw new Error(`Erro ao consultar usuários existentes: ${e?.message ?? String(e)}`);
    }

    // 2) Decide o tipo real de link
    const effectiveType: "invite" | "recovery" = existingUser ? "recovery" : "invite";
    console.log("[generateAccessLink] resolved", { existingUser: !!existingUser, effectiveType });

    // 3) Se já existe no Auth, garante sincronização com user_profiles
    if (existingUser) {
      const { data: prof } = await supabaseAdmin
        .from("user_profiles")
        .select("id, auth_user_id, email")
        .or(`auth_user_id.eq.${existingUser.id},email.eq.${data.email}`)
        .maybeSingle();
      if (prof && prof.auth_user_id !== existingUser.id) {
        const { error: syncErr } = await supabaseAdmin
          .from("user_profiles")
          .update({ auth_user_id: existingUser.id, email: data.email })
          .eq("id", prof.id);
        if (syncErr) console.warn("[generateAccessLink] sync profile failed", syncErr);
        else console.log("[generateAccessLink] profile synced to auth_user_id", existingUser.id);
      }
    }

    // 4) Gera o link do tipo correto
    let linkData: any = null;
    try {
      const res = await (supabaseAdmin as any).auth.admin.generateLink({
        type: effectiveType,
        email: data.email,
        options: data.redirect_to ? { redirectTo: data.redirect_to } : undefined,
      });
      if (res?.error) throw res.error;
      linkData = res?.data;
    } catch (e: any) {
      console.error("[generateAccessLink] generateLink error", e);
      throw new Error(`Erro do Supabase ao gerar link (${effectiveType}): ${e?.message ?? String(e)}`);
    }

    const finalLink = linkData?.properties?.action_link ?? linkData?.action_link;
    if (!finalLink) {
      console.error("[generateAccessLink] no link in response", linkData);
      throw new Error(
        "Não foi possível gerar o link de acesso. Verifique se as Redirect URLs do projeto incluem /set-password.",
      );
    }

    // Auditoria
    try {
      const { data: actor } = await supabaseAdmin
        .from("user_profiles")
        .select("id")
        .eq("auth_user_id", context.userId)
        .maybeSingle();
      const { data: target } = await supabaseAdmin
        .from("user_profiles")
        .select("id")
        .eq("email", data.email)
        .maybeSingle();
      await supabaseAdmin.from("user_audit_log").insert({
        actor_user_id: context.userId,
        actor_profile_id: actor?.id ?? null,
        action: "access_link_generated",
        target_user_profile_id: target?.id ?? null,
        details: { email: data.email, type: effectiveType, requested_type: data.type, already_registered: !!existingUser },
      });
    } catch (auditErr) {
      console.warn("[generateAccessLink] audit failed", auditErr);
    }

    console.log("[generateAccessLink] success", { effectiveType });
    return {
      ok: true,
      action_link: finalLink,
      type: effectiveType,
      already_registered: !!existingUser,
    };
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



