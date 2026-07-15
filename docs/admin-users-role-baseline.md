# admin-users-role-baseline.md — perfis atuais

Preflight observado (SELECT id, role, status, has_auth FROM user_profiles):

| id | role | status | has_auth |
|---|---|---|---|
| 5c56e1e6-b54c-499c-a25d-4ff391fdbe27 | admin | active | t |
| 538f998c-4972-4da6-add8-2efae489cf5d | consulta | disabled | t |
| 6e88dd0f-8674-4d75-888c-c9d59746148d | admin | active | t |
| 3219cd6a-3d5c-402b-90bf-385595999596 | coordenacao | active | t |
| 3f6bb13e-6e71-40bc-96e5-3d0a36b4c928 | supervisor | active | t |
| f60e02d4-98ce-4706-aaa7-fa8d217eba20 | supervisor | active | t |
| b9b8c224-0121-45db-a3b0-348ef2ba5168 | supervisor | disabled | t |
| d577a719-525d-47ac-b056-1aaa06f6e524 | supervisao | active | t |
| 12ff0389-b47a-442c-8ad2-0deb0acc6bed | coordenacao | active | t |
| 8d3aec6c-986d-4b6a-9922-f83590828364 | supervisao | active | t |
| 249fe367-f8f0-4975-8409-a38ca63a2fdf | coordenacao | active | t |

## Distribuição

| role | count | notas |
|---|---|---|
| admin | 2 | active |
| gerencia | 0 | — |
| coordenacao | 3 | active |
| supervisao | 2 | active |
| supervisor | 3 | 2 active + 1 disabled (legado) |
| consulta | 1 | disabled |

Todos os 11 perfis têm `auth_user_id` preenchido — nenhum "órfão".

## Regularização de "usuários sem role"

**Preflight não encontrou usuários sem role.** Todos possuem role no enum `app_role`.

O arquivo `docs/admin-users-role-repair.sql` registra explicitamente que nenhuma reparação é necessária no momento da geração do v16. Ele existe apenas como formato aprovado; se surgir necessidade futura, será revisado individualmente antes de qualquer execução.

## Impacto do backfill §P.1 do SQL

`user_roles` receberá exatamente 11 linhas (1:1 com `user_profiles.auth_user_id + role`), incluindo `supervisor` legado. O idempotence é garantido por `NOT EXISTS`.

Fim.
