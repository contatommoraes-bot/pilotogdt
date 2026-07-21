# Admin Essencial v1-r1 — Rollback

## Migration
A migration `docs/migrations/20260721120000_admin_essential_v1_rpcs.sql` NÃO
foi aplicada. Se for aplicada e precisar ser revertida:

```sql
DROP FUNCTION IF EXISTS public.rpc_admin_essential_change_role(uuid, text, text);
DROP FUNCTION IF EXISTS public.rpc_admin_essential_disable_user(uuid, text);
DROP FUNCTION IF EXISTS public.rpc_admin_essential_reactivate_user(uuid, text);
```

Nenhuma tabela, coluna, policy, trigger ou índice é criado/alterado; o rollback
é limitado às três funções acima. Auditoria já registrada em
`user_audit_log` permanece — ela é histórica e não deve ser removida.

## Frontend / Backend TS
Reverter os seguintes arquivos ao estado anterior a r1:
- `src/lib/api/admin-essential-users.functions.ts`
- `src/lib/api/user-management.functions.ts` (restaurar aceite de `role`/`status` em `updateUserProfile`)
- `src/pages/UserManagement.tsx` (restaurar `Select` de role e botões Ativar/Desativar)
- `src/pages/AdminUsersEssential.tsx`
- `src/components/AppSidebar.tsx` (remover item `/admin-users`)

Como o adaptador é aditivo e não modifica dados persistidos por si só, o
rollback do TS é seguro sem ação adicional no banco.
