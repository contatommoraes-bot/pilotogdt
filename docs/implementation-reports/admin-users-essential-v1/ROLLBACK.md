# Admin Essencial v1-r2 — Rollback

Nenhuma migration, SQL, DDL ou DML foi aplicado ao banco nesta rodada.

## Frontend / adaptador
Reverter os arquivos abaixo para a versão anterior a r2:
- `src/lib/api/admin-essential-users.functions.ts`
- `src/lib/api/user-management.functions.ts`
- `src/pages/UserManagement.tsx`
- `src/pages/AdminUsersEssential.tsx`

## Documental
Reverter o arquivo `docs/migrations/20260721120000_admin_essential_v1_rpcs.sql`
para o estado anterior. Como não foi aplicado, o banco permanece intocado.

## Se algum dia forem aplicadas
Para desfazer as três RPCs em um ambiente onde a migration tenha sido
executada:

```sql
DROP FUNCTION IF EXISTS public.rpc_admin_essential_change_role(uuid, text, text);
DROP FUNCTION IF EXISTS public.rpc_admin_essential_disable_user(uuid, text);
DROP FUNCTION IF EXISTS public.rpc_admin_essential_reactivate_user(uuid, text);
```

Nenhuma tabela é criada ou alterada pela migration; portanto não há
`DROP TABLE` ou reverso de `ALTER TABLE` a executar.
