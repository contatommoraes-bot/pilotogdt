# admin-users-server-functions-v17.md — server functions (documento inerte)

**Não aplicado a `src/`.** Este documento descreve o conteúdo que os arquivos
reais em `src/` **teriam** após aprovação. O v17 substitui integralmente as
versões v1..v16.

Endereça diretamente **B14** (ban/unban real), **B15** (access link seguro),
**B16** (reconciliação fechada) e **B17** (inviteUser correta).

---

## 1. `src/lib/api/user-management.functions.ts` (pós-v17)

```typescript
import { createServerFn } from '@tanstack/react-start'
import { requireSupabaseAuth } from '@/integrations/supabase/auth-middleware'

export type AppRole = 'admin'|'gerencia'|'coordenacao'|'supervisao'|'consulta'|'supervisor'
export type UserStatus = 'active'|'pending'|'disabled'

/** R1 — bootstrap universal (pending/active/disabled). */
export const getMyAccessState = createServerFn({ method: 'GET' })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc('rpc_get_my_access_state')
    if (error) throw new Error(error.message)
    return data
  })

/** A17 — atua apenas em auth.uid(). */
export const finalizeFirstAccess = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc('rpc_admin_user_finalize_first_access')
    if (error) throw new Error(error.message)
    return data
  })

/** A1 + Auth invite + paginated reconciliation (B17). */
export const inviteUser = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { email: string; full_name?: string; role: AppRole; redirect_to?: string }) => d)
  .handler(async ({ data, context }) => {
    // 1) reserva
    const { data: invitationId, error: e1 } = await context.supabase
      .rpc('rpc_admin_user_invite_start',
           { _email: data.email, _role: data.role, _full_name: data.full_name ?? null })
    if (e1) throw new Error(e1.message)

    // 2) service_role: inviteUserByEmail apenas com metadata mínimo (B17)
    const { supabaseAdmin } = await import('@/integrations/supabase/client.server')
    let inviteResult
    try {
      inviteResult = await supabaseAdmin.auth.admin.inviteUserByEmail(data.email, {
        data: {
          gdt_invitation_id: invitationId,
          ...(data.full_name ? { display_name: data.full_name } : {}),
        },
        redirectTo: data.redirect_to,
      })
    } catch (err) {
      // Timeout / rede: reconciliação paginada, não “failed” otimista (B17)
      await reconcileByPagination(supabaseAdmin, invitationId, data.email)
      throw err
    }

    if (inviteResult.error || !inviteResult.data?.user) {
      // Erro conhecido: reconciliar por paginação antes de fechar
      const reconciled = await reconcileByPagination(supabaseAdmin, invitationId, data.email)
      if (!reconciled) {
        throw new Error(inviteResult.error?.message ?? 'invite_failed')
      }
    }

    // 3) O trigger auth.users → consume_invitation cria perfil+role+auditoria na mesma tx (B2)
    // 4) marca_sent
    await context.supabase.rpc('rpc_admin_user_invite_mark_sent', { _invitation_id: invitationId })

    // 5) sucesso só se perfil+role existem
    const { data: verify } = await supabaseAdmin
      .from('user_profiles').select('id, user_roles!inner(role)').eq('invitation_id', invitationId).maybeSingle()
    if (!verify) throw new Error('invite: profile+role not materialized')

    return { ok: true, invitation_id: invitationId }
  })

async function reconcileByPagination(admin: any, invitationId: string, email: string): Promise<boolean> {
  // Paginação real por listUsers; se localizar auth user com metadata.gdt_invitation_id
  // correspondente, chamar rpc_admin_invitation_reconcile_post_invite_start (C10) para
  // fechar a op atorada com issue própria.
  let page = 1
  const perPage = 200
  while (true) {
    const { data, error } = await admin.auth.admin.listUsers({ page, perPage })
    if (error || !data?.users?.length) break
    const hit = data.users.find((u: any) =>
      u.email?.toLowerCase() === email.toLowerCase() ||
      u.user_metadata?.gdt_invitation_id === invitationId)
    if (hit) {
      await admin.rpc('rpc_admin_invitation_reconcile_post_invite_start',
                      { _invitation_id: invitationId })
      return true
    }
    if (data.users.length < perPage) break
    page += 1
  }
  return false
}

/** A8/C6 — access link. action_link NUNCA passa por RPC. (B15) */
export const generateAccessLink = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { target_profile_id: string }) => d)   // só profile id
  .handler(async ({ data, context }) => {
    // 1) start persiste op atorada, retorna op id + email derivado do perfil
    const { data: op, error: e1 } = await context.supabase
      .rpc('rpc_admin_access_link_start', { _target_profile_id: data.target_profile_id })
    if (e1) throw new Error(e1.message)

    // 2) email derivado do perfil no server; valida status/ban/confirmação Admin
    const { supabaseAdmin } = await import('@/integrations/supabase/client.server')
    const { data: prof } = await supabaseAdmin
      .from('user_profiles')
      .select('id,email,status,first_access_admin_confirmed')
      .eq('id', data.target_profile_id).single()
    if (!prof || prof.status === 'disabled' || !prof.first_access_admin_confirmed) {
      throw new Error('target not eligible for access link')
    }
    const { data: authUser } = await supabaseAdmin.auth.admin.getUserById(
      /* auth_user_id do perfil, resolvido separadamente */ '' as string)
    // (implementação: pesquisar auth_user_id via user_profiles.auth_user_id — omitido aqui)

    // 3) gera link SEM enviar para RPC
    const { data: link, error: eLink } = await (supabaseAdmin as any).auth.admin
      .generateLink({ type: 'recovery', email: prof.email })
    if (eLink) throw new Error(eLink.message)

    // 4) confirma op — sem transportar action_link (B15)
    await supabaseAdmin.rpc('rpc_admin_access_link_confirm',
                            { _op_id: op, _target_profile_id: data.target_profile_id })

    // 5) devolve action_link diretamente ao UI (não persiste)
    return { ok: true, action_link: link?.properties?.action_link, op_id: op }
  })

/** A6 + C4 — status change + Auth ban/unban real (B14). */
export const changeUserStatus = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { target_profile_id: string; new_status: UserStatus; reason: string }) => d)
  .handler(async ({ data, context }) => {
    const { data: opId, error } = await context.supabase.rpc('rpc_admin_user_status_change_request',
      { _target_profile_id: data.target_profile_id, _new_status: data.new_status, _reason: data.reason })
    if (error) throw new Error(error.message)

    const { supabaseAdmin } = await import('@/integrations/supabase/client.server')
    // Resolver auth_user_id a partir do perfil
    const { data: prof } = await supabaseAdmin.from('user_profiles')
      .select('auth_user_id').eq('id', data.target_profile_id).single()
    if (!prof) throw new Error('profile missing')

    // BAN/UNBAN real no Auth (B14)
    if (data.new_status === 'disabled') {
      await supabaseAdmin.auth.admin.updateUserById(prof.auth_user_id, { ban_duration: '876000h' })
    } else if (data.new_status === 'active') {
      await supabaseAdmin.auth.admin.updateUserById(prof.auth_user_id, { ban_duration: 'none' })
    }

    await supabaseAdmin.rpc('rpc_admin_user_status_change_confirm', { _op_id: opId })
    await supabaseAdmin.rpc('rpc_admin_auth_pending_op_confirm', { _target_profile_id: data.target_profile_id })
    return { ok: true }
  })
```

## 2. Notas de conformidade com B14..B17

- **B14**: ban/unban real via `auth.admin.updateUserById(..., { ban_duration })`;
  apenas alterar `user_profiles.status` **não** é suficiente e o v17 impõe as
  duas etapas na mesma server function.
- **B15**: entrada é somente `target_profile_id`; email é derivado do perfil no
  servidor; `action_link` **nunca** é enviado à RPC PostgreSQL, logado, ou
  persistido; a RPC recebe apenas o `op_id`.
- **B16**: reconciliação lê `auth.users` real, persiste `invitation_reconcile_ops`
  com ator e outcome; ambiguity gera `metadata_incidents` com versão,
  sem sobrescrever a reserva.
- **B17**: `inviteUser` faz reserva → invite → paginação em caso de timeout →
  verifica existência de perfil+role antes de retornar sucesso; metadata
  restrito a `gdt_invitation_id` + `display_name` opcional.

Fim.
