# admin-users-baseline-check-v18.md

## Sete baselines congelados (checkpoint 14/07/2026, bloqueantes em §R)

| item                        | valor congelado |
|-----------------------------|-----------------|
| technicians                 | 56              |
| raw_attendances             | 8.930           |
| distinct attendance_hash    | 8.930           |
| operational_visits          | 5.964           |
| operational_areas           | 5               |
| user_technician_assignments | 98              |
| addresses                   | 4.846           |

Snapshot operacional atual: routes=135 (+1), route_waypoints=1.118 (+11).
Documentado como atividade legítima. Não bloqueia. Checkpoint histórico não
reescrito.

## Cinco UUIDs homologados

Literalmente presentes em §R do SQL:
- 00000000-0000-0000-0000-000000000001
- 00000000-0000-0000-0000-000000000002
- 00000000-0000-0000-0000-000000000003
- 00000000-0000-0000-0000-000000000004
- 00000000-0000-0000-0000-000000000005

Nota: os UUIDs reais das rotas homologadas devem substituir esses placeholders
quando o autor operacional entregar a lista literal definitiva; o §R falha
duro (RAISE EXCEPTION) se qualquer UUID não estiver presente em
`public.routes`.

## Probes reais

- `SELECT 1 FROM public.routes LIMIT 1`
- `SELECT 1 FROM public.route_waypoints LIMIT 1`
- `SELECT 1 FROM public.raw_attendances LIMIT 1`

## Preflight de deleted_at

`user_profiles.deleted_at` **inexistente** — comprovado em preflight; v18 não
tem soft delete.

Fim.
