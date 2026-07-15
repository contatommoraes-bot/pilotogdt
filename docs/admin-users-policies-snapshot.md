# admin-users-policies-snapshot.md — policies antes/depois

## ANTES (preflight `pg_policies`)

```
user_audit_log        | audit_management_read       | SELECT | authenticated | is_management(auth.uid())
user_extra_permissions| uep_select_self_or_admin    | SELECT | authenticated | is_admin OR self
user_profiles         | Admins manage profiles      | ALL    | authenticated | is_admin(auth.uid())
user_profiles         | Users can read own profile  | SELECT | authenticated | auth_user_id=auth.uid() OR is_admin
```

Nenhuma policy em `user_technician_assignments`, `user_roles` (não existe), etc.

## Substituição declarada em §K/§L do SQL

**DROP (§K):**
```sql
DROP POLICY IF EXISTS "Admins manage profiles"      ON public.user_profiles;
DROP POLICY IF EXISTS "Users can read own profile"  ON public.user_profiles;
DROP POLICY IF EXISTS "audit_management_read"       ON public.user_audit_log;
DROP POLICY IF EXISTS "uep_select_self_or_admin"    ON public.user_extra_permissions;
```

**CREATE (§L):** 12 policies novas, todas `FOR SELECT TO authenticated`. Ver SQL.
- `user_profiles`: `_self_read` + `_admin_read`.
- `user_roles`: `_self_read` (bloqueia disabled) + `_admin_read`.
- `user_extra_permissions`: `_self_read` (bloqueia disabled) + `_admin_read`.
- `user_audit_log`: `audit_management_read_v16` (só management ativo).
- `user_invitation_requests`, `invitation_reconcile_ops`: admin-only.
- `audit_action_registry`, `role_action_whitelist`, `extra_permissions_whitelist`: read-all authenticated (dados de referência não-sensíveis).

## Nenhuma policy antiga permanece

`DROP POLICY IF EXISTS` cobre todas as 4 policies preexistentes. Nada com `FOR ALL` ou `is_admin` permissivo sobrevive.

## Nenhuma policy de INSERT/UPDATE/DELETE

Como DML é revogado (§M), não há necessidade nem sentido em policies de mutação — o guardrail é DDL, não RLS.

## Rollback

Para reverter policies (sem uso real ainda):
```sql
DROP POLICY IF EXISTS user_profiles_self_read ON public.user_profiles;
DROP POLICY IF EXISTS user_profiles_admin_read ON public.user_profiles;
-- ...para cada policy do §L
CREATE POLICY "Admins manage profiles" ON public.user_profiles
  FOR ALL TO authenticated USING (is_admin(auth.uid())) WITH CHECK (is_admin(auth.uid()));
CREATE POLICY "Users can read own profile" ON public.user_profiles
  FOR SELECT TO authenticated USING (auth_user_id=auth.uid() OR is_admin(auth.uid()));
CREATE POLICY audit_management_read ON public.user_audit_log
  FOR SELECT TO authenticated USING (is_management(auth.uid()));
CREATE POLICY uep_select_self_or_admin ON public.user_extra_permissions
  FOR SELECT TO authenticated
  USING (is_admin(auth.uid()) OR EXISTS (SELECT 1 FROM public.user_profiles p
         WHERE p.id=user_extra_permissions.user_profile_id AND p.auth_user_id=auth.uid()));
```

Fim.
