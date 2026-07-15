# admin-users-role-baseline-v18.md

Matriz `role × action` congelada. Diff vs. checkpoint operacional = ∅.

| role         | count |
|--------------|:-----:|
| admin        | 17    |
| gerencia     | 16    |
| coordenacao  | 13    |
| supervisao   | 8     |
| supervisor   | 8     |
| consulta     | 0     |

## Admin (17)

manage_users, manage_roles, manage_status, manage_invitations,
manage_access_links, manage_auth, manage_extra_permissions,
manage_technicians, manage_downtime_codes, manage_service_groups,
manage_operational_areas, manage_routes, manage_consolidated_routes,
manage_imports, view_audit_log, view_analytics, manage_assignments.

## Gerência (16)

Idêntico a Admin **sem** `manage_auth`.

## Coordenação (13)

manage_technicians, manage_downtime_codes, manage_operational_areas,
manage_routes, manage_consolidated_routes, manage_imports, view_analytics,
manage_assignments, view_routes, view_technicians, view_operational_areas,
view_downtime_codes, view_consolidated_routes.

Coordenação **mantém** `manage_operational_areas` e **não** possui
`manage_service_groups`.

## Supervisão / Supervisor legado (8 cada)

view_routes, view_technicians, view_operational_areas, view_downtime_codes,
view_consolidated_routes, view_analytics, view_assignments, view_my_operation.

## Consulta (0)

Nenhuma ação. Acesso somente via R1 para bootstrap.

Fim.
