# admin-users-test-plan-v18.md (fatia r3-a)

Plano de testes reduzido ao escopo r3-a. Os testes T1–T13 completos do v18
ficam retidos para r3-d; aqui listamos apenas o que a fatia r3-a introduz
ou modifica no comportamento verificável do SQL. Nada é executado.

## R3A-T1 — Advisory lock do pool de Admins (S7)

- `admin_internal.lock_admin_pool()` chama `pg_advisory_xact_lock(738001)`.
- Executado em duas transações concorrentes: a segunda espera até o commit
  da primeira. Verificação: `pg_get_functiondef` contém a chamada literal
  `pg_advisory_xact_lock(738001)` (probe em §R já ativa).

## R3A-T2 — Ordem canônica de locks em A17 (S8)

- `rpc_admin_user_finalize_first_access` chama `lock_admin_pool()` antes
  de qualquer `SELECT ... FOR UPDATE`. Verificação estática: posição do
  identificador `lock_admin_pool` no corpo é menor que a posição de
  `FOR UPDATE` (probe em §R já ativa).

## R3A-T3 — Unicidade bloqueante em user_roles (S3/S4)

- Deploy com duplicidade em `user_roles(user_id)` ou
  `user_roles(user_profile_id)` aborta com `RAISE EXCEPTION` (ERRCODE
  23505), sem tentar deduplicar por DELETE.
- `REVOKE DELETE ... FROM PUBLIC, anon, authenticated, service_role`
  em `public.user_roles` deixa nenhum grant DELETE em
  `information_schema.role_table_grants` (probe em §R já ativa).

## R3A-T4 — Propagação `confirm_admin_change` (S6)

- Reserva com `requested_role='admin'` e `confirm_admin_change=TRUE` faz
  `consume_invitation()` marcar `user_profiles.first_access_admin_confirmed
  = TRUE` no perfil recém-criado.
- Reserva com `requested_role='admin'` e `confirm_admin_change=FALSE`
  deixa `first_access_admin_confirmed = FALSE`, e A17 falha depois com
  `admin_first_access_not_confirmed`.
- Reserva com `requested_role<>'admin'` não toca a flag.

## R3A-T5 — Attempts multi-linha (S12 parcial)

- Existe `public.user_op_attempts` com `UNIQUE (parent_table, parent_op_id,
  attempt_no)` e trigger `op_attempts_terminal_guard` impedindo alterar
  linhas em estado terminal (`confirmed|failed|abandoned`).
- Ops-pai `user_status_change_ops` e `user_auth_pending_ops` ganham
  `current_attempt_id` referenciando `user_op_attempts.id`, além de
  `retries` e `abandoned`.
- Nenhum incremento de `attempts` ocorre em `consume_invitation`; o contador
  externo pertence ao r3-b (server function real de convite).

## R3A-T6 — service_role sem DML (S13)

- Após §M, `service_role` não tem `INSERT/UPDATE/DELETE/TRUNCATE/TRIGGER/
  REFERENCES` em nenhuma das tabelas de gestão listadas em §R.
- `admin_internal.user_invitation_requests`,
  `admin_internal.metadata_incidents` e
  `admin_internal.invitation_reconcile_ops` ficam apenas com `SELECT`
  para `service_role`.

## R3A-T7 — ACL por assinatura (S14)

- Cada `GRANT EXECUTE` e `REVOKE ALL` em §Q usa a assinatura literal
  (`public.rpc_name(argtypes)`); nenhum grant é feito por `proname`.
- Se a assinatura não existir no catálogo, o `EXECUTE format` falha e o
  deploy aborta antes de §R.

## R3A-T8 — Autoria completa em auditoria

- `user_audit_log` tem coluna `actor_user_id UUID REFERENCES auth.users(id)`
  além de `actor_profile_id`. Os INSERTs em §H (`consume_invitation`) e em
  §F (`rpc_admin_user_finalize_first_access`) preenchem ambas.
- Cobertura completa de todos os emissores históricos (S16 pleno) fica
  para r3-c.

## R3A-T9 — Baselines e UUIDs congelados (S1)

- §R exige exatamente `technicians=56`, `raw_attendances=8930`,
  `distinct attendance_hash=8930`, `operational_visits=5964`,
  `operational_areas=5`, `user_technician_assignments=98`,
  `addresses=4846`, e a presença dos cinco UUIDs de rotas homologadas
  como literais. Divergência aborta com `RAISE EXCEPTION`.

## Fora do escopo desta fatia

- T de fluxo assimétrico completo disable/reactivate → r3-b.
- T de reconciliação real de convite → r3-b.
- T de envelope full, guards de mutação em tabelas-fonte, matriz r2,
  registry com 38 actions, verificação total de 33 assinaturas → r3-c.
- T end-to-end de UI e TypeScript alinhado → r3-b/r3-d.

Fim.
