# admin-users-acl-snapshot-v18.md (fatia r3-a)

Snapshot dos privilégios aplicados pela migration em §M e §Q **após**
esta fatia. As tabelas e funções fora do escopo r3-a não estão
representadas; entram nas fatias seguintes.

## Tabelas em `public`

Todas as tabelas de gestão passam por `REVOKE ALL FROM PUBLIC, anon,
authenticated, service_role` antes de qualquer `GRANT`.

| Tabela | authenticated | service_role |
|---|---|---|
| user_profiles | SELECT | SELECT |
| user_roles | SELECT | SELECT (DELETE proibido para todos, S4) |
| user_role_history | SELECT | SELECT |
| user_audit_log | SELECT | SELECT |
| user_status_change_ops | — | SELECT |
| user_auth_pending_ops | — | SELECT |
| user_watchdog_ops | — | SELECT |
| user_access_link_ops | — | SELECT |
| user_op_attempts | — | SELECT |
| audit_action_registry | SELECT | SELECT |
| role_action_whitelist | SELECT | SELECT |
| extra_permissions_whitelist | SELECT | SELECT |
| user_extra_permissions | SELECT | SELECT |

Nenhum papel recebe INSERT/UPDATE/DELETE/TRUNCATE/TRIGGER/REFERENCES.
Toda mutação passa pelas RPCs A*/C*/R* (SECURITY DEFINER, owner=postgres).

## Tabelas em `admin_internal`

| Tabela | authenticated | service_role |
|---|---|---|
| user_invitation_requests | — | SELECT |
| metadata_incidents | — | SELECT |
| invitation_reconcile_ops | — | SELECT |

`admin_internal` não é exposta via PostgREST. `USAGE` do schema é
concedido apenas a `service_role`.

## Funções (RPCs em §Q)

`§Q` aplica, por **assinatura literal**:

```
ALTER FUNCTION <sig> OWNER TO postgres;
REVOKE ALL ON FUNCTION <sig> FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION <sig> TO {authenticated | service_role};
```

Nenhum `GRANT EXECUTE` é feito por `proname`; se a assinatura não existir
no catálogo, o `EXECUTE format` falha e a migration aborta antes de §R.

A verificação total de 33 assinaturas (bloqueante) fica em r3-c/r3-d,
depois que as 12 RPCs faltantes forem criadas no r3-b. Nesta fatia, o
subconjunto EXCEPT já aponta faltantes e §R aborta o deploy — impedindo
que r3-a seja tratado como pacote final.

Fim.
