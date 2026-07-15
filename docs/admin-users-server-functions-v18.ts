// =============================================================================
// admin-users-server-functions-v18.ts  (revisão r2)
//
// STATUS: DOCUMENTO INERTE PARA REVISÃO. Não é importado pela aplicação.
// Este arquivo é o CÓDIGO TYPESCRIPT INTEGRAL das server functions do pacote
// Admin / Usuários, Perfis e Permissões v18-r2. Substitui a descrição textual
// anterior em admin-users-server-functions-v18.md (que passa a ser índice).
//
// Contrato:
//   * Todas as server functions usam createServerFn + requireSupabaseAuth.
//   * Nenhuma delas executa DML direto sobre user_profiles / user_roles;
//     tudo passa pelas RPCs A1..A17, C1..C11, R1..R5 da migration v18.
//   * service_role só é usada dentro de RPC C* via context.supabase.rpc();
//     nunca fazemos supabaseAdmin.from(...).insert/update/delete de tabelas
//     de gestão. Chamadas ao Auth Admin API (ban/unban, generateLink,
//     inviteUserByEmail) ficam envelopadas em C_* que persistem ops-attempts.
//   * action_link NUNCA aparece em logs, retornos serializados para persistência,
//     nem em envelopes de auditoria (S23).
//   * Toda auditoria é emitida server-side pelas RPCs; o TS nunca insere em
//     user_audit_log.
// =============================================================================

import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { z } from "zod";

// ---------------------------------------------------------------------------
// Tipos compartilhados
// ---------------------------------------------------------------------------

export type AppRole =
  | "admin"
  | "gerencia"
  | "coordenacao"
  | "supervisao"
  | "consulta"
  | "supervisor"; // legado, somente leitura

export const APP_ROLES_INVITE: Exclude<AppRole, "consulta" | "supervisor">[] = [
  "admin",
  "gerencia",
  "coordenacao",
  "supervisao",
]; // S5: destinos válidos de novos convites

export type UserStatus = "active" | "pending" | "disabled";

export interface UserProfileRow {
  id: string;
  auth_user_id: string;
  email: string;
  full_name: string | null;
  role: AppRole;
  status: UserStatus;
  first_access_admin_confirmed: boolean;
  last_login_at: string | null;
  created_at: string;
  updated_at: string;
}

// ---------------------------------------------------------------------------
// R1  rpc_get_my_access_state — único bootstrap para pending/disabled (S15)
// ---------------------------------------------------------------------------

export const getMyAccessState = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc("rpc_get_my_access_state");
    if (error) throw new Error(error.message);
    return data as {
      status: UserStatus;
      role: AppRole | null;
      needs_first_access: boolean;
      is_blocked: boolean;
      first_access_admin_confirmed: boolean;
    };
  });

// ---------------------------------------------------------------------------
// A17 rpc_admin_user_finalize_first_access — pool lock ANTES do row lock (S8)
// ---------------------------------------------------------------------------

export const finalizeFirstAccess = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc(
      "rpc_admin_user_finalize_first_access",
    );
    if (error) throw new Error(error.message);
    return data as { ok: boolean; noop: boolean };
  });

// ---------------------------------------------------------------------------
// A2  rpc_admin_user_invite_reserve  +  C1 auth invite external attempt (S22)
// ---------------------------------------------------------------------------

const inviteSchema = z.object({
  email: z.string().email().transform((e) => e.toLowerCase()),
  full_name: z.string().min(1).max(200).nullable().optional(),
  requested_role: z.enum(["admin", "gerencia", "coordenacao", "supervisao"]), // S5
  confirm_admin_change: z.boolean().default(false), // S6
  idempotency_key: z.string().min(8).max(120),
  redirect_to: z.string().url().optional(),
});

export const inviteUser = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) => inviteSchema.parse(d))
  .handler(async ({ data, context }) => {
    // Passo 1 — reserva (SECURITY DEFINER, valida Admin ativo + first_access confirmado)
    const { data: reservation, error: reserveErr } = await context.supabase.rpc(
      "rpc_admin_user_invite_reserve",
      {
        _email: data.email,
        _full_name: data.full_name ?? null,
        _requested_role: data.requested_role,
        _confirm_admin_change: data.confirm_admin_change, // S6: gravado na reserva
        _idempotency_key: data.idempotency_key,
      },
    );
    if (reserveErr) throw new Error(reserveErr.message);
    const invitationId = (reservation as { invitation_id: string }).invitation_id;

    // Passo 2 — abrir attempt externo (S12/S22: attempts++ apenas em tentativa real)
    const { data: attempt, error: attemptErr } = await context.supabase.rpc(
      "rpc_admin_user_invite_attempt_start",
      { _invitation_id: invitationId, _idempotency_key: data.idempotency_key },
    );
    if (attemptErr) throw new Error(attemptErr.message);
    const attemptId = (attempt as { attempt_id: string }).attempt_id;

    // Passo 3 — chamar Auth Admin API (service_role) via helper isolado
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const authRes = await supabaseAdmin.auth.admin.inviteUserByEmail(data.email, {
      data: {
        full_name: data.full_name ?? null,
        gdt_invitation_id: invitationId, // S10: metadata casada com reserva
      },
      redirectTo: data.redirect_to,
    });

    // Passo 4 — confirmar (C*: verifica Auth real, S25)
    const { error: confirmErr } = await context.supabase.rpc(
      "rpc_admin_user_invite_attempt_confirm",
      {
        _attempt_id: attemptId,
        _auth_user_id: authRes.data?.user?.id ?? null,
        _auth_error: authRes.error?.message ?? null,
      },
    );
    if (confirmErr) throw new Error(confirmErr.message);

    return { ok: !authRes.error, invitation_id: invitationId };
  });

