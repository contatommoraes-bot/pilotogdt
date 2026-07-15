# admin-users-test-plan-v18.md

Plano de testes vinculado ao SQL v18. Cada T# testa comportamento observável
do arquivo `docs/admin-users-migration-v18.sql`.

## T1 — Reserva

- T1.1 A1 com role='consulta' → `role_not_invitable`.
- T1.2 A1 com role='admin' sem `confirm_admin_change` → `admin_confirmation_required`.
- T1.3 A1 sem reason → `reason_required`.
- T1.4 A1 duplicada (mesmo email, reserved ativa) → `active_reservation_exists`.
- T1.5 A1 com reserva expirada existente → supersede + nova reserva.
- T1.6 A1 com `idempotency_key` repetida → replay `ok:true, replayed:true`.

## T2 — Consume atômico

- T2.1 metadata com `gdt_invitation_id` inválido → registra `missing_invitation_id`
  em `metadata_incidents`; **INSERT em auth.users não é abortado**.
- T2.2 metadata válido → cria perfil pending + role + audit `user_invited`.
- T2.3 reserva expirada no momento do consume → `expired` + incidente, sem perfil.
- T2.4 email divergente → incidente `email_mismatch`, sem perfil.

## T3 — A17 primeiro acesso

- T3.1 pending + role não-admin + email confirmado + senha → active.
- T3.2 pending + role admin sem `first_access_admin_confirmed` → erro.
- T3.3 pending + email_confirmed_at NULL → `email_not_confirmed`.
- T3.4 idempotência: chamada em active + first_access_completed_at set → noop.
- T3.5 e-mail divergente auth vs. profile → `email_mismatch`.

## T4 — A5 mudança de role

- T4.1 promover a admin sem `_confirm_admin_change` → `admin_confirmation_required`.
- T4.2 rebaixar único admin ativo → `last_admin_cannot_be_demoted`.
- T4.3 auto-alteração → `self_change_forbidden`.
- T4.4 target sem `user_roles` → `invariant_violation`.
- T4.5 extras incompatíveis → revoked_at set, `user_extra_permission_revoked`
  emitido para cada.
- T4.6 espelho `user_profiles.role` atualizado.

## T5 — Ops (status/auth/access-link)

- T5.1 A9 disabled do único admin ativo → `last_admin_cannot_be_disabled`.
- T5.2 A6 idempotência com mesma key → replay.
- T5.3 A8 gera link; C6 completa sem persistir link.
- T5.4 C6 com `link` no outcome → `access_link_must_not_be_persisted`.

## T6 — Registry + envelope

- T6.1 INSERT em audit com action fora do registry → erro.
- T6.2 envelope > 10KB → erro.
- T6.3 envelope sem `changed_fields` → erro.
- T6.4 UPDATE/DELETE em audit → erro.
- T6.5 INSERT em audit sem `mark_mutation_source` → erro.

## T7 — Matriz role×action

- T7.1 counts: admin=17, gerencia=16, coordenacao=13, supervisao=8,
  supervisor=8, consulta=0.
- T7.2 `can_perform_action(uid,'manage_service_groups')` = false para coordenacao
  sem extra permission concedida.
- T7.3 mesmo caso com extra `manage_service_groups` concedida → true.

## T8 — Baselines

- T8.1 §R falha se `technicians <> 56`, `raw_attendances <> 8930`, etc.
- T8.2 §R falha se qualquer dos 5 UUIDs não estiver em `public.routes`.

## T9 — Assinaturas

- T9.1 §R aborta se qualquer das 33 assinaturas não existir.

## T10 — Reconciliação

- T10.1 A12 abre `invitation_reconcile_ops`.
- T10.2 C9 fecha com `confirmed`.
- T10.3 C10 fecha com `failed` + `last_error`.

## T11 — Access link

- T11.1 A8 kind inválido → `invalid_kind`.
- T11.2 idempotência funciona por (target, kind).

## T12 — Watchdog

- T12.1 A13 abre op; C não existe (probe é interno da server function).

## T13 — Cascata de ACL

- T13.1 authenticated não executa C1..C11 → `permission denied`.
- T13.2 authenticated executa R1..R5 e A1..A17.
- T13.3 service_role executa C1..C11.

Fim.
