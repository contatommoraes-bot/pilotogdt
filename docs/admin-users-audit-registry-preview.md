# admin-users-audit-registry-preview.md — actions inventariadas

## Fonte 1: `SELECT DISTINCT action FROM user_audit_log` (executado)

```
access_link_generated
downtime_code_updated
extra_permission_granted
extra_permission_revoked
profile_role_changed
profile_status_changed
technician_activated
technician_admin_updated
technician_assigned
technician_base_address_admin_changed
technician_base_address_op_changed
technician_coordinator_changed
technician_deactivated
technician_reactivated
technician_supervisor_changed
technician_unassigned
```
Total: **16 actions** já em uso.

## Fonte 2: `pg_get_functiondef` — grep por `'.into.*user_audit_log'` e `'action ='`

Funções que emitem auditoria: `fn_audit_user_profile_changes`, `fn_audit_user_technician_assignment` (triggers); server functions listadas em `admin-users-triggers-audit.md`.

## Fonte 3: busca no repositório (`rg "user_audit_log" src/`)

Ocorrências:
- `src/lib/api/downtime-codes.functions.ts` → `downtime_code_updated`
- `src/lib/api/admin-technicians.functions.ts` → todas as `technician_*`
- `src/lib/api/user-management.functions.ts` (versão atual) → `access_link_generated`
- Nenhuma emissão fora dessas funções.

## Fonte 4: novas actions do bloco Usuários (v16)

Listadas em §O do SQL. **21 novas actions.**

## Consolidado (37 no registry após v16)

Módulos:
- `tecnicos`: 10 actions.
- `downtime`: 1 action.
- `usuarios`: 26 actions (5 preexistentes + 21 novas).

## Guard só é instalado depois do seed

§Q.1 do SQL executa `CREATE TRIGGER trg_registry_guard` **após** §O. Isso garante que:
- o seed do registry roda sem gatilhar o próprio guard;
- em produção, qualquer emissão fora do registry é rejeitada;
- retirar o guard é `DROP TRIGGER trg_registry_guard ON public.user_audit_log` — reversão trivial.

Fim.
