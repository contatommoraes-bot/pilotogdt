# admin-users-triggers-audit-v18.md

## Ordem de instalação (§N, §P do SQL v18)

1. Redefinir `trg_audit_user_profile_fn` — chama `mark_mutation_source()`
   antes de qualquer INSERT em `user_audit_log`.
2. Redefinir `trg_audit_uta_fn` (análogo).
3. Seed do `audit_action_registry` (37 actions).
4. Anexar `trg_registry_guard` em `user_audit_log`.
5. Anexar `trg_mutation_source_guard` em `user_audit_log`.

Nessa ordem, todo INSERT em audit — inclusive os produzidos por triggers
históricos — passa pela marcação de origem e pelo registry guard.

## Triggers ativos após a migration

| trigger | tabela | quando | função |
|---------|--------|--------|--------|
| `trg_user_profiles_updated_at` | user_profiles | BEFORE UPDATE | update_updated_at_column |
| `trg_audit_user_profile` | user_profiles | AFTER I/U/D | trg_audit_user_profile_fn (v18) |
| `trg_uta_updated_at` | user_technician_assignments | BEFORE UPDATE | update_updated_at_column |
| `trg_audit_uta` | user_technician_assignments | AFTER I/U/D | trg_audit_uta_fn (v18) |
| `trg_mirror_user_profiles_role` | user_roles | AFTER I/U OF role | mirror_user_profiles_role |
| `trg_user_role_history_append_only` | user_role_history | BEFORE U/D | deny_mutation |
| `trg_on_auth_user_created` | auth.users | AFTER INSERT | consume_invitation |
| `trg_registry_guard` | user_audit_log | BEFORE INSERT | registry_guard |
| `trg_mutation_source_guard` | user_audit_log | BEFORE I/U/D | mutation_source_guard |

Fim.

---

## Revisão r2 — Emendas ao v18

### r2 — Adaptação de emissores históricos (S18)

Incluídos DENTRO da migration (§S18) via `CREATE OR REPLACE TRIGGER`, chamando `admin_internal.mark_mutation_source()` antes de qualquer INSERT em user_audit_log:

- `trg_audit_user_profile`, `trg_audit_uta_fn`,
- `trg_audit_user_role`, `trg_audit_user_role_history`,
- `trg_audit_user_extra_permission`,
- `trg_audit_downtime_code`, `trg_audit_service_group`,
- `trg_audit_operational_area`, `trg_audit_technician`.

**S19**: guards `deny_mutation()` plantados também nas tabelas-fonte (user_profiles, user_roles, user_role_history, user_extra_permissions, ops-tables). Marker é transacional (variável de sessão vinculada a `txid_current()`), automaticamente descartado no fim da transação.
