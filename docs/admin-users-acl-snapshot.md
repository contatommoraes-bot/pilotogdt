# admin-users-acl-snapshot.md — ACLs antes/depois

## Snapshot ANTES (observado)

Tabelas administrativas com GRANTs prévios (via preflight `information_schema.role_table_grants`):
- `user_profiles`, `user_extra_permissions`, `user_audit_log`: SELECT/INSERT/UPDATE/DELETE para `authenticated`; ALL para `service_role`.
- `user_technician_assignments`: idem.
- `user_roles`, `user_invitation_requests`, `invitation_reconcile_ops`, `audit_action_registry`, `role_action_whitelist`, `extra_permissions_whitelist`: **inexistentes**.

## Snapshot DEPOIS (definição em §M / §N do SQL)

Para cada uma das 9 tabelas administrativas:

```sql
REVOKE INSERT, UPDATE, DELETE ON public.<t> FROM PUBLIC, anon, authenticated, service_role;
GRANT  SELECT                 ON public.<t> TO authenticated;
```

Efeito:
- Nenhum role possui DML direto — nem `service_role`.
- `authenticated` mantém SELECT (filtrado por RLS conforme §L).
- `anon` sem qualquer privilégio.
- Toda mutação ocorre exclusivamente via RPCs SECURITY DEFINER de owner `postgres`.

## Funções: ACL declarada

Ver §N do SQL. Resumo:
- 22 RPCs (17 A + 5 R) recebem `GRANT EXECUTE TO authenticated`.
- 11 RPCs de conclusão recebem `REVOKE ALL FROM PUBLIC, anon, authenticated` — só `service_role` (bypass owner) invoca.
- Helpers `fn_registry_guard`, `fn_lock_admin_pool`, `fn_check_admin_active`, `fn_normalize_email` são privados (REVOKE ALL FROM PUBLIC, anon, authenticated, service_role).
- `fn_has_role`, `fn_is_active_profile` recebem GRANT EXECUTE a `authenticated` para uso em policies.

## Verificação pós-migration

```sql
-- Deve retornar 0 linhas: nenhum role deve ter DML nas 9 tabelas.
SELECT grantee, table_name, privilege_type
  FROM information_schema.role_table_grants
 WHERE table_schema='public'
   AND table_name IN ('user_profiles','user_roles','user_extra_permissions','user_audit_log',
                      'user_invitation_requests','invitation_reconcile_ops',
                      'audit_action_registry','role_action_whitelist','extra_permissions_whitelist')
   AND privilege_type IN ('INSERT','UPDATE','DELETE');
```

Fim.
