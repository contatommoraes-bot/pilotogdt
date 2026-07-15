# admin-users-baseline-check-v17.md

Queries read-only executadas em preflight. **Nenhuma altera dados.**

```sql
-- baselines críticos (bloqueantes em §R)
SELECT count(*) FROM public.technicians;         -- esperado: 56
SELECT count(*) FROM public.raw_attendances;     -- esperado: 8.930
SELECT count(*) FROM public.operational_visits;  -- esperado: 5.964
SELECT count(*) FROM public.operational_areas;   -- esperado: 5

-- snapshot operacional (informativo)
SELECT count(*) FROM public.routes;              -- checkpoint 134 | snapshot 135 (+1)
SELECT count(*) FROM public.route_waypoints;     -- checkpoint 1.107 | snapshot 1.118 (+11)

-- coluna deleted_at (B contrato #6): ausente
SELECT column_name FROM information_schema.columns
 WHERE table_schema='public' AND table_name='user_profiles' AND column_name='deleted_at';
-- resultado esperado: 0 linhas.

-- registry cobre actions históricas
SELECT DISTINCT action FROM public.user_audit_log
EXCEPT
SELECT action FROM public.audit_action_registry;
-- resultado esperado após seed: 0 linhas.

-- policies pré-existentes
SELECT tablename, policyname FROM pg_policies
 WHERE schemaname='public'
   AND tablename IN ('user_profiles','user_extra_permissions','user_audit_log');
-- esperado: 4 policies (as dropadas em §K).
```

## Interpretação

- Baselines críticos: identidade exata com checkpoint 14/07/2026.
- `routes`/`route_waypoints`: variação natural entre janelas de snapshot;
  documentada e **não** é bloqueadora pois é atividade operacional legítima
  fora do escopo do bloco de usuários.
- `deleted_at`: coluna comprovadamente ausente → v17 não tem lógica de soft
  delete.

Fim.
