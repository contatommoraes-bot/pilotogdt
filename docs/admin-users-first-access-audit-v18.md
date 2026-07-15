# admin-users-first-access-audit-v18.md (fatia r3-a)

Auditoria do fluxo de primeiro acesso após a fatia r3-a.

## Ordem canônica em A17 (S8)

`public.rpc_admin_user_finalize_first_access` executa, nesta ordem:

1. `IF v_uid IS NULL THEN RAISE 'auth_required'` — check de sessão.
2. `PERFORM admin_internal.lock_admin_pool()` — `pg_advisory_xact_lock(738001)`
   adquirido **antes** de qualquer row lock. Impede corrida com A5, A9 e
   com o próprio A17 concorrente sobre outro Admin.
3. `SELECT ... FROM public.user_profiles WHERE auth_user_id=v_uid FOR UPDATE`
   — só depois do advisory lock.
4. Validações de estado (`status='pending'`, Auth completo, e-mail
   consistente, role atribuída).
5. Se `role='admin'`: exige `first_access_admin_confirmed=TRUE`. Sem essa
   flag, aborta com `admin_first_access_not_confirmed`.
6. `mark_mutation_source()` + `UPDATE user_profiles` para
   `status='active', first_access_completed_at=now()`.
7. `INSERT INTO user_audit_log` com `actor_user_id=auth.uid()` e
   `actor_profile_id=v_profile.id` (autoria completa).

O §R desta fatia inclui probe estática garantindo que a posição do
identificador `lock_admin_pool` no corpo da função é menor que a posição
de `FOR UPDATE`.

## Propagação de `first_access_admin_confirmed` (S6)

`admin_internal.consume_invitation()` — trigger `AFTER INSERT ON auth.users`:

- Cria perfil `status='pending'`.
- Cria `user_roles` com a role reservada.
- **Se** `v_res.requested_role='admin' AND v_res.confirm_admin_change=TRUE`,
  faz `UPDATE user_profiles SET first_access_admin_confirmed=TRUE` no
  perfil recém-criado. Sem isso, o Admin convidado ficaria travado em
  pending mesmo após A17 verificar Auth completo.
- Marca reserva `state='completed'` e persiste `auth_user_id`. **Não**
  incrementa `attempts` — o incremento pertence à tentativa externa real
  (server function do convite), fora do escopo desta fatia.

Fim.
