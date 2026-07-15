# admin-users-acl-snapshot-v18.md

## Tabelas administrativas em `public` (12)

user_profiles, user_roles, user_role_history, user_extra_permissions,
user_audit_log, user_status_change_ops, user_auth_pending_ops,
user_watchdog_ops, user_access_link_ops, audit_action_registry,
role_action_whitelist, extra_permissions_whitelist.

## ACL final (§M do SQL v18)

Para cada tabela:

```
REVOKE ALL ON public.<t> FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.<t> TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.<t> TO service_role;
```

- `service_role` **não recebe** TRUNCATE / TRIGGER / REFERENCES.
- `anon` sem acesso a nenhuma tabela administrativa.
- Toda escrita administrativa passa por RPC SECURITY DEFINER.

## admin_internal

- `REVOKE ALL ON SCHEMA admin_internal FROM PUBLIC, anon, authenticated`;
- `GRANT USAGE ON SCHEMA admin_internal TO service_role`;
- `user_invitation_requests`: `GRANT SELECT, INSERT, UPDATE TO service_role`.

## EXECUTE nas 33 RPCs

- Classe A* (17) e R* (5): `GRANT EXECUTE ... TO authenticated`.
- Classe C* (11): `GRANT EXECUTE ... TO service_role` (nunca authenticated).
- ACL aplicada **somente** à lista literal de 33 assinaturas (§Q). Não afeta
  outras funções `rpc_*` do banco.

Fim.

---

## Revisão r2 — Emendas ao v18

### r2 — ACL endurecida

- **S13**: `REVOKE INSERT, UPDATE, DELETE, TRUNCATE, TRIGGER, REFERENCES ON ALL TABLES IN SCHEMA public FROM service_role`. Mantido apenas SELECT nas tabelas de gestão listadas em §S13 + EXECUTE das RPCs C*.
- **S14**: ACL é aplicada por **assinatura completa** (pg_proc.oid::regprocedure), não por proname. Loop §Q corrigido.
- **service_role** perde qualquer capacidade de escrever direto em user_profiles, user_roles, user_role_history, user_audit_log e ops-tables. Toda escrita passa por RPC C* com envelope validado.
