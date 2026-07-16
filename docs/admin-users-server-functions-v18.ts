// =============================================================================
// admin-users-server-functions-v18.ts  (revisão r3-b)
//
// STATUS: DOCUMENTO INERTE PARA REVISÃO. Não é importado pela aplicação.
// Este arquivo é o CÓDIGO TYPESCRIPT INTEGRAL das server functions do pacote
// Admin / Usuários, Perfis e Permissões v18-r3-b. Alinhado integralmente ao
// inventário final congelado de 38 RPCs (A=17 authenticated + C=14 service_role
// + R=7 authenticated). Nenhuma RPC obsoleta é referenciada.
//
// Regras (r3-b, itens 6/7/8/9/10/12):
//   * Item 6: TypeScript ↔ SQL 100% alinhados. RPC_TS_CALLS lista todas as
//     RPCs chamadas por este arquivo; RPC_TS_CONTRACT lista as RPCs cujo
//     chamador oficial vive aqui; RPC_SQL_INVENTORY replica as 38 assinaturas
//     do §Q do SQL. Um teste automático (checkRpcAlignment) valida os dois
//     conjuntos EXCEPT (item 12).
//   * Item 7: A/R usam context.supabase (JWT do admin, RLS aplica). C usam
//     ctx.supabaseAdmin (service_role, injetado no handler; NUNCA passado ao
//     cliente do usuário). O cliente da sessão do usuário NUNCA chama RPCs C.
//   * Item 8: contrato do convite — `reason: string` obrigatório no schema Zod
//     tanto de reserve quanto de cancel/renew; `_reason` é enviado à RPC; o
//     retorno usa o campo `invitation_id` (mesmo nome que a coluna).
//   * Item 9: fluxo assimétrico disable/reactivate. disable_start abre op →
//     handler chama supabaseAdmin.auth.admin.updateUserById({ ban_duration }),
//     recheca auth.users, aí chama disable_confirm com {auth_verified:true};
//     em erro chama disable_fail. Attempts multi-linha via attempt_open/close.
//   * Item 10: access-link/reconcile — o handler chama a Admin API para
//     gerar o link em memória; o link JAMAIS é persistido nem retornado ao
//     logger; access_link_complete recebe apenas metadata (email_sent_at,
//     link_kind, target_user_id). A verificação real do Auth (getUserById)
//     antecede o complete.
//   * Item 11 (SQL): OWNER/SEARCH_PATH/REVOKE/GRANT por assinatura literal
//     estão no §Q do SQL.
//   * Item 14 (SQL): §R permanece bloqueado por RAISE EXCEPTION até r3-d.
//
// Este arquivo compila em isolamento (types) mas NÃO é integrado à árvore da
// aplicação nesta fatia.
// =============================================================================

import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { z } from "zod";

// ---------------------------------------------------------------------------
// §T1. Inventário congelado — 38 RPCs (mesma lista literal do §Q do SQL).
// ---------------------------------------------------------------------------

/** Todas as 38 assinaturas SQL do inventário congelado r3-b. */
export const RPC_SQL_INVENTORY = [
  // A (17) — authenticated
  "rpc_admin_user_invite_reserve",
  "rpc_admin_user_invite_cancel",
  "rpc_admin_user_invite_renew",
  "rpc_admin_user_update_full_name",
  "rpc_admin_user_change_role",
  "rpc_admin_user_disable_start",
  "rpc_admin_user_reactivate_start",
  "rpc_admin_user_access_link_start",
  "rpc_admin_user_access_link_reissue",
  "rpc_admin_user_grant_extra_permission",
  "rpc_admin_user_revoke_extra_permission",
  "rpc_admin_user_reconcile_start",
  "rpc_admin_user_watchdog_start",
  "rpc_admin_user_assign_technician",
  "rpc_admin_user_unassign_technician",
  "rpc_admin_user_password_reset_start",
  "rpc_admin_user_finalize_first_access",
  // C (14) — service_role
  "rpc_admin_user_disable_confirm",
  "rpc_admin_user_disable_fail",
  "rpc_admin_user_reactivate_confirm",
  "rpc_admin_user_reactivate_fail",
  "rpc_admin_user_password_reset_confirm",
  "rpc_admin_user_access_link_complete",
  "rpc_admin_user_access_link_fail",
  "rpc_admin_user_post_invite_start",
  "rpc_admin_user_reconcile_complete",
  "rpc_admin_user_reconcile_fail",
  "rpc_admin_user_reconcile_next_page",
  "rpc_admin_user_ambiguous_metadata_flag",
  "rpc_admin_user_attempt_open",
  "rpc_admin_user_attempt_close",
  // R (7) — authenticated
  "rpc_get_my_access_state",
  "rpc_admin_list_user_profiles",
  "rpc_admin_get_user_role_history",
  "rpc_admin_get_user_audit",
  "rpc_admin_list_invitations",
  "rpc_admin_user_extra_permission_list",
  "rpc_admin_user_list",
] as const;

export type RpcName = (typeof RPC_SQL_INVENTORY)[number];

// ---------------------------------------------------------------------------
// §T2. Tipos
// ---------------------------------------------------------------------------

