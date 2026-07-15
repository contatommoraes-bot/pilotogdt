# admin-users-first-access-audit-v17.md

## R1 — `rpc_get_my_access_state`

- STABLE, SECURITY DEFINER, owner postgres, search_path canônico.
- Retorna somente o próprio registro do chamador (`auth.uid()`).
- Serve `pending`, `active`, `disabled` — único bootstrap para disabled (B21).
- Campos:
  - profile_id, auth_user_id, email, full_name
  - role (lida de `user_roles`, não de `user_profiles`)
  - status
  - needs_first_access = (status='pending')
  - is_blocked = (status='disabled')
  - block_reason (de `user_profiles.status_change_reason` quando `disabled`)
  - generated_at = now()

## A17 — `rpc_admin_user_finalize_first_access` (B6)

Pré-condições (todas obrigatórias, em ordem):
1. `auth.uid() IS NOT NULL`.
2. `auth.users` existe.
3. `email_confirmed_at IS NOT NULL`.
4. `encrypted_password <> ''` (senha não vazia).
5. `banned_until IS NULL OR banned_until <= now()`.
6. perfil existe, status='pending'.
7. role existe em `user_roles`.
8. `first_access_admin_confirmed = TRUE`.

Efeito:
- `status = 'active'`, `first_access_completed_at = now()`.
- INSERT em `user_audit_log` com action `user_first_access_completed` e
  envelope full.

No-op idempotente: se `status='active'` e `first_access_completed_at` já
preenchido → retorna `{ok:true, noop:true}` sem tocar em nada.

## Auditoria

Toda A17 gera exatamente um registro em `user_audit_log`. A auditoria de
promoção Admin fica em A5 (`user_role_changed`).

Fim.
