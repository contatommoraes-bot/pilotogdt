# admin-users-acl-snapshot-v17.md

## Tabelas administrativas (13)

`user_profiles`, `user_roles`, `user_role_history`, `user_invitation_requests`,
`user_status_change_ops`, `user_auth_pending_ops`, `user_watchdog_ops`,
`user_access_link_ops`, `user_audit_log`, `user_extra_permissions`,
`audit_action_registry`, `role_action_whitelist`, `extra_permissions_whitelist`.

## ACL final (§M do SQL v17)

Para cada tabela acima:

- `REVOKE INSERT, UPDATE, DELETE ON <tbl> FROM PUBLIC, anon, authenticated, service_role`
- `GRANT SELECT ON <tbl> TO authenticated`

Consequências:

- **service_role não tem DML direto**. Toda escrita administrativa passa por
  RPCs SECURITY DEFINER com owner postgres e search_path fixo.
- `authenticated` só executa `SELECT` — governado por RLS (§L).
- `anon` não tem acesso a nenhuma tabela administrativa.

## ACL de EXECUTE (funções)

- Classe **A*** e **R***: `EXECUTE` a `authenticated` (por assinatura). (B7)
- Classe **C*** (`*_confirm`, `*_complete`, `_post_invite_start`,
  `_ambiguous_metadata_flag`): `EXECUTE` a `service_role` (B8). Nenhuma delas
  pode ser chamada por `authenticated` — bypass de RLS via SECURITY DEFINER não
  substitui essa barreira.

## Helpers em `admin_internal`

Schema não exposto via PostgREST:
- `REVOKE ALL ON SCHEMA admin_internal FROM PUBLIC, anon, authenticated`
- `GRANT USAGE ON SCHEMA admin_internal TO service_role` (para permitir que as
  RPCs em `public` chamem helpers ao executar como owner postgres).

Fim.