// ---------------------------------------------------------------------------
// A5  rpc_admin_user_change_role — pool lock + invariantes (S7)
// ---------------------------------------------------------------------------

export const changeUserRole = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) =>
    z.object({
      target_profile_id: z.string().uuid(),
      new_role: z.enum(["admin", "gerencia", "coordenacao", "supervisao"]), // S5/S21
      reason: z.string().min(3).max(500),
      confirm_admin_change: z.boolean().default(false),
    }).parse(d),
  )
  .handler(async ({ data, context }) => {
    const { data: res, error } = await context.supabase.rpc(
      "rpc_admin_user_change_role",
      {
        _target_profile_id: data.target_profile_id,
        _new_role: data.new_role,
        _reason: data.reason,
        _confirm_admin_change: data.confirm_admin_change,
      },
    );
    if (error) throw new Error(error.message);
    return res as { ok: boolean; extras_revoked: string[] };
  });

// ---------------------------------------------------------------------------
// A9  disable / reactivate — fluxo único e assimétrico (S11)
// ---------------------------------------------------------------------------
// disable:      DB(disabled) -> Auth ban;   falha em ban ⇒ pendência persistente
// reactivate:   Auth unban  -> DB(active); falha em DB ⇒ pendência persistente

export const setUserDisabled = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) =>
    z.object({
      target_profile_id: z.string().uuid(),
      reason: z.string().min(3).max(500),
      idempotency_key: z.string().min(8).max(120),
    }).parse(d),
  )
  .handler(async ({ data, context }) => {
    // Passo 1 — status DB primeiro (A9 SECURITY DEFINER + append ops)
    const { data: opStart, error: opErr } = await context.supabase.rpc(
      "rpc_admin_user_disable_start",
      {
        _target_profile_id: data.target_profile_id,
        _reason: data.reason,
        _idempotency_key: data.idempotency_key,
      },
    );
    if (opErr) throw new Error(opErr.message);
    const { op_id, attempt_id, auth_user_id } = opStart as {
      op_id: string; attempt_id: string; auth_user_id: string;
    };

    // Passo 2 — banir no Auth
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const banRes = await supabaseAdmin.auth.admin.updateUserById(auth_user_id, {
      ban_duration: "876000h", // 100 anos
    });

    // Passo 3 — confirmar (C* verifica Auth real, S25). Falha ⇒ pendência.
    const { error: confErr } = await context.supabase.rpc(
      "rpc_admin_user_disable_confirm",
      {
        _op_id: op_id,
        _attempt_id: attempt_id,
        _auth_error: banRes.error?.message ?? null,
      },
    );
    if (confErr) throw new Error(confErr.message);
    return { ok: !banRes.error, op_id };
  });

export const setUserReactivated = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) =>
    z.object({
      target_profile_id: z.string().uuid(),
      reason: z.string().min(3).max(500),
      idempotency_key: z.string().min(8).max(120),
    }).parse(d),
  )
  .handler(async ({ data, context }) => {
    // Passo 1 — abrir op reactivate + attempt
    const { data: opStart, error: opErr } = await context.supabase.rpc(
      "rpc_admin_user_reactivate_start",
      {
        _target_profile_id: data.target_profile_id,
        _reason: data.reason,
        _idempotency_key: data.idempotency_key,
      },
    );
    if (opErr) throw new Error(opErr.message);
    const { op_id, attempt_id, auth_user_id } = opStart as {
      op_id: string; attempt_id: string; auth_user_id: string;
    };

    // Passo 2 — Auth unban PRIMEIRO
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const unbanRes = await supabaseAdmin.auth.admin.updateUserById(auth_user_id, {
      ban_duration: "none",
    });

    // Passo 3 — só então DB active + auditoria (dentro da RPC C*)
    const { error: confErr } = await context.supabase.rpc(
      "rpc_admin_user_reactivate_confirm",
      {
        _op_id: op_id,
        _attempt_id: attempt_id,
        _auth_error: unbanRes.error?.message ?? null,
      },
    );
    if (confErr) throw new Error(confErr.message);
    return { ok: !unbanRes.error, op_id };
  });

// ---------------------------------------------------------------------------
// A / C — generateAccessLink endurecido (S23)
// ---------------------------------------------------------------------------
// - Entrada: apenas target_profile_id.
// - RPC valida perfil, Auth, e-mail, status, ban, tipo (invite/recovery), Admin.
// - action_link nunca é persistido em qualquer profundidade.
// - Sem console.log; sem transbordo do link para outros sistemas.

