# admin-users-role-baseline-v17.md

Matriz role × action **congelada**. Diff vs. checkpoint operacional homologado
para ações vigentes = ∅. Contagem por role é consequência, não critério.

## Coordenação — set exato

Coordenação **mantém**:
- manage_operational_areas
- manage_downtime_codes
- manage_technicians
- view_reports
- assign_technicians
- read_all_routes
- manage_route_publication
- manage_route_notes
- manage_daily_routes
- run_consolidation
- manage_service_group_membership (participação, não CRUD)
- view_audit_recent
- view_own_team

Coordenação **não** possui `manage_service_groups` (CRUD de grupos é
exclusivo de gerência).

## Matriz completa (17 actions operacionais congeladas)

| action                          | admin | gerencia | coordenacao | supervisao | supervisor(legado) | consulta |
|---------------------------------|:-----:|:--------:|:-----------:|:----------:|:------------------:|:--------:|
| manage_users                    |   ✓   |          |             |            |                    |          |
| invite_user                     |   ✓   |    ✓     |             |            |                    |          |
| change_user_role                |   ✓   |          |             |            |                    |          |
| change_user_status              |   ✓   |    ✓     |             |            |                    |          |
| view_audit_recent               |   ✓   |    ✓     |      ✓      |     ✓      |         ✓          |          |
| manage_service_groups           |   ✓   |    ✓     |             |            |                    |          |
| manage_operational_areas        |   ✓   |    ✓     |      ✓      |            |                    |          |
| manage_downtime_codes           |   ✓   |    ✓     |      ✓      |            |                    |          |
| manage_technicians              |   ✓   |    ✓     |      ✓      |     ✓      |         ✓          |          |
| assign_technicians              |   ✓   |    ✓     |      ✓      |     ✓      |         ✓          |          |
| read_all_routes                 |   ✓   |    ✓     |      ✓      |     ✓      |         ✓          |          |
| manage_route_publication        |   ✓   |    ✓     |      ✓      |            |                    |          |
| manage_route_notes              |   ✓   |    ✓     |      ✓      |     ✓      |         ✓          |          |
| manage_daily_routes             |   ✓   |    ✓     |      ✓      |            |                    |          |
| run_consolidation               |   ✓   |    ✓     |      ✓      |            |                    |          |
| import_attendances              |   ✓   |    ✓     |             |            |                    |          |
| grant_extra_permission          |   ✓   |          |             |            |                    |          |

Contagens (consequência):
- admin: 17
- gerencia: 12
- coordenacao: 10 (inclui `manage_operational_areas`, sem `manage_service_groups`)
- supervisao: 6
- supervisor(legado): 6
- consulta: 0

Fim.
