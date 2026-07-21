# Admin Essencial v1-r1 — Test Results

## Verificações estáticas

### Typecheck (`bunx tsgo --noEmit`)
- Status: **OK** (sem erros).

### Busca por caminhos de contorno das novas RPCs
- `rg "\.update\(" src/lib/api/ src/pages/ | grep -iE "role|status"` retorna
  apenas `geocoding.functions.ts:827` (`geocoding_status: 'pending'`),
  não relacionado a `user_profiles`.
- `rg "supabaseAdmin.*user_profiles" src/` retorna apenas
  `user-management.functions.ts:190` — que agora aplica somente `full_name`.

### Uso de service_role no adaptador Admin Essencial
- `admin-essential-users.functions.ts` importa `supabaseAdmin` apenas para
  leitura (`listEssentialUsers`); todas as mutações vão pelas RPCs
  `SECURITY DEFINER` via `context.supabase`.

## Probes SQL — ver `POST_APPLY_PROBES.sql`
Nenhum probe foi executado; migration não foi aplicada.

## Notas
- `has_role`, `is_admin`, `is_management` inspecionados via `pg_get_functiondef`;
  todos exigem `p.status = 'active'`. Nenhum patch necessário.
- `ProfileGate` já centraliza o bloqueio de `disabled`/`pending`.
