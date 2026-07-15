# admin-users-policies-snapshot-v18.md

## Antes (4 policies pré-existentes — dropadas em §K)

- user_profiles: `Admins manage profiles`, `Users can read own profile`
- user_extra_permissions: `uep_select_self_or_admin`
- user_audit_log: `audit_management_read`

## Depois (§L)

Fonte única: `admin_internal.has_role` + `admin_internal.is_active_profile`.

- `user_profiles_self_read`: `auth_user_id=auth.uid() AND status IN ('active','pending')` → **disabled sem SELECT**.
- `user_profiles_admin_read`: admin ativo.
- `user_roles_self_read`: self ativo.
- `user_roles_admin_read`: admin ativo.
- `user_role_history_admin_read`: admin ativo (sem self).
- `user_extra_permissions_self_read`: self ativo.
- `user_extra_permissions_admin_read`: admin ativo.
- `user_audit_log_admin_read`: admin ativo.
- `user_status_change_ops`/`user_auth_pending_ops`/`user_watchdog_ops`/`user_access_link_ops`: admin ativo.
- `audit_action_registry`/`role_action_whitelist`/`extra_permissions_whitelist`: SELECT `true` (referência).

## Bootstrap

R1 (`rpc_get_my_access_state`) é o **único** caminho para `pending`/`disabled`.
Nenhuma policy SELECT direta os alcança.

## Admin ativo

Toda RPC administrativa exige `has_role(uid,'admin') AND is_active_profile(uid)`.
A5 exige adicionalmente `first_access_admin_confirmed` quando promove para admin.

Fim.

---

## Revisão r2 — Emendas ao v18

### r2 — Policies (S15)

- `user_profiles_self_read` reduzida a `status='active'`. **pending e disabled não têm SELECT direto**; único bootstrap é R1.
- Toda policy administrativa exige `has_role(uid,'admin') AND is_active_profile(uid) AND first_access_admin_confirmed=TRUE`.
- Whitelists (`role_action_whitelist`, `extra_permissions_whitelist`) e `audit_action_registry` deixam de ter SELECT `true`: passam a exigir `is_active_profile(uid)` (disabled sem leitura).