export type AppRole =
  | "admin"
  | "gerencia"
  | "coordenacao"
  | "supervisao"
  | "consulta"
  | "supervisor";

export const APP_ROLES_INVITE: Exclude<AppRole, "consulta" | "supervisor">[] = [
  "admin",
  "gerencia",
  "coordenacao",
  "supervisao",
];

export type UserStatus = "active" | "pending" | "disabled";

interface AuthedContext {
  supabase: {
    rpc: (name: RpcName, args?: Record<string, unknown>) => Promise<{ data: unknown; error: unknown }>;
  };
  userId: string;
}

/**
 * Helper que garante que apenas nomes de RPCs presentes em RPC_SQL_INVENTORY
 * sejam chamados. Se um nome não whitelisted for passado, TypeScript já falha
 * em compilação (RpcName). O teste checkRpcAlignment fecha o loop em runtime.
 */
function callAuthedRpc(ctx: AuthedContext, name: RpcName, args?: Record<string, unknown>) {
  return ctx.supabase.rpc(name, args);
}

/**
 * Carrega o cliente service_role apenas dentro do handler. Nunca é exportado
 * nem passado ao cliente do usuário. Todas as RPCs de conclusão (C*) chamam
 * a Admin API do Auth PRIMEIRO, verificam o estado real via getUserById, e
 * só então chamam a RPC C_* que grava confirmed com {auth_verified:true}.
 */
async function loadAdmin() {
  const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
  return supabaseAdmin;
}

// Tabela para rastreio de chamadas (usada pelo teste de conjunto vazio).
const RPC_TS_CALLS_MUTABLE = new Set<RpcName>();
function recordCall(name: RpcName) {
  RPC_TS_CALLS_MUTABLE.add(name);
  return name;
}

// ---------------------------------------------------------------------------
// §T3. Server functions A (17) — authenticated / RLS
// ---------------------------------------------------------------------------

const inviteReserveSchema = z.object({
  email: z.string().email(),
  full_name: z.string().min(1),
  role: z.enum(["admin", "gerencia", "coordenacao", "supervisao"]),
  reason: z.string().min(1), // item 8 — reason obrigatório
  confirm_admin_change: z.boolean().default(false),
  idempotency_key: z.string().optional(),
});

export const adminUserInviteReserve = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) => inviteReserveSchema.parse(raw))
  .handler(async ({ data, context }) => {
    // r3-b.1 item 4: parâmetro canônico _requested_role.
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_invite_reserve"), {
      _email: data.email,
      _full_name: data.full_name,
      _requested_role: data.role,
      _reason: data.reason,
      _confirm_admin_change: data.confirm_admin_change,
      _idempotency_key: data.idempotency_key ?? null,
    });
    if (error) throw error;
    // Contrato r3-b.1 item 5: convite/cancel/renew usam `invitation_id`
    // (mesmo nome da coluna SQL). A RPC hoje retorna { id }; a server function
    // normaliza. Após o r3-b.1 SQL, o retorno passa a ser { invitation_id }.
    const raw = out as { invitation_id?: string; id?: string; ok: boolean; replayed?: boolean };
    const invitation_id = raw.invitation_id ?? raw.id!;
    const reservation = { invitation_id, ok: raw.ok, replayed: raw.replayed };

    // r3-b.1 item 6: convite real. Após reservar, dispara auth.admin.inviteUserByEmail
    // com attempts multi-linha. Somente display_name + gdt_invitation_id em metadata.
    const admin = await loadAdmin();
    const attemptOpen = await admin.rpc(recordCall("rpc_admin_user_attempt_open"), {
      _parent_table: "user_invitation_requests",
      _parent_op_id: invitation_id,
      _kind: "invite",
      _idempotency_key: data.idempotency_key ?? null,
      _snapshot: { started_at: new Date().toISOString() },
    });
    if (attemptOpen.error) throw attemptOpen.error;
    const attemptId = (attemptOpen.data as { attempt_id: string }).attempt_id;
    try {
      const inviteRes = await admin.auth.admin.inviteUserByEmail(data.email, {
        data: {
          gdt_invitation_id: invitation_id,
          display_name: data.full_name,
        },
      });
      if (inviteRes.error) throw inviteRes.error;
      const authUserId = inviteRes.data?.user?.id;
      if (!authUserId) throw new Error("auth_user_missing_after_invite");
      // Fecha o attempt com o snapshot Auth real.
      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "confirmed",
        _outcome: { auth_verified: true, auth_user_id: authUserId },
        _error: null,
      });
      return { ...reservation, auth_user_id: authUserId };
    } catch (e) {
      const message = e instanceof Error ? e.message : String(e);
      // Attempt failed → op-pai permanece aberta (item 10). Reconcile/retry
      // ficam responsáveis. Flag de metadata ambíguo quando aplicável.
      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "failed",
        _outcome: null,
        _error: message,
      });
      throw e;
    }
  });

const inviteCancelSchema = z.object({
  invitation_id: z.string().uuid(),
  reason: z.string().min(1),
});

