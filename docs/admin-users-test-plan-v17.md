# admin-users-test-plan-v17.md

Testes críticos, todos vinculados diretamente às seções do
`docs/admin-users-migration-v17.sql`. Cada teste é bloqueante em §R.

## T1 — Assinaturas exatas de 33 RPCs (B22)

Fonte: `pg_proc` + `pg_get_function_identity_arguments`.
Lista completa (ordem A/C/R):

```
rpc_admin_user_invite_start(text,app_role,text)
rpc_admin_user_invite_mark_sent(uuid)
rpc_admin_user_invite_retry(uuid)
rpc_admin_user_invite_abandon_request(uuid,text)
rpc_admin_user_role_change(uuid,app_role,text)
rpc_admin_user_status_change_request(uuid,user_status,text)
rpc_admin_user_status_change_abandon_request(uuid,text)
rpc_admin_access_link_start(uuid)
rpc_admin_access_link_abandon_request(uuid,uuid)
rpc_admin_extra_permission_grant(uuid,text,text)
rpc_admin_extra_permission_revoke(uuid,text,text)
rpc_admin_invitation_reconcile_manual_start(uuid)
rpc_admin_user_watchdog_abandon_request(uuid,text)
rpc_admin_auth_pending_op_abandon_request(uuid,text)
rpc_admin_user_full_name_update(uuid,text)
rpc_admin_user_supersede_invite(uuid,app_role)
rpc_admin_user_finalize_first_access()
rpc_admin_invitation_complete(uuid,text,jsonb)
rpc_admin_invitation_reconcile_confirm(uuid,text,jsonb)
rpc_admin_user_invite_abandon_confirm(uuid)
rpc_admin_user_status_change_confirm(uuid)
rpc_admin_user_status_change_abandon_confirm(uuid)
rpc_admin_access_link_confirm(uuid,uuid)
rpc_admin_access_link_abandon_confirm(uuid,uuid)
rpc_admin_user_watchdog_confirm(uuid)
rpc_admin_auth_pending_op_confirm(uuid)
rpc_admin_invitation_reconcile_post_invite_start(uuid)
rpc_admin_invitation_ambiguous_metadata_flag(uuid,jsonb)
rpc_get_my_access_state()
rpc_admin_users_list()
rpc_admin_extra_permission_list(uuid)
rpc_admin_invitation_matrix()
rpc_admin_audit_recent(uuid,integer)
```

Falha se qualquer assinatura estiver ausente.

## T2 — Owner + search_path

Para toda função em `public.rpc_*`:
- `owner = postgres`
- `proconfig` contém `search_path=pg_catalog, public, admin_internal, pg_temp`

## T3 — ACL de EXECUTE

- Classe A*/R*: EXECUTE só a `authenticated`.
- Classe C*: EXECUTE só a `service_role`.
- PUBLIC/anon revogados em todas.

## T4 — Fluxo atômico (B2)

1. Chamar `rpc_admin_user_invite_start` → reserva.
2. INSERT em `auth.users` com `raw_user_meta_data.gdt_invitation_id` = id da reserva.
3. Uma transação depois:
   - reserva.state = 'completed';
   - user_profiles existe com status='pending' e invitation_id preenchido;
   - user_roles existe (UNIQUE(user_id));
   - user_audit_log tem 'user_invited'.

## T5 — A17 (B6)

- Auth sem email confirmado → EXCEPTION.
- Auth com senha vazia → EXCEPTION.
- Auth banido → EXCEPTION.
- Perfil não-pending → EXCEPTION.
- `first_access_admin_confirmed=false` → EXCEPTION.
- Caminho ok → status='active', `first_access_completed_at` preenchido, no-op idempotente na segunda chamada.

## T6 — A5 invariantes (B10)

- Autoalteração → EXCEPTION.
- Rebaixar último admin ativo → EXCEPTION.
- Destino supervisor/consulta → EXCEPTION.
- Promoção a admin marca `first_access_admin_confirmed=true`.
- Extras incompatíveis com destino são removidos.
- Histórico gravado em `user_role_history`.
- **Nenhum `DELETE FROM user_roles`** (B4).

## T7 — Access link (B15)

- Entrada apenas por `target_profile_id`.
- `action_link` nunca é escrito em coluna, log, snapshot ou payload RPC.
- Perfil `disabled` ou sem confirmação Admin → rejeitado.

## T8 — Ban/Unban real (B14)

- Alterar status para `disabled` invoca `auth.admin.updateUserById(..., { ban_duration })`.
- Alterar status para `active` chama `ban_duration: 'none'`.
- `user_auth_pending_ops` fica com estado `confirmed` depois.

## T9 — Reconciliação (B16)

- `auth_not_found` só se `SELECT count(*) FROM auth.users WHERE lower(email)=...` = 0.
- `ambiguous_metadata` cria linha em `metadata_incidents` e não altera reserva.
- `post_invite_failure`: ator lido de `invitation_reconcile_ops`, não do último audit.

## T10 — Registry guard (B18)

- INSERT em `user_audit_log` sem `mark_mutation_source` → EXCEPTION.
- UPDATE/DELETE em `user_audit_log` → EXCEPTION.
- Envelope > 10KB → EXCEPTION.
- Action fora do registry → EXCEPTION.

## T11 — Baselines críticos (B22)

Bloqueiam a transação, não são apenas WARNING:
- technicians = 56
- raw_attendances = 8.930
- operational_visits = 5.964
- operational_areas = 5

## T12 — Cinco UUIDs homologados

Verificar presença exata (lista em `admin-users-v17-manifest.md` §UUIDs).

## T13 — Policies (B21)

- Usuário `disabled` autenticado:
  - `SELECT * FROM user_profiles WHERE auth_user_id=auth.uid()` → 0 linhas.
  - `SELECT rpc_get_my_access_state()` → retorna estado com `is_blocked=true`.
- Usuário `pending`:
  - policy self read retorna 1 linha.
- Admin inativo (status<>'active'): policies admin negam.

Fim.
