# admin-users-audit-registry-preview-v18.md

Registry global de actions do `user_audit_log`. **37 actions** — 16 históricas
reais + 21 novas. Guard anexado **após** o seed (§P).

## 16 históricas reais

user_profile_created, user_profile_updated, user_role_granted, user_role_revoked,
user_status_changed, user_extra_permission_granted, user_extra_permission_revoked,
user_technician_assignment_created, user_technician_assignment_removed,
user_invited, user_first_access, user_password_reset_requested, user_disabled,
user_enabled, user_full_name_updated, user_manual_reconcile.

Nenhum `legacy_probe_action_placeholder` (removido em v18).

## 21 novas

user_invitation_reserved, user_invitation_cancelled, user_invitation_renewed,
user_role_changed, user_status_change_requested, user_ban_requested,
user_ban_confirmed, user_ban_failed, user_unban_requested,
user_unban_confirmed, user_unban_failed, user_password_reset_confirmed,
user_access_link_requested, user_access_link_generated, user_access_link_failed,
user_post_invite_started, user_reconcile_started, user_reconcile_completed,
user_reconcile_failed, user_metadata_incident_flagged,
user_first_access_completed, user_watchdog_started.

## Envelope full (§B `envelope_valid`)

- `reason` string obrigatória.
- `before` / `after` JSONB (podem ser NULL).
- `changed_fields` TEXT[] obrigatório.
- Tamanho ≤ 10KB serializado.
- Profundidade ≤ 6.
- `target_profile_id` obrigatório para actions com `requires_target = TRUE`.
- Autoria: `actor_profile_id` sempre populado por `admin_internal.current_profile_id()`.

## Guards

`trg_registry_guard` (valida action no registry, envelope, target obrigatório).
`trg_mutation_source_guard` (bloqueia UPDATE/DELETE; INSERT exige
`mark_mutation_source()` na mesma transação).

Fim.

---

## Revisão r2 — Emendas ao v18

### r2 — Inventário corrigido (S17)

Total real: **38 actions** (16 históricas + 22 novas), não 37.

Actions dos módulos legados que devem constar no registry:

- `manage_operational_areas.create`, `.update`, `.delete`
- `manage_downtime_codes.create`, `.update`, `.delete`
- `manage_service_groups.create`, `.update`, `.delete`
- `manage_technicians.create`, `.update`, `.delete`
- `manage_user_technician_assignments.grant`, `.revoke`

Envelope validado por `admin_internal.envelope_valid` (S20): reason 3–500, before/after obrigatórios, changed_fields array ≤ 20, tamanho ≤ 10KB, profundidade ≤ 6. Autoria e target validados no `registry_guard` (S16).