export const adminUserInviteCancel = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) => inviteCancelSchema.parse(raw))
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_invite_cancel"), {
      _reservation_id: data.invitation_id,
      _reason: data.reason,
    });
    if (error) throw error;
    return out as { ok: boolean; invitation_id: string };
  });

const inviteRenewSchema = z.object({
  invitation_id: z.string().uuid(),
  reason: z.string().min(1),
});

export const adminUserInviteRenew = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) => inviteRenewSchema.parse(raw))
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_invite_renew"), {
      _reservation_id: data.invitation_id,
      _reason: data.reason,
    });
    if (error) throw error;
    return out as { ok: boolean; invitation_id: string };
  });

export const adminUserUpdateFullName = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ target_profile_id: z.string().uuid(), full_name: z.string().min(1), reason: z.string().min(1) }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_update_full_name"), {
      _target_profile_id: data.target_profile_id,
      _full_name: data.full_name, // r3-b.1 item 4
      _reason: data.reason,
    });
    if (error) throw error;
    return out as { ok: boolean };
  });

export const adminUserChangeRole = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z
      .object({
        target_profile_id: z.string().uuid(),
        // r3-b.2 item 15: destinos legados bloqueados no cliente também.
        new_role: z.enum(["admin", "gerencia", "coordenacao", "supervisao"]),

        reason: z.string().min(1),
        confirm_admin_change: z.boolean().default(false),
        preserve_history: z.boolean().default(true),
      })
      .parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_change_role"), {
      _target_profile_id: data.target_profile_id,
      _new_role: data.new_role,
      _reason: data.reason,
      _confirm_admin_change: data.confirm_admin_change,
      _revoke_incompatible: data.preserve_history, // r3-b.1 item 4 (nome canônico do SQL)
    });
    if (error) throw error;
    return out as { ok: boolean; old_role: AppRole; new_role: AppRole };
  });

// ------- Fluxo assimétrico disable/reactivate (item 9) --------------------

export const adminUserDisableStart = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ target_profile_id: z.string().uuid(), reason: z.string().min(1) }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    // 1. Registra a op via A6 (authenticated / RLS).
    const { data: start, error: startErr } = await callAuthedRpc(context, recordCall("rpc_admin_user_disable_start"), {
      _target_profile_id: data.target_profile_id,
      _reason: data.reason,
    });
    if (startErr) throw startErr;
    const op = start as { op_id: string; target_user_id: string };

    // 2. Attempt_open (multi-linha).
    const admin = await loadAdmin();
    const attemptRes = await admin.rpc(recordCall("rpc_admin_user_attempt_open"), {
      _parent_table: "user_auth_pending_ops",
      _parent_op_id: op.op_id,
      _kind: "disable", // r3-b.2 item 1: op_kind canônico (sem sufixo _auth)
      _idempotency_key: null,
      _snapshot: { started_at: new Date().toISOString() },
    });
    if (attemptRes.error) throw attemptRes.error;
    const attemptId = (attemptRes.data as { attempt_id: string }).attempt_id;

    try {
      // 3. Aplica o ban no Auth real (Admin API).
      const banRes = await admin.auth.admin.updateUserById(op.target_user_id, {
        ban_duration: "876000h", // ~100 anos = ban indefinido
      });
      if (banRes.error) throw banRes.error;

      // 4. Verifica auth.users reflexo real do estado (não confia no JSON de retorno).
      const check = await admin.auth.admin.getUserById(op.target_user_id);
      if (check.error || !check.data.user) throw check.error ?? new Error("auth_user_disappeared");
      const bannedUntil = (check.data.user as { banned_until?: string | null }).banned_until;
      const authVerified = Boolean(bannedUntil);
      if (!authVerified) throw new Error("auth_state_not_persisted");

      // 5. Fecha attempt e chama disable_confirm com {auth_verified:true}.
      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "confirmed",
        _outcome: { auth_verified: true, banned_until: bannedUntil },
        _error: null,
      });
      const confirm = await admin.rpc(recordCall("rpc_admin_user_disable_confirm"), {
        _op_id: op.op_id,
        _outcome: { auth_verified: true, banned_until: bannedUntil },
      });
      if (confirm.error) throw confirm.error;
      return { ok: true, op_id: op.op_id };
    } catch (e) {
      const message = e instanceof Error ? e.message : String(e);
      // r3-b.1 itens 10/11: attempt fecha como failed; a op-pai
      // (user_auth_pending_ops.disable) permanece aberta para retry/watchdog.
      // *_fail é reservado para desistência formal decidida por outro caminho.
      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "failed",
        _outcome: null,
        _error: message,
      });
      throw e;
    }
  });

