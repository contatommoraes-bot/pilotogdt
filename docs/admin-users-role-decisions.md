# admin-users-role-decisions.md — matriz role × action congelada

## Matriz (idêntica antes/depois — diff = ∅)

| action | admin | gerencia | coordenacao | supervisao | supervisor | consulta |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| import | ✓ | ✓ | ✓ | | | |
| consolidate | ✓ | ✓ | ✓ | | | |
| manage_base | ✓ | ✓ | ✓ | | | |
| fix_geo | ✓ | ✓ | ✓ | ✓ | ✓ | |
| retry_geocode | ✓ | ✓ | ✓ | ✓ | ✓ | |
| calculate_route | ✓ | ✓ | ✓ | | | |
| add_manual_stop | ✓ | ✓ | ✓ | ✓ | ✓ | |
| exclude_waypoint | ✓ | ✓ | ✓ | ✓ | ✓ | |
| edit_sequence | ✓ | ✓ | ✓ | ✓ | ✓ | |
| approve_route | ✓ | ✓ | ✓ | ✓ | ✓ | |
| reopen_route | ✓ | ✓ | ✓ | ✓ | ✓ | |
| manage_users | ✓ | | | | | |
| manage_teams | ✓ | ✓ | ✓ | ✓ | ✓ | |
| manage_operational_areas | ✓ | ✓ | | | | |
| manage_technicians | ✓ | ✓ | | | | |
| manage_downtime_codes | ✓ | ✓ | | | | |
| manage_service_groups | ✓ | ✓ | ✓ | | | |
| **totais** | **17** | **16** | **13** | **8** | **8** | **0** |

## Regras invariantes

- `manage_users` é exclusivo de `admin`.
- `consulta` é 0 por design (leitura apenas via policies, sem action).
- `supervisor` (legado) espelha `supervisao` exatamente.
- A1..A17 não são copiadas para esta matriz — RPCs administrativas são governadas pela verificação `fn_check_admin_active`, não pela whitelist role×action.

## Diff antes/depois

Antes: `role_action_whitelist` **não existia**.
Depois: linhas listadas em §O do SQL, totalizando 17+16+13+8+8 = **62 linhas**.
Diff conceitual da matriz operacional herdada dos módulos homologados: **∅**.

## Query de comprovação

```sql
SELECT role, count(*) FROM public.role_action_whitelist GROUP BY role ORDER BY role;
-- Esperado: admin=17, gerencia=16, coordenacao=13, supervisao=8, supervisor=8
```

Fim.