export const generateAccessLink = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) =>
    z.object({
      target_profile_id: z.string().uuid(),
      reason: z.string().min(3).max(500),
      idempotency_key: z.string().min(8).max(120),
      redirect_to: z.string().url().optional(),
    }).parse(d),
  )
  .handler(async ({ data, context }) => {
    // Passo 1 — reserva op + validações completas (S23)
    const { data: op, error } = await context.supabase.rpc(
      "rpc_admin_access_link_start",
      {
        _target_profile_id: data.target_profile_id,
        _reason: data.reason,
        _idempotency_key: data.idempotency_key,
      },
    );
    if (error) throw new Error(error.message);
    const { op_id, attempt_id, email, effective_type, auth_user_id } = op as {
      op_id: string; attempt_id: string; email: string;
      effective_type: "invite" | "recovery"; auth_user_id: string;
    };

    // Passo 2 — gerar link no Auth (link retornado APENAS para o Admin chamador)
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const linkRes = await (supabaseAdmin as unknown as {
      auth: { admin: { generateLink: (args: unknown) => Promise<{ data: { properties?: { action_link?: string } } | null; error: { message: string } | null }> } };
    }).auth.admin.generateLink({
      type: effective_type,
      email,
      options: data.redirect_to ? { redirectTo: data.redirect_to } : undefined,
    });
    const link = linkRes.data?.properties?.action_link ?? null;

    // Passo 3 — confirmar sem persistir o link. auth_ok = link presente + no error.
    const { error: confErr } = await context.supabase.rpc(
      "rpc_admin_access_link_confirm",
      {
        _op_id: op_id,
        _attempt_id: attempt_id,
        _auth_ok: !!link && !linkRes.error,
        _auth_error: linkRes.error?.message ?? null,
      },
    );
    if (confErr) throw new Error(confErr.message);

    // Link retornado transitoriamente ao chamador; nunca é logado nem persistido.
    return {
      ok: !!link && !linkRes.error,
      action_link: link, // transiente
      type: effective_type,
      auth_user_id, // apenas para exibição no cliente Admin
    };
  });

// ---------------------------------------------------------------------------
// Reconciliação (S24)
// ---------------------------------------------------------------------------

export const reconcileInvitation = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) =>
    z.object({
      invitation_id: z.string().uuid().optional(),
      email: z.string().email().optional(),
    }).refine((v) => v.invitation_id || v.email, {
      message: "invitation_id ou email obrigatório",
    }).parse(d),
  )
  .handler(async ({ data, context }) => {
    // A RPC C_reconcile_invitation implementa integralmente o fluxo S24.
    const { data: res, error } = await context.supabase.rpc(
      "rpc_admin_invitation_reconcile",
      {
        _invitation_id: data.invitation_id ?? null,
        _email: data.email ?? null,
      },
    );
    if (error) throw new Error(error.message);
    return res as {
      ok: boolean;
      state: "reserved" | "completed" | "failed" | "superseded";
      auth_user_id: string | null;
      last_error: string | null;
      noop: boolean;
    };
  });

// ---------------------------------------------------------------------------
// Extras (S21) — apenas manage_technicians é ui_actionable=TRUE
// ---------------------------------------------------------------------------

export const listUserExtraPermissions = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) =>
    z.object({ user_profile_id: z.string().uuid() }).parse(d),
  )
  .handler(async ({ data, context }) => {
    const { data: rows, error } = await context.supabase.rpc(
      "rpc_admin_extra_permission_list",
      { _target_profile_id: data.user_profile_id },
    );
    if (error) throw new Error(error.message);
    return rows as Array<{
      permission: string;
      active: boolean;
      grant_reason: string | null;
      revoke_reason: string | null;
      granted_at: string | null;
      revoked_at: string | null;
    }>;
  });

export const setUserExtraPermission = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) =>
    z.object({
      user_profile_id: z.string().uuid(),
      permission: z.enum(["manage_technicians"]), // única UI-actionable (S21/B20)
      grant: z.boolean(),
      reason: z.string().min(3).max(500),
    }).parse(d),
  )
  .handler(async ({ data, context }) => {
    const { data: res, error } = await context.supabase.rpc(
      "rpc_admin_extra_permission_set",
      {
        _target_profile_id: data.user_profile_id,
        _permission: data.permission,
        _grant: data.grant,
        _reason: data.reason,
      },
    );
    if (error) throw new Error(error.message);
    return res as { ok: boolean; permission: string; active: boolean };
  });

// ---------------------------------------------------------------------------
// Listagem administrativa (leitura, sem service_role DML — S13)
// ---------------------------------------------------------------------------

export const listUsers = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    // Sem supabaseAdmin.from(): usamos RPC de leitura que aplica policies
    // e agrega role autoritativa (user_roles) + status + extras.
    const { data, error } = await context.supabase.rpc("rpc_admin_user_list");
    if (error) throw new Error(error.message);
    return data as UserProfileRow[];
  });

// ---------------------------------------------------------------------------
// Fim. Nenhuma outra escrita direta em user_profiles/user_roles é permitida.
// ---------------------------------------------------------------------------