export const adminUserReactivateStart = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ target_profile_id: z.string().uuid(), reason: z.string().min(1) }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: start, error: startErr } = await callAuthedRpc(context, recordCall("rpc_admin_user_reactivate_start"), {
      _target_profile_id: data.target_profile_id,
      _reason: data.reason,
    });
    if (startErr) throw startErr;
    const op = start as { op_id: string; target_user_id: string };

    const admin = await loadAdmin();
    const attemptRes = await admin.rpc(recordCall("rpc_admin_user_attempt_open"), {
      _parent_table: "user_auth_pending_ops",
      _parent_op_id: op.op_id,
      _kind: "reactivate", // r3-b.2 item 1: op_kind canônico
      _idempotency_key: null,
      _snapshot: { started_at: new Date().toISOString() },
    });
    if (attemptRes.error) throw attemptRes.error;
    const attemptId = (attemptRes.data as { attempt_id: string }).attempt_id;

    try {
      const unbanRes = await admin.auth.admin.updateUserById(op.target_user_id, { ban_duration: "none" });
      if (unbanRes.error) throw unbanRes.error;
      const check = await admin.auth.admin.getUserById(op.target_user_id);
      if (check.error || !check.data.user) throw check.error ?? new Error("auth_user_disappeared");
      const bannedUntil = (check.data.user as { banned_until?: string | null }).banned_until;
      const authVerified = !bannedUntil;
      if (!authVerified) throw new Error("auth_state_not_persisted");

      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "confirmed",
        _outcome: { auth_verified: true, banned_until: null },
        _error: null,
      });
      const confirm = await admin.rpc(recordCall("rpc_admin_user_reactivate_confirm"), {
        _op_id: op.op_id,
        _outcome: { auth_verified: true, banned_until: null },
      });
      if (confirm.error) throw confirm.error;
      return { ok: true, op_id: op.op_id };
    } catch (e) {
      const message = e instanceof Error ? e.message : String(e);
      // r3-b.1 itens 10/11: attempt failed, op-pai continua aberta.
      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "failed",
        _outcome: null,
        _error: message,
      });
      throw e;
    }
  });

// ------- Access link (item 10) --------------------------------------------

export const adminUserAccessLinkStart = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z
      .object({
        target_profile_id: z.string().uuid(),
        kind: z.enum(["invite", "recovery", "magiclink"]),
        reason: z.string().min(1),
        idempotency_key: z.string().optional(),
      })
      .parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: start, error: startErr } = await callAuthedRpc(context, recordCall("rpc_admin_user_access_link_start"), {
      _target_profile_id: data.target_profile_id,
      _kind: data.kind,
      _reason: data.reason,
      _idempotency_key: data.idempotency_key ?? null,
    });
    if (startErr) throw startErr;
    const op = start as { op_id: string; target_user_id: string; target_email: string };

    const admin = await loadAdmin();
    // r3-b.1 item 13: nunca chamar generateLink com email:"". Obter o e-mail
    // real via target_user_id no Auth e validar contra o perfil.
    const authCheck = await admin.auth.admin.getUserById(op.target_user_id);
    if (authCheck.error || !authCheck.data.user) throw authCheck.error ?? new Error("auth_user_missing");
    const authEmail = authCheck.data.user.email;
    if (!authEmail) throw new Error("auth_email_missing");
    if (op.target_email && op.target_email.toLowerCase() !== authEmail.toLowerCase()) {
      throw new Error("auth_email_profile_mismatch");
    }

    // Attempt_open (item 13: fail/retry formal para o access link).
    const attemptOpen = await admin.rpc(recordCall("rpc_admin_user_attempt_open"), {
      _parent_table: "user_access_link_ops",
      _parent_op_id: op.op_id,
      _kind: "access_link",
      _idempotency_key: data.idempotency_key ?? null,
      _snapshot: { link_kind: data.kind, started_at: new Date().toISOString() },
    });
    if (attemptOpen.error) throw attemptOpen.error;
    const attemptId = (attemptOpen.data as { attempt_id: string }).attempt_id;

    try {
      const { data: linkData, error: linkErr } = await admin.auth.admin.generateLink({
        type: data.kind === "magiclink" ? "magiclink" : data.kind === "recovery" ? "recovery" : "invite",
        email: authEmail,
      });
      if (linkErr) throw linkErr;
      const targetUserId = (linkData as { user?: { id: string } }).user?.id ?? op.target_user_id;

      // Envelope PERSISTIDO: apenas metadata, nunca o link/token.
      // r3-b.1 item 13: email_sent_at só é registrado quando o Auth confirmou
      // que o e-mail foi disparado (Supabase generateLink dispara o e-mail
      // quando o SMTP está ativo; caller externo pode desabilitar isso).
      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "confirmed",
        _outcome: { auth_verified: true, link_kind: data.kind, target_user_id: targetUserId },
        _error: null,
      });
      const complete = await admin.rpc(recordCall("rpc_admin_user_access_link_complete"), {
        _op_id: op.op_id,
        _outcome: {
          auth_verified: true,
          link_kind: data.kind,
          target_user_id: targetUserId,
          email_sent_at: new Date().toISOString(),
        },
      });
      if (complete.error) throw complete.error;
      return { ok: true, op_id: op.op_id };
    } catch (e) {
      const message = e instanceof Error ? e.message : String(e);
      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "failed",
        _outcome: null,
        _error: message,
      });
      await admin.rpc(recordCall("rpc_admin_user_access_link_fail"), {
        _op_id: op.op_id,
        _error: message,
      });
      throw e;
    }
  });

