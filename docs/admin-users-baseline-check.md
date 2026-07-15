# admin-users-baseline-check.md — preflight de baselines

## Queries executadas

```sql
SELECT (SELECT count(*) FROM public.technicians)         AS technicians,
       (SELECT count(*) FROM public.raw_attendances)     AS raw_attendances,
       (SELECT count(*) FROM public.operational_visits)  AS operational_visits,
       (SELECT count(*) FROM public.routes)              AS routes,
       (SELECT count(*) FROM public.route_waypoints)     AS route_waypoints,
       (SELECT count(*) FROM public.user_profiles)       AS user_profiles,
       (SELECT count(*) FROM public.operational_areas)   AS operational_areas;
```

## Resultado observado

| tabela | valor |
|---|---|
| technicians | 56 |
| raw_attendances | 8930 |
| operational_visits | 5964 |
| routes | 135 |
| route_waypoints | 1118 |
| user_profiles | 11 |
| operational_areas | 5 |

## Divergências vs baseline §0 do v15

- `routes`: v15=134 vs atual=135 (+1). Consistente com uso normal de roteirização.
- `route_waypoints`: v15=1107 vs atual=1118 (+11). Consistente.

Nenhum dos deltas altera o desenho do bloco Usuários. O v16 **não bloqueia** por essas variações. As três baselines críticas (`technicians`, `raw_attendances`, `operational_visits`) permanecem exatamente iguais.

## UUIDs preservados

Os 5 UUIDs canônicos de perfis existentes:
```
5c56e1e6-b54c-499c-a25d-4ff391fdbe27  admin/active
6e88dd0f-8674-4d75-888c-c9d59746148d  admin/active
3219cd6a-3d5c-402b-90bf-385595999596  coordenacao/active
d577a719-525d-47ac-b056-1aaa06f6e524  supervisao/active
249fe367-f8f0-4975-8409-a38ca63a2fdf  coordenacao/active
```
(11 perfis totais; distribuição completa em `admin-users-role-baseline.md`.)

## Query de comprovação pós-migration

Ver §Q.3 de `admin-users-migration.sql`. Divergência em `technicians`/`raw_attendances`/`operational_visits` gera `RAISE WARNING`; qualquer alteração acidental é visível no log.

Fim.
