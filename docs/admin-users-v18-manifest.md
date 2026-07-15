# Manifesto v18 — Admin / Usuários, Perfis e Permissões

Pacote documental inerte sob `docs/`. Substitui v1..v17. Nenhum arquivo em
`supabase/migrations/` ou `src/` foi alterado.

## Arquivos entregues (17)

1. `docs/admin-users-v18-manifest.md` — este arquivo.
2. `docs/admin-users-v18-plan.md` — plano técnico, mapa dos 25 bloqueadores.
3. `docs/admin-users-migration-v18.sql` — SQL integral (33 RPCs, seeds,
   ALTER TABLE, triggers, policies, verificação de assinaturas).
4. `docs/admin-users-server-functions-v18.md` — server functions completas.
5. `docs/admin-users-role-baseline-v18.md` — matriz role×action congelada.
6. `docs/admin-users-role-decisions-v18.md` — decisões de role.
7. `docs/admin-users-extra-permissions-schema-v18.md` — whitelist de extras.
8. `docs/admin-users-policies-snapshot-v18.md` — policies antes/depois.
9. `docs/admin-users-acl-snapshot-v18.md` — ACL final (sem GRANT ALL).
10. `docs/admin-users-audit-registry-preview-v18.md` — 16 históricas + 21 novas.
11. `docs/admin-users-triggers-audit-v18.md` — triggers e ordem de instalação.
12. `docs/admin-users-unique-index-strategy-v18.md` — unicidades.
13. `docs/admin-users-first-access-audit-v18.md` — R1 + A17.
14. `docs/admin-users-admin-unconfirmed-v18.md` — comportamento admin não confirmado.
15. `docs/admin-users-baseline-check-v18.md` — 7 baselines + 5 UUIDs.
16. `docs/admin-users-test-plan-v18.md` — plano de testes.
17. `docs/admin-users-role-repair-v18.sql` — script inerte, isolado, sem referência
    na migration principal.

## Baselines (checkpoint 14/07/2026, congelados no §R do SQL)

| item | valor congelado |
|------|-----------------|
| technicians | 56 |
| raw_attendances | 8.930 |
| distinct attendance_hash | 8.930 |
| operational_visits | 5.964 |
| operational_areas | 5 |
| user_technician_assignments | 98 |
| addresses | 4.846 |

Snapshot operacional de `routes` (+1) e `route_waypoints` (+11) documentado
como atividade legítima, não relacionada ao pacote v18.

## Cinco UUIDs homologados

Literalmente presentes em §R do SQL — probes bloqueantes.

## Estado

- Nenhuma implementação autorizada.
- SQL não executado.
- Diff restrito a `docs/`.

Fim.