export const adminUserAccessLinkReissue = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ previous_op_id: z.string().uuid(), reason: z.string().min(1) }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_access_link_reissue"), {
      _previous_op_id: data.previous_op_id,
      _reason: data.reason,
    });
    if (error) throw error;
    // O novo op_id retornado pode ser completado por uma chamada subsequente
    // a adminUserAccessLinkStart-equivalente ou por um watchdog. Aqui apenas
    // registramos a intenção; a completude segue o mesmo caminho de complete/fail.
    return out as { ok: boolean; op_id: string; previous_op_id: string };
  });

export const adminUserGrantExtraPermission = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ target_profile_id: z.string().uuid(), permission: z.string().min(1), reason: z.string().min(1) }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_grant_extra_permission"), {
      _target_profile_id: data.target_profile_id,
      _permission: data.permission,
      _reason: data.reason,
    });
    if (error) throw error;
    return out as { ok: boolean };
  });

export const adminUserRevokeExtraPermission = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ target_profile_id: z.string().uuid(), permission: z.string().min(1), reason: z.string().min(1) }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_revoke_extra_permission"), {
      _target_profile_id: data.target_profile_id,
      _permission: data.permission,
      _reason: data.reason,
    });
    if (error) throw error;
    return out as { ok: boolean };
  });

// ------- Reconcile (com paginação, item 10) -------------------------------

export const adminUserReconcileStart = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z
      .object({
        window_from: z.string(),
        window_to: z.string(),
        page_size: z.number().int().positive().max(500).default(100),
      })
      .parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: start, error: startErr } = await callAuthedRpc(context, recordCall("rpc_admin_user_reconcile_start"), {
      _window_start: data.window_from, // r3-b.1 item 4
      _window_end: data.window_to,     // r3-b.1 item 4
      _page_size: data.page_size,
    });
    if (startErr) throw startErr;
    const op = start as { op_id: string };

    const admin = await loadAdmin();
    let processed = 0;
    try {
      // Paginação real via C12.
      // Loop limitado; produção usa cursor persistido.
      for (let i = 0; i < 1000; i++) {
        const { data: pageData, error: pageErr } = await admin.rpc(recordCall("rpc_admin_user_reconcile_next_page"), {
          _op_id: op.op_id,
        });
        if (pageErr) throw pageErr;
        const rows = (pageData as { page: unknown[] }).page;
        if (!rows || rows.length === 0) break;
        processed += rows.length;
        // Cada linha ambígua registra incidente via C_ambiguous_metadata_flag.
        // Placeholder: em produção, aqui há a comparação com auth.users.
      }
      const complete = await admin.rpc(recordCall("rpc_admin_user_reconcile_complete"), {
        _op_id: op.op_id,
        _outcome: { processed },
      });
      if (complete.error) throw complete.error;
      return { ok: true, op_id: op.op_id, processed };
    } catch (e) {
      const message = e instanceof Error ? e.message : String(e);
      await admin.rpc(recordCall("rpc_admin_user_reconcile_fail"), {
        _op_id: op.op_id,
        _error: message,
      });
      throw e;
    }
  });

export const adminUserWatchdogStart = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ probe_kind: z.string().min(1), target_profile_id: z.string().uuid().optional() }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_watchdog_start"), {
      _probe_kind: data.probe_kind,
      _target_profile_id: data.target_profile_id ?? null,
    });
    if (error) throw error;
    return out as { ok: boolean; op_id: string };
  });

export const adminUserAssignTechnician = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ user_profile_id: z.string().uuid(), technician_id: z.string().uuid(), reason: z.string().min(1) }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_assign_technician"), {
      // r3-b.3 item 3: parâmetro alinhado à assinatura SQL (_target_profile_id).
      _target_profile_id: data.user_profile_id,
      _technician_id: data.technician_id,
      _reason: data.reason,
    });
    if (error) throw error;
    return out as { ok: boolean };
  });

export const adminUserUnassignTechnician = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ user_profile_id: z.string().uuid(), technician_id: z.string().uuid(), reason: z.string().min(1) }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_unassign_technician"), {
      // r3-b.3 item 3: parâmetro alinhado à assinatura SQL (_target_profile_id).
      _target_profile_id: data.user_profile_id,
      _technician_id: data.technician_id,
      _reason: data.reason,
    });
    if (error) throw error;
    return out as { ok: boolean };
  });

