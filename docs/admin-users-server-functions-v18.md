# admin-users-server-functions-v18.md

Server functions TanStack (`createServerFn`, RLS via `requireSupabaseAuth`).
Nenhuma implementação autorizada. Documento inerte.

## `inviteUser`

1. `rpc_admin_user_invite_reserve(email, full_name, role, reason,
   confirm_admin_change, idempotency_key)`.
2. `supabaseAdmin.auth.admin.inviteUserByEmail(email, {
   data: { gdt_invitation_id: reservation_id, display_name } })`.
3. Se retornar timeout: aguardar `attempts` e chamar `reconcileWindow`
   com paginação (page_size=200, cursor `last_seen_created_at`).
4. Ao sucesso final: `rpc_admin_user_post_invite_start(reservation_id, auth_user_id)`.
5. Ao erro definitivo: `rpc_admin_user_invite_cancel(id, error_message)`.

## `banUser` / `unbanUser`

- `rpc_admin_user_ban_start(target_profile_id, reason, idempotency_key)`.
- `supabaseAdmin.auth.admin.updateUserById(target_user_id, { ban_duration: '876000h' })`.
- Sucesso → `rpc_admin_user_ban_confirm(op_id, outcome)`.
- Falha → `rpc_admin_user_ban_fail(op_id, error)`.

## `sendAccessLink`

- `rpc_admin_user_access_link_start(target_profile_id, kind, reason, idempotency_key)`.
- `supabaseAdmin.auth.admin.generateLink({ type, email })`.
- **O `action_link` retornado é entregue diretamente à UI admin** e **jamais**
  passa por RPC nem persiste. Payload de completion é apenas metadata (kind,
  expires_at, timestamp).
- `rpc_admin_user_access_link_complete(op_id, { kind, generated_at, expires_at })`.

## `resetPassword`

- `rpc_admin_user_password_reset_start(target_profile_id, reason, idempotency_key)`.
- `supabaseAdmin.auth.admin.generateLink({ type: 'recovery', email })`.
- `rpc_admin_user_password_reset_confirm(op_id, { kind:'recovery', at: now })`.

## `reconcileInvitations`

- `rpc_admin_user_reconcile_start(window_start, window_end, page_size)`.
- Loop paginado sobre `supabaseAdmin.auth.admin.listUsers({ page, perPage })`.
- Para cada `auth.users`: se metadata `gdt_invitation_id` ausente/malformado →
  `rpc_admin_user_ambiguous_metadata_flag(...)`. Se reserva `reserved` e
  usuário já existe → `rpc_admin_user_post_invite_start(reservation, auth_id)`.
- Retorno: `rpc_admin_user_reconcile_complete(op_id, { pages, users_seen,
  incidents, reconciled })` ou `rpc_admin_user_reconcile_fail(op_id, error)`.

## Erros, timeouts, retries

Todas as server functions implementam:
- `timeout_at` da op respeitado (default 5min);
- exponential backoff em 429/5xx do Auth Admin API;
- retries idempotentes via `idempotency_key`;
- abandono explícito: se timeout excedido, a próxima chamada com mesmo
  `idempotency_key` reabre o fluxo (replay).

Nenhum placeholder `getUserById('')`. Todo caminho de erro é auditado.

Fim.
