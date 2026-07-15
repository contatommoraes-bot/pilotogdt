# admin-users-test-plan-v18.md (fatia r3-a.1)

Plano de testes reduzido ao escopo r3-a.1. Os testes T1–T13 completos do
v18 ficam retidos para r3-d; aqui listamos apenas o que as fatias r3-a e
r3-a.1 introduzem ou modificam no comportamento verificável do SQL. Nada
é executado.

## R3A1-T0 — Bloqueio explícito do §R (item 3 do r3-a.1)

- Executar §R em qualquer ambiente aborta na primeira instrução do bloco
  `DO $r$` com `RAISE EXCEPTION 'PACOTE PARCIAL r3-a: execução proibida
  até conclusão de r3-b/r3-c/r3-d'`. Nenhuma outra verificação de §R é
  alcançada enquanto o bloqueio estiver em vigor.
- O bloqueio só será removido na fatia r3-d (pacote candidato à aprovação).

## R3A1-T-CTE — CTE `observed` fechada (item 1 do r3-a.1)

- Análise sintática estática da migration abre e fecha corretamente o
  segundo bloco `WITH observed AS (...) SELECT count(*) INTO v_count
  FROM observed;` no §R. Não há mais `WITH expected(sig) AS (VALUES
  ('_'))` órfão nem parênteses desbalanceados.

## R3A1-T-URMIG — Migração real de user_roles (item 5 do r3-a.1, revisto em r3-a.2)

Reescrito em r3-a.2 (correção 2) para separar explicitamente os cinco
cenários abaixo. A verificação de "zero ou múltiplas correspondências"
passa a usar `LEFT JOIN` agrupado por `ur.id` com `HAVING count(p.id) <> 1`,
única query capaz de contar linhas com zero perfis correspondentes
(o `INNER JOIN` do r3-a.1 não as via).

- **URMIG-1 (Auth órfão):** `user_roles.user_id` sem correspondência
  em `auth.users` aborta §C.2 no passo (a) com mensagem
  `user_roles: % linhas órfãs (user_id sem auth.users)`.
- **URMIG-2 (zero-match):** `user_roles.user_id` que não bate com nenhum
  `user_profiles.auth_user_id` aborta §C.2 no passo (b) com mensagem
  `user_roles: % linhas sem correspondência única em
  user_profiles.auth_user_id (zero-match ou múltiplos)`. Não é mais
  possível o zero-match escapar da verificação.
- **URMIG-3 (múltiplos-match):** dois ou mais perfis com o mesmo
  `auth_user_id` para um único `user_roles.user_id` disparam a mesma
  mensagem do passo (b).
- **URMIG-4 (desalinhado pessoa-a-pessoa):** `user_profiles.auth_user_id
  <> user_roles.user_id` para o mesmo `user_profile_id` aborta §C.2 no
  passo (d) com mensagem `user_roles: % linhas com user_id e
  user_profile_id de pessoas diferentes`.
- **URMIG-5 (duplicidade de role):** duplicidade em
  `user_roles(user_id)` ou `user_roles(user_profile_id)` após o backfill
  aborta §C.2 nos passos (f) com `ERRCODE=23505`, sem qualquer `DELETE`.

Invariantes adicionais mantidos:

- Backfill não emite `DELETE`; nenhuma linha é removida em qualquer cenário.
- Novo passo (e) confirma explicitamente que nenhum `user_profile_id`
  permaneceu `NULL` antes do `ALTER COLUMN ... SET NOT NULL`; a
  detecção de NULL residual aborta o §C.2 com mensagem dedicada.
- `SET NOT NULL` ocorre antes de qualquer `ADD CONSTRAINT ... UNIQUE`
  em `user_id` ou `user_profile_id`.
- FK de `user_id` com `ON DELETE CASCADE` (`confdeltype='c'`) é dropada
  e recriada sem cascade; sem `DELETE` de linhas.

## R3A1-T-MI — metadata_incidents sem UNIQUE(invitation_id) (item 6)

- Instalações anteriores com `UNIQUE(invitation_id)` recebem `DROP
  CONSTRAINT` guardado no bloco `$mi_uniq$`.
- Dois INSERTs com o mesmo `invitation_id` completam com sucesso; nenhum
  ON CONFLICT é necessário e nenhum caminho `EXCEPTION` interno pode
  disparar `unique_violation` em `metadata_incidents`, portanto o INSERT
  em `auth.users` nunca é abortado por causa de metadata inválido,
  reserva ausente, repetição ou erro interno.

## R3A1-T-TERM — Attempts terminais totalmente imutáveis (item 7)

- `UPDATE public.user_op_attempts SET state=state WHERE state IN
  ('confirmed','failed','abandoned')` aborta com
  `user_op_attempts: terminal state ... é imutável (nenhum UPDATE
  permitido)`, mesmo que `NEW.state = OLD.state`.
- `UPDATE ... SET auth_snapshot = ...` em linha terminal também aborta.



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
