# admin-users-triggers-audit.md — inventário de triggers

## Triggers preexistentes (preflight `pg_trigger`)

| trigger | tabela | função | preservado no v16 |
|---|---|---|---|
| trg_user_profiles_updated_at | user_profiles | (touch updated_at) | ✓ |
| trg_uta_updated_at | user_technician_assignments | idem | ✓ |
| trg_audit_user_profile | user_profiles | fn_audit_user_profile_changes | ✓ |
| trg_audit_uta | user_technician_assignments | fn_audit_user_technician_assignment | ✓ |

O v16 **não altera** nenhum trigger preexistente.

## Trigger criado pelo v16

| trigger | tabela | função | ordem |
|---|---|---|---|
| trg_registry_guard | user_audit_log | fn_registry_guard | BEFORE INSERT OR UPDATE FOR EACH ROW |

Instalado **apenas em §Q.1**, depois do seed §O — evita rejeitar auditorias legítimas durante o seed.

## Emissores de `user_audit_log` inventariados

- **Trigger** `fn_audit_user_profile_changes` — emite `profile_role_changed`, `profile_status_changed` a partir de UPDATE em `user_profiles`.
- **Trigger** `fn_audit_user_technician_assignment` — emite `technician_*` actions da tabela `user_technician_assignments`.
- **Server functions atuais** (`src/lib/api/*.functions.ts`) — grep aponta emissões diretas de:
  - `downtime_code_updated` (em `downtime-codes.functions.ts`)
  - `access_link_generated` (em `user-management.functions.ts` atual)
  - `extra_permission_granted`, `extra_permission_revoked` via RPC `rpc_admin_extra_permission_set`
- **v16** adiciona todas as actions listadas em §O.

Consolidado no `audit_action_registry` (§O do SQL). Fora do registry ⇒ INSERT rejeitado pelo guard.

## Verificação pós-migration

```sql
SELECT DISTINCT action FROM public.user_audit_log
 EXCEPT
SELECT action FROM public.audit_action_registry;
-- Esperado: 0 linhas.
```

Fim.
