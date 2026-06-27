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

/** Admin: update role/status of a profile. */
export const updateUserProfile = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(
    (d: { id: string; role?: AppRole; status?: UserStatus; full_name?: string }) => d,
  )
  .handler(async ({ data, context }) => {
    await assertAdmin(context.supabase, context.userId);
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const patch: { role?: AppRole; status?: UserStatus; full_name?: string } = {};
    if (data.role) patch.role = data.role;
    if (data.status) patch.status = data.status;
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

    console.log("[generateAccessLink] start", { email: data.email, type: data.type, redirect_to: data.redirect_to });

    let linkData: any = null;
    let error: any = null;
    try {
      const res = await (supabaseAdmin as any).auth.admin.generateLink({
        type: data.type,
        email: data.email,
        options: data.redirect_to ? { redirectTo: data.redirect_to } : undefined,
      });
      linkData = res?.data;
      error = res?.error;
    } catch (e: any) {
      console.error("[generateAccessLink] exception", e);
      throw new Error(`Erro do Supabase ao gerar link: ${e?.message ?? String(e)}`);
    }

    if (error) {
      console.error("[generateAccessLink] supabase error", error);
      throw new Error(`Erro do Supabase: ${error.message ?? JSON.stringify(error)}`);
    }

    const actionLink: string | undefined =
      linkData?.properties?.action_link ??
      linkData?.action_link ??
      linkData?.properties?.hashed_token ? linkData?.properties?.action_link : undefined;

    const finalLink = linkData?.properties?.action_link ?? linkData?.action_link;
    if (!finalLink) {
      console.error("[generateAccessLink] no link in response", linkData);
      throw new Error(
        "Não foi possível gerar o link de acesso. Verifique se o e-mail está cadastrado em Auth e se as Redirect URLs do projeto incluem /set-password.",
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
        details: { email: data.email, type: data.type },
      });
    } catch (auditErr) {
      console.warn("[generateAccessLink] audit failed", auditErr);
    }

    console.log("[generateAccessLink] success", { type: data.type });
    return { ok: true, action_link: finalLink, type: data.type };
  });

