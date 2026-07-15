# admin-users-policies-snapshot-v17.md — policies antes/depois (v17)

## ANTES (preflight)

```
user_audit_log        | audit_management_read      | SELECT | authenticated | is_management(auth.uid())
user_extra_permissions| uep_select_self_or_admin   | SELECT | authenticated | is_admin OR self
user_profiles         | Admins manage profiles     | ALL    | authenticated | is_admin(auth.uid())
user_profiles         | Users can read own profile | SELECT | authenticated | auth_user_id=auth.uid() OR is_admin
```

As 4 policies são **explicitamente dropadas** em §K do SQL v17.

## DEPOIS (§L do SQL v17)

Fonte única de verdade: `admin_internal.has_role` + `admin_internal.is_active_profile`.
Nenhuma policy referencia `public.is_admin` ou `public.is_management` (B9).

### user_profiles
- `user_profiles_self_read` (SELECT authenticated):
  `auth_user_id = auth.uid() AND status IN ('active','pending')` → **disabled sem SELECT** (B21).
- `user_profiles_admin_read` (SELECT authenticated): admin ativo.

### user_roles (nova; B3)
- `user_roles_self_read`: `user_id = auth.uid() AND is_active_profile`. Disabled bloqueado.
- `user_roles_admin_read`: admin ativo.

### user_role_history (nova; B3)
- `user_role_history_admin_read`: admin ativo. Sem policy self.

### user_extra_permissions
- `user_extra_permissions_self_read`: self + status='active'. Disabled bloqueado.
- `user_extra_permissions_admin_read`: admin ativo.

### user_audit_log
- `user_audit_log_admin_read`: admin ativo. Bootstrap de usuário passa por R1 (não SELECT direto).

### Reservas e ops (5 tabelas)
- Apenas admin ativo lê. Todas as escritas passam por RPC SECURITY DEFINER
  (DML revogado em §M do SQL).

### Referência (registry/whitelists)
- SELECT true para `audit_action_registry`, `role_action_whitelist`,
  `extra_permissions_whitelist` — dados de referência não sensíveis.

## Bootstrap (B21)

R1 (`rpc_get_my_access_state`) é o **único** caminho para pending/disabled
obterem estado próprio. Nenhuma policy SELECT direta os alcança.

Fim.