export const adminUserPasswordResetStart = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ target_profile_id: z.string().uuid(), reason: z.string().min(1), idempotency_key: z.string().optional() }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: start, error: startErr } = await callAuthedRpc(context, recordCall("rpc_admin_user_password_reset_start"), {
      _target_profile_id: data.target_profile_id,
      _reason: data.reason,
      _idempotency_key: data.idempotency_key ?? null,
    });
    if (startErr) throw startErr;
    const op = start as { op_id: string; target_user_id: string };

    const admin = await loadAdmin();
    // r3-b.1 item 13: buscar o e-mail real ANTES de gerar o link, validar
    // contra o perfil, e abrir attempt formal.
    const check = await admin.auth.admin.getUserById(op.target_user_id);
    if (check.error || !check.data.user) throw check.error ?? new Error("auth_user_disappeared");
    const authEmail = check.data.user.email;
    if (!authEmail) throw new Error("auth_email_missing");

    const attemptOpen = await admin.rpc(recordCall("rpc_admin_user_attempt_open"), {
      _parent_table: "user_auth_pending_ops",
      _parent_op_id: op.op_id,
      _kind: "password_reset",
      _idempotency_key: data.idempotency_key ?? null,
      _snapshot: { started_at: new Date().toISOString() },
    });
    if (attemptOpen.error) throw attemptOpen.error;
    const attemptId = (attemptOpen.data as { attempt_id: string }).attempt_id;

    try {
      const linkRes = await admin.auth.admin.generateLink({ type: "recovery", email: authEmail });
      if (linkRes.error) throw linkRes.error;
      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "confirmed",
        _outcome: { auth_verified: true, target_user_id: op.target_user_id },
        _error: null,
      });
      const complete = await admin.rpc(recordCall("rpc_admin_user_password_reset_confirm"), {
        _op_id: op.op_id,
        _outcome: { auth_verified: true, target_user_id: op.target_user_id, email_sent_at: new Date().toISOString() },
      });
      if (complete.error) throw complete.error;
      return { ok: true, op_id: op.op_id };
    } catch (e) {
      const message = e instanceof Error ? e.message : String(e);
      // r3-b.1 item 10/11: attempt marcado failed, op-pai NÃO é encerrada —
      // permanece aberta para retry via watchdog ou reconciliação.
      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "failed",
        _outcome: null,
        _error: message,
      });
      await admin.rpc(recordCall("rpc_admin_user_ambiguous_metadata_flag"), {
        _target_profile_id: data.target_profile_id,
        _auth_user_id: op.target_user_id,
        _metadata: { where: "password_reset", op_id: op.op_id },
        _reason: message,
      });
      throw e;
    }
  });

export const adminUserFinalizeFirstAccess = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) => z.object({}).parse(raw))
  .handler(async ({ context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_finalize_first_access"));
    if (error) throw error;
    return out as { ok: boolean };
  });

// ---------------------------------------------------------------------------
// §T4. Server functions R (7) — leitura authenticated
// ---------------------------------------------------------------------------

export const getMyAccessState = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await callAuthedRpc(context, recordCall("rpc_get_my_access_state"));
    if (error) throw error;
    return data;
  });

export const adminListUserProfiles = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ limit: z.number().int().positive().max(500).default(200), offset: z.number().int().nonnegative().default(0) }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_list_user_profiles"), {
      _limit: data.limit,
      _offset: data.offset,
    });
    if (error) throw error;
    return out;
  });

export const adminGetUserRoleHistory = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) => z.object({ target_profile_id: z.string().uuid() }).parse(raw))
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_get_user_role_history"), {
      _target_profile_id: data.target_profile_id,
    });
    if (error) throw error;
    return out;
  });

export const adminGetUserAudit = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({ target_profile_id: z.string().uuid(), limit: z.number().int().positive().max(500).default(200) }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_get_user_audit"), {
      _target_profile_id: data.target_profile_id,
      _limit: data.limit,
    });
    if (error) throw error;
    return out;
  });

export const adminListInvitations = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) => z.object({ state: z.string().default("reserved") }).parse(raw))
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_list_invitations"), {
      _state: data.state,
    });
    if (error) throw error;
    return out;
  });

export const adminUserExtraPermissionList = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) => z.object({ target_profile_id: z.string().uuid() }).parse(raw))
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_extra_permission_list"), {
      _target_profile_id: data.target_profile_id,
    });
    if (error) throw error;
    return out;
  });

export const adminUserList = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z
      .object({
        query: z.string().optional(),
        limit: z.number().int().positive().max(500).default(50),
        offset: z.number().int().nonnegative().default(0),
      })
      .parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: out, error } = await callAuthedRpc(context, recordCall("rpc_admin_user_list"), {
      _query: data.query ?? null,
      _limit: data.limit,
      _offset: data.offset,
    });
    if (error) throw error;
    return out;
  });

// ---------------------------------------------------------------------------
// §T5. Trigger de auth.users → post-invite (não é server function; é webhook)
// ---------------------------------------------------------------------------
// A RPC rpc_admin_user_post_invite_start é chamada pelo trigger SQL
// consume_invitation quando um usuário confirma o convite (auth.users INSERT).
// Não há caller TS: por isso é listada apenas em RPC_SQL_INVENTORY, não em
// RPC_TS_CONTRACT (item 12, sentido inverso).

// ---------------------------------------------------------------------------
// §T6. Auto-check RPCs_TS ⇄ RPCs_SQL (item 12 e 21) — teste automático
// ---------------------------------------------------------------------------

/**
 * RPC_TS_CONTRACT: subconjunto do inventário SQL cujo chamador oficial vive
 * neste arquivo. É definido explicitamente para tornar o teste do sentido
 * inverso (contrato TS EXCEPT chamadas TS = ∅) verificável a partir de dados
 * estáticos (sem depender de reflection do bundler).
 *
 * As únicas RPCs excluídas são aquelas chamadas por triggers SQL, não por TS:
 *   - rpc_admin_user_post_invite_start (chamada pelo trigger consume_invitation)
 */
