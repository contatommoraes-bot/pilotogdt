# admin-users-first-access-audit-v18.md

## R1 — `rpc_get_my_access_state`

- STABLE, SECURITY DEFINER, owner postgres, search_path canônico.
- Único bootstrap para `pending`/`active`/`disabled`.
- Retorna `authenticated`, `has_profile`, `profile_id`, `auth_user_id`,
  `email`, `full_name`, `role`, `status`, `needs_first_access`, `is_blocked`,
  `block_reason` (só quando `disabled`), `first_access_admin_confirmed`,
  `generated_at`.

## A17 — `rpc_admin_user_finalize_first_access` (B6, B9)

Pré-condições, na ordem:
1. `auth.uid() NOT NULL`.
2. Perfil existe.
3. `status='active' AND first_access_completed_at NOT NULL` → **no-op idempotente**.
4. `status='pending'` (senão erro).
5. `auth.users` existe.
6. `email_confirmed_at NOT NULL`.
7. `encrypted_password <> ''`.
8. `banned_until IS NULL OR banned_until <= now()`.
9. Normalizar e comparar e-mail (`auth.email == user_profile.email`).
10. Role real em `user_roles`.
11. **Se role real = admin**: `lock_admin_pool()` + `first_access_admin_confirmed = TRUE`.
    Para outras roles, a flag é **ignorada**.

Efeito:
- `status='active'`, `first_access_completed_at=now()`.
- 1 INSERT em `user_audit_log` com action `user_first_access_completed`.

## Auditoria vs. promoção a Admin

- A17: `user_first_access_completed` (target = próprio perfil).
- A5 quando promove para admin: `user_role_changed` + atualiza
  `first_access_admin_confirmed = TRUE`. A confirmação é responsabilidade do
  A5, não do A17.

Fim.

---

## Revisão r2 — Emendas ao v18

### r2 — Ordem de locks (S7/S8)

A17 (`rpc_admin_user_finalize_first_access`) executa nesta ordem exata:

1. `PERFORM admin_internal.lock_admin_pool();` (advisory xact lock chave 738001).
2. `SELECT ... FROM user_profiles WHERE auth_user_id=auth.uid() FOR UPDATE;`
3. Validações (status pending, first_access_admin_confirmed se Admin — S6).
4. UPDATE status='active' + INSERT user_roles ON CONFLICT DO NOTHING.
5. INSERT user_audit_log 'user_first_access_finalized' (envelope válido).

Se a role real for Admin e `first_access_admin_confirmed=FALSE`, A17 falha com `insufficient_privilege`.
