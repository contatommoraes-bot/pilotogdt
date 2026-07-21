# Admin Essencial v1-r2 — Migration documental

Arquivo: `docs/migrations/20260721120000_admin_essential_v1_rpcs.sql`.
**NÃO aplicada.** Nenhum SQL, DDL ou DML foi executado no banco nesta
rodada.

## Escopo
Cria apenas três funções SECURITY DEFINER:
- `public.rpc_admin_essential_change_role(_target_profile_id, _new_role, _reason)`;
- `public.rpc_admin_essential_disable_user(_target_profile_id, _reason)`;
- `public.rpc_admin_essential_reactivate_user(_target_profile_id, _reason)`.

Sem alteração de tabelas consolidadas. Sem `user_roles`. Sem convites.
Sem ban/unban em `auth.users`. Sem retries/watchdog/reconciliação.

## Endurecimento
- `SET search_path = pg_catalog, public, pg_temp` (fechado).
- Advisory lock transacional `pg_advisory_xact_lock(738001)` **antes** de
  qualquer `FOR UPDATE`.
- Ordem inegociável em cada RPC:
  1. validar `auth.uid()` e parâmetros simples;
  2. `pg_advisory_xact_lock(738001)`;
  3. carregar perfil do ator por `auth_user_id` com `FOR UPDATE`;
  4. reconfirmar `role='admin' AND status='active'` sob o lock;
  5. carregar alvo por `id` com `FOR UPDATE`;
  6. máquina de estados → proteção do admin pool → `UPDATE` → auditoria.

## Máquina de estados fechada
- `change_role`: novo == atual → no-op (`same_role`); demais transições
  permitidas entre roles atribuíveis; bloqueia perda do último admin ativo.
- `disable`: `active|pending → disabled`; `disabled → disabled` = no-op
  (`already_disabled`); outros → `status_transition_invalid`.
- `reactivate`: `disabled → active`; `active → active` = no-op
  (`already_active`); `pending → active` **proibido**
  (`reactivate_transition_forbidden`); outros → `status_transition_invalid`.

## Proteção do Admin Pool
Se o alvo é `admin` + `active` e a operação removeria essa combinação
(`change_role` para role ≠ admin OU `disable`), a RPC conta admins ativos
sob o lock. Com `count <= 1`, aborta com `admin_pool_would_be_empty`.

## Contrato de retorno
```
{
  "ok": true,
  "noop": <bool>,
  "reason_code": <null | "same_role" | "already_disabled" | "already_active">,
  "target_profile_id": <uuid | null>,
  "before": <null | { "role": <text> } | { "status": <text> }>,
  "after":  <null | { "role": <text> } | { "status": <text> }>
}
```

## Grants
`REVOKE EXECUTE ... FROM PUBLIC, anon` seguido de
`GRANT EXECUTE ... TO authenticated` para as três RPCs.