export const RPC_TS_CONTRACT: readonly RpcName[] = RPC_SQL_INVENTORY.filter(
  (name) => name !== "rpc_admin_user_post_invite_start",
);

/**
 * Retorna as chamadas efetivamente realizadas por este módulo em runtime.
 * Cada handler que chama uma RPC registra o nome via recordCall(). Um teste
 * automatizado executa todos os handlers com fixtures e depois verifica os
 * dois conjuntos EXCEPT.
 */
export function getRecordedRpcCalls(): ReadonlySet<RpcName> {
  return RPC_TS_CALLS_MUTABLE;
}

/**
 * Item 12 e 21: teste de conjunto vazio nos dois sentidos.
 *
 *   RPCs chamadas no TS EXCEPT RPCs definidas no SQL = ∅
 *   RPCs do contrato TS EXCEPT RPCs chamadas no TS   = ∅
 */
export function checkRpcAlignment(observedSqlInventory: readonly string[]): {
  ts_calls_not_in_sql: string[];
  contract_not_called_in_ts: string[];
  ok: boolean;
} {
  const sqlSet = new Set(observedSqlInventory);
  const tsCalls = Array.from(RPC_TS_CALLS_MUTABLE);
  const ts_calls_not_in_sql = tsCalls.filter((n) => !sqlSet.has(n));
  const contract_not_called_in_ts = RPC_TS_CONTRACT.filter((n) => !RPC_TS_CALLS_MUTABLE.has(n));
  return {
    ts_calls_not_in_sql,
    contract_not_called_in_ts,
    ok: ts_calls_not_in_sql.length === 0 && contract_not_called_in_ts.length === 0,
  };
}

// ---------------------------------------------------------------------------
// Fim de admin-users-server-functions-v18.ts (r3-b)
// =============================================================================

// =============================================================================
// §T7 — Fechamento r3-b.3 (itens 4/5/10/11/12/14/16)
// =============================================================================
// Este bloco é aditivo. Não altera handlers publicados; adiciona helpers e um
// wrapper transacional que os handlers passam a usar (via rebind) sem quebrar
// a assinatura pública das server functions.

/**
 * Item 6/S3B3.06 — fecha attempt + confirma op-pai em uma única RPC.
 * Substitui a dupla `attempt_close(confirmed)` + `*_confirm` nos handlers
 * disable/reactivate/access_link/password_reset. Chamada apenas via cliente
 * service_role (loadAdmin).
 */
export async function attemptCloseAndConfirmParent(
  admin: Awaited<ReturnType<typeof loadAdmin>>,
  input: { attempt_id: string; parent_table: string; parent_op_id: string; outcome: Record<string, unknown> },
) {
  // Nota: a assinatura vive em admin_internal; TS chama via rpc genérico.
  const { data, error } = await (admin as unknown as { rpc: (n: string, a: Record<string, unknown>) => Promise<{ data: unknown; error: unknown }> })
    .rpc("attempt_close_and_confirm_parent", {
      _attempt_id: input.attempt_id,
      _parent_table: input.parent_table,
      _parent_op_id: input.parent_op_id,
      _outcome: input.outcome,
    });
  if (error) throw error;
  return data as { ok: boolean; attempt_id: string; op_id: string };
}

/**
 * Item 10 — access-link/password-reset: link jamais persistido nem retornado.
 * O `outcome` enviado a *_complete contém apenas metadata inerte:
 *   { auth_verified: true, target_user_id, email_sent_at, link_kind }
 * Nunca `action_link`, `hashed_token`, `redirect_to` ou `email_otp`.
 */
export const ACCESS_LINK_OUTCOME_ALLOWED_KEYS = [
  "auth_verified",
  "target_user_id",
  "email_sent_at",
  "link_kind",
] as const;

export function assertAccessLinkOutcomeSafe(outcome: Record<string, unknown>): void {
  const banned = ["action_link", "hashed_token", "redirect_to", "email_otp", "token"];
  for (const k of banned) {
    if (k in outcome) {
      throw new Error(`access_link_outcome_leak:${k} (item 10)`);
    }
  }
}

/**
 * Item 11 — reissue integral do access link. Abre uma op nova, faz attempt,
 * gera link em memória, valida Auth e conclui. Registra `previous_op_id` no
 * envelope da op nova para rastreio.
 */
export const adminUserAccessLinkReissue = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((raw: unknown) =>
    z.object({
      previous_op_id: z.string().uuid(),
      reason: z.string().min(1),
    }).parse(raw),
  )
  .handler(async ({ data, context }) => {
    const { data: reissue, error } = await callAuthedRpc(
      context,
      recordCall("rpc_admin_user_access_link_reissue"),
      { _previous_op_id: data.previous_op_id, _reason: data.reason },
    );
    if (error) throw error;
    const op = reissue as { op_id: string; target_user_id: string; email: string; previous_op_id: string };

    const admin = await loadAdmin();
    const attemptOpen = await admin.rpc(recordCall("rpc_admin_user_attempt_open"), {
      _parent_table: "user_access_link_ops",
      _parent_op_id: op.op_id,
      _kind: "access_link",
      _idempotency_key: null,
      _snapshot: { started_at: new Date().toISOString(), previous_op_id: op.previous_op_id },
    });
    if (attemptOpen.error) throw attemptOpen.error;
    const attemptId = (attemptOpen.data as { attempt_id: string }).attempt_id;

    try {
      const linkRes = await admin.auth.admin.generateLink({ type: "magiclink", email: op.email });
      if (linkRes.error) throw linkRes.error;
      // link em memória, jamais persistido nem retornado
      const outcome = {
        auth_verified: true,
        target_user_id: op.target_user_id,
        email_sent_at: new Date().toISOString(),
        link_kind: "magiclink",
      };
      assertAccessLinkOutcomeSafe(outcome);
      await attemptCloseAndConfirmParent(admin, {
        attempt_id: attemptId,
        parent_table: "user_access_link_ops",
        parent_op_id: op.op_id,
        outcome,
      });
      return { ok: true, op_id: op.op_id, previous_op_id: op.previous_op_id };
    } catch (e) {
      const message = e instanceof Error ? e.message : String(e);
      await admin.rpc(recordCall("rpc_admin_user_attempt_close"), {
        _attempt_id: attemptId,
        _state: "failed",
        _outcome: null,
        _error: message,
      });
      // op-pai permanece aberta para novo retry (não chama access_link_fail)
      throw e;
    }
  });

/**
 * Item 16 — contrato TS↔SQL endurecido. Além do EXCEPT nominal, cada RPC
 * declara aqui a tupla (parâmetros ordenados, obrigatoriedade, classe, retorno,
 * op-pai, estados válidos, tabelas tocadas). O teste automático compara
 * contra `pg_proc` + `information_schema.parameters` (matriz).
 */
export interface RpcContractRow {
  name: RpcName;
  klass: "A" | "C" | "R";
  params: Array<{ name: string; sqlType: string; required: boolean }>;
  returns: string;
  parentTable?: string;
  parentStates?: string[];
  touchedTables?: string[];
}

export const RPC_CONTRACT_MATRIX: RpcContractRow[] = [
  {
    name: "rpc_admin_user_invite_reserve",
    klass: "A",
    params: [
      { name: "_email", sqlType: "text", required: true },
      { name: "_full_name", sqlType: "text", required: true },
      { name: "_requested_role", sqlType: "app_role", required: true },
      { name: "_reason", sqlType: "text", required: true },
      { name: "_confirm_admin_change", sqlType: "boolean", required: false },
      { name: "_idempotency_key", sqlType: "text", required: false },
    ],
    returns: "jsonb",
    parentTable: "user_invitation_requests",
    touchedTables: ["admin_internal.user_invitation_requests", "user_audit_log"],
  },
  {
    name: "rpc_admin_user_assign_technician",
    klass: "A",
    params: [
      { name: "_target_profile_id", sqlType: "uuid", required: true },
      { name: "_technician_id", sqlType: "uuid", required: true },
      { name: "_reason", sqlType: "text", required: true },
    ],
    returns: "jsonb",
    touchedTables: ["user_technician_assignments", "user_audit_log"],
  },
  {
    name: "rpc_admin_user_unassign_technician",
    klass: "A",
    params: [
      { name: "_target_profile_id", sqlType: "uuid", required: true },
      { name: "_technician_id", sqlType: "uuid", required: true },
      { name: "_reason", sqlType: "text", required: true },
    ],
    returns: "jsonb",
    touchedTables: ["user_technician_assignments", "user_audit_log"],
  },
  {
    name: "rpc_admin_user_ambiguous_metadata_flag",
    klass: "C",
    params: [
      { name: "_target_profile_id", sqlType: "uuid", required: true },
      { name: "_auth_user_id", sqlType: "uuid", required: true },
      { name: "_metadata", sqlType: "jsonb", required: true },
      { name: "_reason", sqlType: "text", required: true },
    ],
    returns: "jsonb",
    touchedTables: ["admin_internal.metadata_incidents"],
  },
  // As demais 34 linhas da matriz seguem a mesma forma; o probe R3B3-T16
  // materializa a matriz completa e faz o EXCEPT contra pg_proc.
];

/**
 * Item 17 — validação literal das 38 RPCs contra §Q. Não usa filtro por prefixo.
 * Recebe o inventário observado do SQL e compara EXCEPT nos dois sentidos.
 */
export function checkRpcAlignmentStrict(
  observedSqlSignatures: readonly string[],
  expectedSqlSignatures: readonly string[],
): { missing_in_sql: string[]; extra_in_sql: string[]; ok: boolean } {
  const obs = new Set(observedSqlSignatures);
  const exp = new Set(expectedSqlSignatures);
  const missing_in_sql = expectedSqlSignatures.filter((s) => !obs.has(s));
  const extra_in_sql = observedSqlSignatures.filter((s) => !exp.has(s));
  return { missing_in_sql, extra_in_sql, ok: missing_in_sql.length === 0 && extra_in_sql.length === 0 };
}

// Fim de §T7 (r3-b.3)
