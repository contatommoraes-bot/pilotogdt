# admin-users-test-plan-v18.md (fatia r3-b.2.1)

Plano de testes reduzido ao escopo r3-a.1 + delta r3-b/r3-b.1/r3-b.2/r3-b.2.1.
Os testes T1–T13 completos do v18 ficam retidos para r3-d; aqui listamos
apenas o que as fatias introduzem ou modificam no comportamento verificável
do SQL/TS. Nada é executado.

## R3B21-T2 — Parent guard resolve schema por tabela (item 2 do r3-b.2.1)

- `admin_internal.user_op_attempts_parent_guard()` inclui
  `'user_invitation_requests'` na whitelist. Inserir attempt com esse
  `parent_table` e um `parent_op_id` existente em
  `admin_internal.user_invitation_requests` completa com sucesso.
- Inserir com `parent_table='user_invitation_requests'` e um UUID
  inexistente em `admin_internal.user_invitation_requests` aborta com
  `user_op_attempts: parent_op_id % ausente em user_invitation_requests`.
  A verificação NÃO consulta `public.user_invitation_requests` (essa
  relação não existe; qualquer referência ao schema `public` para essa
  tabela é bug de guard).
- Inserir com `parent_table='invitation_reconcile_ops'` resolve em
  `admin_internal.%I`; inserir com `parent_table` em
  `('user_status_change_ops','user_auth_pending_ops','user_access_link_ops')`
  resolve em `public.%I`. Nenhuma inversão de schema é permitida.
- Inserir com `parent_table` fora da whitelist (por exemplo
  `'user_profiles'`) aborta com
  `user_op_attempts: parent_table % não é whitelisted`.
- Fluxo de convite: `rpc_admin_user_attempt_open('user_invitation_requests',
  <reservation_id>, 'invite', ...)` retorna `ok:true, attempt_no=1`, o
  que permite ao TS prosseguir até o ponto em que
  `auth.admin.inviteUserByEmail` poderia ser chamado. Regressão do
  r3-b.2 (a chamada não pode voltar a abortar em
  `invalid_parent_table`).



## R3B2-T1 — Attempt open/close usa colunas reais (item 1 do r3-b.2)

- `rpc_admin_user_attempt_open` insere em `op_kind` (não `kind`). Uma
  INSERT direta em `kind` deve falhar por `column "kind" does not exist`.
- `rpc_admin_user_attempt_close` atualiza `auth_snapshot` e `auth_error`.
  UPDATE em `terminal_snapshot`/`last_error` deve falhar por coluna
  inexistente.
- TS: caller de disable/reactivate envia `_kind: "disable"` / `"reactivate"`
  (sem sufixo `_auth`); os literais aparecem no CHECK de `user_op_attempts.op_kind`.

## R3B2-T2 — Convite abre attempt (item 2 do r3-b.2)

- `rpc_admin_user_attempt_open('user_invitation_requests', <invitation_id>,
  'invite', <idem>, <snapshot>)` retorna `ok: true` com `attempt_no = 1`.
- Antes do r3-b.2 a mesma chamada falhava com `invalid_parent_table:
  user_invitation_requests` e o TS interrompia o fluxo antes de chamar
  `auth.admin.inviteUserByEmail`.
- Parent guard corrigido em r3-b.2.1: para `user_invitation_requests`
  a existência é consultada em `admin_internal.%I` (a tabela vive apenas
  em `admin_internal`, nunca em `public`). Ver R3B21-T2.

## R3B2-T9 — metadata_incidents sem ON CONFLICT (item 9 do r3-b.2)

- Duas chamadas consecutivas de `rpc_admin_user_ambiguous_metadata_flag`
  com o mesmo `_invitation_id` produzem duas linhas em
  `admin_internal.metadata_incidents` (invitation_id não é UNIQUE).
- Regressão: nenhuma constraint UNIQUE parcial sobre `invitation_id`
  aparece em `pg_constraint` para `admin_internal.metadata_incidents`
  (item 6 do r3-a.1 continua válido).

## R3B2-T15 — Bloqueio de destino legado em change_role (item 15 do r3-b.2)

- `rpc_admin_user_change_role(_new_role => 'supervisor', ...)` aborta com
  `role_destination_forbidden: supervisor`.
- Mesmo comportamento com `'consulta'`.
- Zod do TS rejeita `new_role: 'consulta'` antes do RPC; `'supervisor'`
  já não constava no enum. Testes negativos verificam a mensagem Zod.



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

- T de envelope full, guards de mutação em tabelas-fonte, matriz r2,
  registry com 38 actions → r3-c.
- T end-to-end de UI → r3-d.

## R3B-T10 — Inventário final de 38 RPCs

- §R do SQL executa comparação EXCEPT contra a lista literal das 38
  assinaturas do §Q. `expected − observed` deve retornar conjunto vazio;
  `count(*) = 38` para o total; A=17, C=14, R=7 por FILTER; nenhuma das 7
  assinaturas retiradas (`ban_start/ban_confirm/ban_fail/unban_start/
  unban_confirm/unban_fail/change_status`) pode existir no catálogo.

## R3B-T11 — Alinhamento TS ↔ SQL

- `checkRpcAlignment(observedSqlInventory)` (em `admin-users-server-
  functions-v18.ts`) deve retornar `ok: true`, ou seja
  `ts_calls_not_in_sql = []` **e** `contract_not_called_in_ts = []`.
- Só a RPC `rpc_admin_user_post_invite_start` é chamada por trigger SQL
  (não por TS) — está excluída de `RPC_TS_CONTRACT`.

## R3B-T12 — Fluxo assimétrico disable/reactivate

- `adminUserDisableStart` deve emitir, na ordem:
  `rpc_admin_user_disable_start` (authenticated) →
  `rpc_admin_user_attempt_open` (admin) →
  `auth.admin.updateUserById({ ban_duration })` →
  `auth.admin.getUserById` (verificar `banned_until` real) →
  `rpc_admin_user_attempt_close(confirmed)` →
  `rpc_admin_user_disable_confirm` com `{auth_verified: true}`.
- Em erro entre passos 3 e 5: `attempt_close(failed)` + `disable_fail`.
- Chamar `disable_confirm` sem `auth_verified=true` no `_outcome`
  provoca `RAISE EXCEPTION 'auth_state_not_verified'` (item 25).
- Idem para `reactivate`.

## R3B-T13 — Integridade real de `parent_op_id`

- Trigger `trg_user_op_attempts_parent_guard` em
  `public.user_op_attempts` (BEFORE INSERT) deve existir antes de qualquer
  RPC criar attempts. §R checa a presença.
- Inserir attempt com `parent_table` fora da whitelist deve falhar com
  `parent_table % não é whitelisted`. Inserir com `parent_op_id` ausente
  na tabela-pai deve falhar com `parent_op_id % ausente em <tabela>`.

## R3B-T14 — Access-link sem persistência

- `adminUserAccessLinkStart` gera o link em memória e chama
  `rpc_admin_user_access_link_complete` com envelope contendo apenas
  `auth_verified`, `link_kind`, `target_user_id`, `email_sent_at`.
- Nenhum campo `action_link`/`hashed_token`/`redirect_to` pode aparecer no
  envelope persistido em `user_audit_log` ou em `terminal_snapshot` de
  `user_access_link_ops`. Verificação por consulta ao JSONB.

## R3B-T15 — Reissue de access-link

- `adminUserAccessLinkReissue` deve criar nova op `user_access_link_ops`
  referenciando a anterior no envelope de auditoria (`previous_op_id`),
  sem apagar a linha original (histórico preservado).

## R3B-T16 — Paginação real de reconcile

- `rpc_admin_user_reconcile_next_page(op_id)` retorna JSONB
  `{ok:true, page: [...]}` e atualiza `last_seen_created_at` (não
  `cursor_created_at`) da op-pai. Em r3-b.1, C12 passa a usar as colunas
  canônicas `window_start`, `window_end`, `last_seen_created_at`.
- Chamar após esgotar as linhas da janela retorna `page: []` e não
  incrementa `last_seen_created_at`.

## R3B1-T17 — Vocabulário unificado op_kind (item 1 e 2 do r3-b.1)

- `pg_get_constraintdef` para a CHECK de `public.user_auth_pending_ops.op_kind`
  contém exatamente `('disable','reactivate','password_reset')` — nem `ban`
  nem `unban`.
- Idem para `public.user_op_attempts.op_kind`, agora restrito a
  `('invite','disable','reactivate','password_reset','access_link','reconcile')`.
- Em ambientes com a CHECK antiga, os blocos `DO $mig$` normalizam a
  constraint idempotentemente. Rodar duas vezes é seguro.

## R3B1-T18 — Contrato TS↔SQL por RPC e parâmetro nomeado (item 18)

Antes: apenas o conjunto nominal era comparado.
Agora: para cada RPC do inventário, o teste materializa a tupla
`(nome, parâmetros ordenados por posição, obrigatoriedade, classe A/C/R,
retorno esperado)` a partir do SQL (`pg_proc` + `information_schema.parameters`)
e compara contra `RPC_TS_CONTRACT` do TS. Casos verificados literalmente:

- `rpc_admin_user_invite_reserve`: `_email`, `_full_name`, `_requested_role`,
  `_reason`, `_confirm_admin_change`, `_idempotency_key`.
- `rpc_admin_user_update_full_name`: `_target_profile_id`, `_full_name`, `_reason`.
- `rpc_admin_user_change_role`: `_target_profile_id`, `_new_role`, `_reason`,
  `_confirm_admin_change`, `_revoke_incompatible`.
- `rpc_admin_user_reconcile_start`: `_window_start`, `_window_end`, `_page_size`.
- `rpc_admin_user_ambiguous_metadata_flag`: `_target_profile_id`,
  `_auth_user_id`, `_metadata`, `_reason`.

Qualquer divergência (nome ausente, ordem trocada, obrigatoriedade
diferente) é falha. `RPCs_TS EXCEPT RPCs_SQL = ∅` continua como
sub-teste, mas não é suficiente por si só.

## R3B1-T19 — C1 e C3 validam auth.users diretamente (item 12)

- `rpc_admin_user_disable_confirm` aborta com
  `auth_state_not_persisted_disable` quando `auth.users.banned_until` é
  NULL ou já expirou, mesmo com `_outcome.auth_verified=true`.
- `rpc_admin_user_reactivate_confirm` aborta com
  `auth_state_still_banned_reactivate` quando `banned_until` continua
  futuro após a chamada da server function.

## R3B1-T20 — R6/R7 exigem admin_active (item 16)

- `rpc_admin_user_extra_permission_list` e `rpc_admin_user_list` agora
  são `LANGUAGE plpgsql` e executam `PERFORM admin_internal.check_admin_active()`
  antes do `RETURN QUERY`. Chamada por perfil não-admin aborta com
  `not_admin` / `admin_status_not_active` (mensagens de check_admin_active).

## R3B1-T21 — Falha de attempt não encerra op-pai (item 10)

- Simular falha da Admin API em `adminUserDisableStart`: attempt fica
  `failed`, mas `user_auth_pending_ops.state` permanece `started`. A op-pai
  pode receber uma nova tentativa via watchdog/retry.
- Igual para `adminUserReactivateStart`, `adminUserAccessLinkStart`,
  `adminUserPasswordResetStart`.

Fim.


## R3B3-T3 — Parâmetros TS↔SQL alinhados (item 3)

- `adminUserAssignTechnician` e `adminUserUnassignTechnician` no TS agora
  enviam `_target_profile_id`, coincidindo com a assinatura SQL
  `rpc_admin_user_(un)assign_technician(_target_profile_id uuid, ...)`.
- `adminUserAmbiguousMetadataFlag` continua enviando `_target_profile_id`,
  `_auth_user_id`, `_metadata`, `_reason` — nomes literais da assinatura SQL.
- Falha esperada em execução: `function rpc_admin_user_assign_technician(uuid,uuid,text) does not exist`
  caso qualquer chamada envie `_user_profile_id`.

## R3B3-T4 — Retornos padronizados (item 4)

- `rpc_admin_user_invite_reserve/cancel/renew` retornam `invitation_id`.
- `rpc_admin_user_disable_start/reactivate_start/password_reset_start/access_link_start`
  retornam `op_id` + `target_user_id` (+ `email` quando access-link/reissue).
- `access_link_reissue` retorna `op_id`, `target_user_id`, `email`, `previous_op_id`.
- Handler normaliza retorno legado `{ id }` → `{ invitation_id }` (transitório;
  removido no r3-c).

## R3B3-T5 — disable/reactivate assimétricos (item 5)

- `rpc_admin_user_disable_start` (SQL): adquire `lock_admin_pool()` antes de
  qualquer row lock quando `_target_profile_id` tem role `admin`; grava
  pending op com `state='started'`.
- Handler TS:
  1. chama `disable_start` (RPC A);
  2. `attempt_open(kind=disable)`;
  3. `supabaseAdmin.auth.admin.updateUserById({ban_duration:"87600h"})`;
  4. `getUserById` para conferir `banned_until` futuro;
  5. `attempt_close_and_confirm_parent(disable_confirm, outcome={auth_verified:true})`.
- Reactivate: mesma máquina; `ban_duration:"none"` e `banned_until` NULL/no passado.
- Falha em qualquer passo → `attempt_close(failed)`; op-pai NÃO fecha.

## R3B3-T6 — Conclusão transacional (item 6)

- `admin_internal.attempt_close_and_confirm_parent(_attempt_id, _parent_table, _parent_op_id, _outcome)`
  fecha attempt+op-pai em uma transação. Rejeita se `_outcome.auth_verified <> 'true'`.
- Assinatura acessível apenas a service_role (GRANT literal em §S3B3).
- Se qualquer parte falhar (op não encontrada, kind desconhecido, RPC C falha),
  a transação é revertida — attempt volta para `started`, op-pai não muda de estado.

## R3B3-T7 — Retry real (item 7)

- `admin_internal.op_retry_reopen(_parent_table, _parent_op_id, _kind, _reason)`
  cria novo attempt na mesma op-pai apenas se o último attempt está
  `failed` ou `timeout`. Rejeita se está `started` (retry_not_allowed_state).
- Watchdog agenda essa reabertura respeitando janela mínima (definida em r3-c).

## R3B3-T8 — Autoria completa (item 8)

- Trigger `admin_internal.fill_actor_on_op()` BEFORE INSERT nas tabelas
  `user_auth_pending_ops`, `user_access_link_ops`, `invitation_reconcile_ops`,
  `user_status_change_ops` (e `user_watchdog_ops`, com `actor_user_id` opcional).
- Insere `actor_profile_id := admin_internal.current_profile_id()` e
  `actor_user_id := auth.uid()` quando omitidos.
- Rejeita INSERT sem autoria (exceto watchdog do próprio banco).

## R3B3-T10 — Access-link/password-reset sem persistência (item 10)

- Handler chama `admin.auth.admin.generateLink(...)`; o link permanece em
  memória e é descartado ao final da requisição.
- `outcome` enviado ao `*_complete` contém apenas
  `{auth_verified, target_user_id, email_sent_at, link_kind}`.
- `assertAccessLinkOutcomeSafe` no TS aborta com `access_link_outcome_leak:<key>`
  caso `action_link`, `hashed_token`, `redirect_to`, `email_otp` ou `token`
  apareçam no envelope antes do envio à RPC.
- Baseline: `SELECT ... FROM user_access_link_ops WHERE envelope ? 'action_link'`
  deve retornar 0 linhas em qualquer ambiente.

## R3B3-T11 — Reissue integral (item 11)

- `adminUserAccessLinkReissue`:
  1. chama `rpc_admin_user_access_link_reissue(_previous_op_id, _reason)` (A);
     RPC abre `user_access_link_ops` novo com `previous_op_id` no envelope;
  2. `attempt_open(access_link)`;
  3. `generateLink` em memória;
  4. `attempt_close_and_confirm_parent(access_link_complete, outcome)`.
- Falha → `attempt_close(failed)`; op-pai nova permanece aberta.

## R3B3-T12 — Reconcile outcomes (item 12)

- `rpc_admin_user_reconcile_next_page(_op_id)` retorna JSONB com chave
  `valid_outcomes` cujo array contém exatamente:
  `['pending_trigger_confirmed','completed_valid','auth_not_found','ambiguous_metadata','replay','conflict']`.
- A RPC exige service_role e op em `started`/`in_progress`; rejeita op terminal.
- O corpo real de scan é escopo r3-c; o contrato de outcomes já é congelado
  aqui.

## R3B3-T13 — post_invite_start caller (item 13)

- `rpc_admin_user_post_invite_start(_auth_user_id, _invitation_id)` **permanece**
  no inventário das 38 RPCs (SQL §Q, linha `post_invite_start`).
- Caller oficial: trigger SQL `admin_internal.consume_invitation` disparado
  por `AFTER INSERT ON auth.users`. Nenhum handler TS chama essa RPC.
- Documentação: `RPC_TS_CONTRACT` exclui explicitamente o nome
  (`RPC_TS_CONTRACT = RPC_SQL_INVENTORY \ {post_invite_start}`).

## R3B3-T14 — Contagem única de attempts (item 14)

- Trigger `admin_internal.block_attempts_count_write()` BEFORE UPDATE em
  `public.user_auth_pending_ops` rejeita qualquer UPDATE que altere
  `attempts_count` (`attempts_count_readonly`).
- Renovação de `expires_at` continua permitida; `attempts_count` fica
  imutável, alimentada por `SELECT count(*) FROM user_op_attempts WHERE parent_*`.

## R3B3-T16 — Contrato TS↔SQL endurecido (item 16)

- `RPC_CONTRACT_MATRIX` no TypeScript declara por RPC:
  `(nome, classe A/C/R, parâmetros ordenados com tipo e obrigatoriedade,
  tipo de retorno, tabela-pai, estados válidos, tabelas tocadas)`.
- Teste automatiza:
  1. `checkRpcAlignment` (nomes) — sentido bilateral com RPC_TS_CONTRACT;
  2. `checkRpcAlignmentStrict` (assinaturas literais) — compara array
     de 38 strings `schema.nome(tipo1,tipo2,...)` contra
     `pg_get_function_identity_arguments`;
  3. matriz — compara `RPC_CONTRACT_MATRIX` contra
     `information_schema.parameters` ordenado por `ordinal_position`.
- Divergência em qualquer eixo (nome, ordem, tipo, obrigatoriedade, retorno,
  classe de GRANT) é falha bloqueante.

## R3B3-T17 — Validação literal das 38 (item 17)

- `checkRpcAlignmentStrict(observed, expected)` roda com `expected` = a mesma
  lista literal de 38 assinaturas do bloco `$s17$` em §S3B3.17, sem
  filtro `LIKE 'rpc_admin_%'`.
- `extra_in_sql` também é verificado (não apenas `missing_in_sql`): qualquer
  RPC `rpc_admin_%` que exista no catálogo mas não esteja na lista literal
  é falha.

Fim r3-b.3.

## Item 5 — probes bloqueantes (r3-b.3.3.2)

Probes obrigatórios para promover o item 5 de "parcial" para "concluído".
Todos executam contra as RPCs A1 (`rpc_admin_user_invite_reserve`),
A8 (`rpc_admin_user_access_link_start`) e A16
(`rpc_admin_user_password_reset_start`). Falha em qualquer probe é
bloqueante — o item 5 permanece parcial até 100% verde.

### R3B332-T1 — replay idêntico
- Duas chamadas seriais com a mesma `_idempotency_key` e o mesmo payload
  retornam o mesmo `invitation_id`/`op_id`, o mesmo `target_email`
  (do persistido/`target_email_snapshot`) e o mesmo `previous_op_id`.
- Somente a primeira gera linha nova; a segunda vem marcada `replayed=true`.

### R3B332-T2 — payload divergente
- Mesma chave, campo qualquer do payload diferente → `idempotency_payload_conflict`.
- Cobrir: A1 (`email`, `full_name`, `requested_role`, `confirm_admin_change`);
  A8 (`target_profile_id`, `link_kind`); A16 (`target_profile_id`).

### R3B332-T3 — reason divergente
- Mesma chave + payload igual + `reason` diferente → `idempotency_payload_conflict`
  em A1, A8 e A16.

### R3B332-T4 — ator divergente
- Mesma chave, mesmo payload, executada por outro admin autenticado →
  `idempotency_payload_conflict`. Cobrir A1 (`requested_by_user_id`/`requested_by`)
  e A8/A16 (`actor_user_id`/`actor_profile_id`).

### R3B332-T5 — alvo divergente
- Mesma chave usada para outro `target_profile_id` (A8/A16) →
  `idempotency_payload_conflict`.

### R3B332-T6 — `op_kind`/`link_kind` divergente
- A8: mesma chave com outro `link_kind` → `idempotency_payload_conflict`.
- A16: chave já registrada em `op_kind='disable'` (ou `reactivate`) →
  `idempotency_payload_conflict`, não silenciosamente aceita.

### R3B332-T7 — concorrência simultânea
- Duas transações abrem em paralelo com a mesma chave e mesmo payload.
- Ambas serializam via `pg_advisory_xact_lock`: a primeira insere, a
  segunda replay-retorna o mesmo ID e envelope.
- Nenhuma delas termina com `unique_violation`; ambas retornam `ok=true`.
- Repetir com payloads divergentes: uma insere, a outra recebe
  `idempotency_payload_conflict`.

### R3B332-T8 — alteração posterior de e-mail do alvo
- Após A8/A16 iniciais, alterar `user_profiles.email`.
- Replay com a chave original devolve o `target_email_snapshot` **original**,
  não o e-mail atualizado.

### R3B332-T9 — alteração do vínculo Auth
- Após A8/A16 iniciais, alterar `user_profiles.auth_user_id` do alvo (ou
  substituir por outro perfil com mesmo id).
- Replay com a chave original rejeita com `target_auth_binding_changed`.

### R3B332-T10 — preservação exata de `previous_op_id` e snapshot
- Após A8/A16 executarem com op anterior existente (`v_previous_op_id`
  não nulo), o replay devolve exatamente o mesmo `previous_op_id`
  persistido em `supersedes_id`, mesmo que novas ops de mesma natureza
  tenham sido inseridas depois.
- `target_email_snapshot` retornado é bit-a-bit igual ao persistido.

### R3B332-T11 — unicidade real da chave em access-link
- Tentativa de `INSERT` direto de duas linhas em
  `public.user_access_link_ops` com o mesmo `idempotency_key` falha por
  `uq_access_link_idem` (unique_violation) — evidencia que o índice
  único existe e bloqueia inserções fora do fluxo A8.
- Preflight sobre base com duplicidade prévia aborta com mensagem
  listando os IDs; nenhuma linha é removida pelo pacote.

### R3B332-T12 — snapshot ausente em legado
- Injetar uma linha simulando op legada com `target_email_snapshot IS NULL`
  e `idempotency_key` fixo.
- Replay dessa chave rejeita com `target_email_snapshot_missing`;
  nunca reconstrói o retorno a partir de `user_profiles.email` atual.

Cobertura completa desses 12 probes é condição necessária para marcar
o item 5 como "concluído" na Tabela autoritativa do manifesto.

## Item 6 — probes bloqueantes (r3-b.3.4.1)

Verificam vinculação attempt↔op-pai, idempotência de C1/C3, atomicidade
attempt+parent, autoria derivada da op-pai, transições permitidas em A6
e ausência de regravação de status em C1.

### R3B341-T1 — confirmação repetida idêntica (idempotente)
- A6 → attempt_open → Auth ban → C1.
- Chamar C1 novamente com os mesmos `_op_id`, `_attempt_id`, `_outcome`.
- Segunda chamada retorna `{ok:true, noop:true, state:'confirmed'}`,
  sem RAISE, sem novo audit e sem UPDATE em `user_profiles`.

### R3B341-T2 — confirmação repetida conflitante
- A6 → C1 confirmando; em seguida, `banned_until` é revertido em
  `auth.users` fora do fluxo (simulação de drift).
- Novo C1 rejeita com `idempotent_conflict`.

### R3B341-T3 — falha de attempt antiga após nova attempt
- A6 → attempt_open (A1); attempt_open (A2, mais nova).
- Chamar `disable_fail(op, A1, error)` retorna
  `{ok:true, noop:true, reason:'stale_attempt'}`.
- Parent segue `started`; A2 não é afetada; `last_error` da op não muda.

### R3B341-T4 — sucesso de attempt antiga após nova attempt
- A6 → attempt_open (A1); attempt_open (A2).
- Chamar `disable_confirm(op, A1, outcome)` retorna
  `{ok:true, noop:true, reason:'stale_attempt'}`.
- Parent segue `started`; perfil segue `disabled` sem novo audit terminal.

### R3B341-T5 — C1 não regrava `status_changed_at`
- A6 grava `status_changed_at=T0`. Após Auth ban, C1 executa.
- Ler `user_profiles.status_changed_at` — deve continuar `T0`
  (C1 não emite UPDATE em status/status_changed_by/status_changed_at).

### R3B341-T6 — C2/C4 mantêm parent `started`
- A6 → attempt_open → `disable_fail` (attempt corrente).
- Parent op segue `state='started'`, `last_error` atualizado; attempt em
  `state='failed'`. `attempt_open` seguinte cria attempt_no+1 com sucesso.

### R3B341-T7 — autoria da op-pai preservada
- Audit rows de C1/C2/C3/C4 devem apresentar
  `actor_user_id = op.actor_user_id` e
  `actor_profile_id = op.actor_profile_id`.
- Nenhum audit terminal de disable/reactivate pode ter `actor_user_id IS NULL`.

### R3B341-T8 — attempt e parent fechados atomicamente
- Injetar falha (RAISE) no INSERT em `user_audit_log` dentro de C1 via
  hook de teste; verificar que nem `user_op_attempts.state` nem
  `user_auth_pending_ops.state` foram alterados. A transação faz rollback
  integral.

### R3B341-T9 — erro após Auth alterado, antes da confirmação SQL
- Simular server function que confirma o ban em `auth.users` e falha
  antes de chamar C1.
- Novo `attempt_open` → C1 com nova attempt: `banned_until` já persistido,
  perfil `disabled`, op ainda `started`; C1 conclui normalmente e fecha
  attempt+parent atomicamente. Nenhuma reescrita de `status_changed_at`.

### R3B341-T10 — transições de status em A6
- `active → disabled`: OK.
- `pending → disabled`: OK; envelope registra `before.status='pending'`.
- `disabled → disabled`: rejeita com `disable_noop_already_disabled`.
- Qualquer outro valor: rejeita com `disable_transition_forbidden:from=...`.

### R3B341-T11 — attempt de outra op é rejeitada
- Criar op1 (disable) e op2 (disable) com attempts próprios; chamar
  `disable_confirm(op1, attempt_de_op2, outcome)` deve retornar
  `attempt_mismatch`.

### R3B341-T12 — attempt de op_kind divergente é rejeitada
- op de `reactivate` recebe C1 (`disable_confirm`) com attempt de op
  `disable`: rejeita `attempt_mismatch`.

Cobertura completa desses 12 probes é condição necessária para marcar
o item 6 como "concluído" na Tabela autoritativa do manifesto. O
alinhamento TS↔SQL das novas assinaturas C1..C4 (com `_attempt_id`)
segue como pendência do item 15 (matriz de contratos) e do item 7
(TypeScript), ambos abertos.

## Item 6 — probes adicionais (r3-b.3.4.2)

Complementam os 12 probes r3-b.3.4.1 e cobrem serialização de
`attempt_open`, Auth user ausente, estado explícito da attempt e
vínculo direto por `current_attempt_id`. Todos permanecem inertes.

### R3B342-T1 — duas attempt_open simultâneas
- Sessão S1 e S2 abrem tx e chamam `rpc_admin_user_attempt_open` para
  a mesma op-pai `disable` `started`, sem `_idempotency_key`.
- A segunda espera o `FOR UPDATE` da primeira (item 1). Após commit
  de S1, S2 encontra `attempt_no = MAX+1` (não colide) e prossegue.
- `current_attempt_id` da op-pai reflete o attempt de S2 ao final
  (item 5); attempt de S1 fica `stale_attempt` sob C1/C2.

### R3B342-T2 — attempt_open concorrente com C1
- S1 executa C1 (`disable_confirm`) segurando `FOR UPDATE` da op-pai.
- S2 chama `attempt_open` para a mesma op-pai. S2 aguarda; ao final
  do commit de S1 (parent → `confirmed`), S2 lê `state='confirmed'`
  e aborta com `parent_terminal: state=confirmed` (item 1).

### R3B342-T3 — attempt_open após parent confirmed
- Op-pai `disable` já em `state='confirmed'`.
- `attempt_open('user_auth_pending_ops', op, 'disable', ...)` aborta
  com `parent_terminal: state=confirmed`. Nenhuma linha nova em
  `user_op_attempts`.

### R3B342-T4 — attempt confirmed com parent started
- A6 → attempt_open (A1) → UPDATE direto `user_op_attempts.state='confirmed'`
  (via caminho de teste, mantendo parent `started`).
- Chamar `disable_confirm(op, A1, outcome)` com o mesmo outcome: não
  atualiza a attempt (segue `confirmed`), conclui parent + audit
  (item 3).

### R3B342-T5 — attempt failed recebendo confirm
- attempt em `state='failed'`. `disable_confirm(op, att, outcome)`
  rejeita com `attempt_not_confirmable: state=failed` (item 3).
  Idem para `abandoned`.

### R3B342-T6 — Auth user ausente em C3
- Op de `reactivate` `started`, attempt corrente. `auth.users` não
  contém `target_user_id` (usuário removido fora do fluxo).
- `reactivate_confirm(op, attempt, outcome{auth_verified:true})`
  aborta com `auth_user_not_found: target_user_id=…` (item 2).
- `user_profiles.status` permanece `disabled`; nenhum audit terminal.

### R3B342-T7 — C2/C4 contra parent confirmed
- Op-pai `disable` em `state='confirmed'`, attempt corrente
  `state='confirmed'`.
- `disable_fail(op, attempt, error)` retorna
  `{ok:true, noop:true, reason:'parent_terminal', state:'confirmed'}`
  (item 4). `last_error` não é escrito; nenhuma linha em audit.
- Idem para `reactivate_fail`.

### R3B342-T8 — current_attempt_id divergente
- A6 → attempt_open (A1) → attempt_open (A2). `current_attempt_id`
  agora aponta para A2 (item 5).
- `disable_confirm(op, A1, outcome)` retorna
  `{ok:true, noop:true, reason:'stale_attempt', current_attempt_id:A2}`.
- `disable_fail(op, A1, error)` retorna
  `{ok:true, noop:true, reason:'stale_attempt'}`.
- `disable_confirm(op, A2, outcome)` prossegue normalmente.

### R3B342-T9 — nenhuma attempt started após parent confirmed
- Após C1/C3 concluírem, consulta
  `SELECT count(*) FROM user_op_attempts
     WHERE parent_op_id = op AND state='started'` deve retornar 0.
- Nenhum novo `attempt_open` é aceito para essa op (item 1); tenta
  aborta com `parent_terminal`.

Item 6 permanece **parcial** até a execução dos 12 probes r3-b.3.4.1
E dos 9 probes r3-b.3.4.2 acima, além do alinhamento TS ↔ SQL (itens
7 e 15).

## Probes r3-b.3.4.3 (item 6, endurecimento adicional)

Sete probes bloqueantes adicionais. Substituem R3B342-T1 e complementam
R3B342-T9. Todos são obrigatórios antes de qualquer conclusão do item 6.

### R3B343-T1 — duas attempt_open simultâneas (substitui R3B342-T1)
- Duas chamadas concorrentes de `rpc_admin_user_attempt_open` para a mesma
  op-pai (mesmo `parent_table`, `parent_op_id`, `op_kind`, `snapshot`,
  `idempotency_key`).
- A primeira transação cria a attempt A1; a segunda espera no `FOR UPDATE`.
- Ao liberar, a segunda encontra a attempt started e retorna
  `{ok:true, replayed:true, attempt_id:A1, attempt_no:1}` (item 2 + 4).
- `SELECT count(*) FROM user_op_attempts WHERE parent_op_id=op
   AND state='started'` retorna exatamente `1`.
- Se as duas chamadas tiverem `idempotency_key` iguais mas `snapshot`
  diferente, a segunda aborta com `idempotency_payload_conflict` (item 2).
- Se não tiverem `idempotency_key` (ou chaves diferentes) e o payload
  divergir, a segunda aborta com `attempt_already_open: attempt_id=A1`
  (item 4). Nenhuma A2 é criada e o índice parcial
  `uq_user_op_attempts_one_started` não é violado (item 3).

### R3B343-T2 — abertura sob convite `reserved`
- `parent_table='user_invitation_requests'`, op-pai em `state='reserved'`.
- `attempt_open` é aceito (item 1). Repetir com a mesma op-pai em `state`
  diferente (`completed`, `failed`, `superseded`, `expired`) deve abortar
  com `parent_terminal: parent_table=user_invitation_requests state=…`.
  Nenhum estado `linked` existe no CHECK de `state`; enumeração real vem
  do domínio da tabela.

### R3B343-T3 — reconciliação `in_progress`
- `parent_table='invitation_reconcile_ops'`, op-pai em
  `state='in_progress'`. `attempt_open` é aceito (item 1). Repetir com
  `state='confirmed'` aborta com `parent_terminal`.

### R3B343-T4 — nova attempt somente após failed/abandoned (item 4)
- Op-pai `disable` `state='started'`. A1 aberta e depois `failed` via
  `disable_fail(op, A1, error)`.
- `attempt_open(op, kind='disable', key=k2, payload=p2)` cria A2
  `attempt_no=2` (item 4) e atualiza `current_attempt_id` para A2.
- Tentar `attempt_open` **sem** encerrar A1 (A1 ainda `started`) com
  payload diferente aborta com `attempt_already_open: attempt_id=A1`.

### R3B343-T5 — preflight bloqueante do índice parcial (item 3)
- Antes do §Q, inserir manualmente duas linhas `state='started'` para a
  mesma `(parent_table, parent_op_id)` (bypassando as RPCs). Executar a
  migration: o preflight `DO $iv$` aborta com mensagem contendo os IDs.
- Nenhuma linha é encerrada automaticamente; a regularização exige ação
  humana explícita.

### R3B343-T6 — C2/C4 validam attempt antes do no-op (item 6)
- Op-pai `disable` já `state='confirmed'`. Chamar
  `disable_fail(op, _attempt_id=<UUID inexistente>, error)`.
- Retorno **não** é `parent_terminal`; a chamada aborta com
  `attempt_not_found` (item 6). Idem se `_attempt_id` pertence a outra
  op-pai (retorna `attempt_mismatch`).
- Só depois de attempt válida a rota de no-op `parent_terminal` é
  possível.

### R3B343-T7 — `idempotency_payload_conflict` (item 2)
- Duas chamadas seriais com mesma `idempotency_key` mas
  `_parent_op_id` diferente (ou `_kind` diferente, ou `_snapshot`
  diferente). A segunda aborta com
  `idempotency_payload_conflict: key=… attempt_id=<A1>`. A A1 permanece
  intacta e no estado original.

Item 6 permanece **parcial** até a execução dos 12 probes r3-b.3.4.1,
dos 9 probes r3-b.3.4.2, dos 7 probes r3-b.3.4.3 e destes 7 probes
r3-b.3.4.4 (R3B342-T1 é substituído pelo R3B343-T1). Alinhamento
TS ↔ SQL (itens 7 e 15) continua pendente.

## Probes r3-b.3.4.4 (item 6, endurecimento adicional)

Sete probes bloqueantes adicionais. Complementam R3B343-T1..T7 e são
obrigatórios antes de qualquer conclusão do item 6.

### R3B344-T1 — parent disable + kind reactivate → attempt_kind_mismatch
- Op-pai em `user_auth_pending_ops` com `op_kind='disable'`, `state='started'`.
- Chamar `rpc_admin_user_attempt_open('user_auth_pending_ops', op, 'reactivate', k, s)`.
- Deve abortar com `attempt_kind_mismatch: parent_table=user_auth_pending_ops expected=disable got=reactivate`.
- Nenhuma linha em `user_op_attempts` é criada; `user_auth_pending_ops.current_attempt_id`
  permanece inalterado (item 1 + item 7).

### R3B344-T2 — parent password_reset + kind access_link
- Op-pai em `user_auth_pending_ops` com `op_kind='password_reset'`.
- Chamar `attempt_open(..., _kind='access_link', ...)` sob esse parent.
- Aborta com `attempt_kind_mismatch: … expected=password_reset got=access_link`.
- `current_attempt_id` da op-pai permanece NULL (item 1 + item 7).

### R3B344-T3 — convite com kind diferente de invite
- `parent_table='user_invitation_requests'`, `state='reserved'`.
- Chamar `attempt_open(..., _kind='reconcile', ...)` (ou qualquer valor ≠ 'invite').
- Aborta com `attempt_kind_mismatch: parent_table=user_invitation_requests expected=invite got=reconcile`.
- Nenhuma attempt criada. Repetir com `_kind='invite'` cria attempt normalmente
  (mesma op-pai, mesmo lock).

### R3B344-T4 — duas ops diferentes usando a mesma idempotency_key simultaneamente
- Op-pais A e B distintas (diferentes `parent_op_id`), ambas válidas para
  `attempt_open`. Duas transações concorrentes chamam `attempt_open` com a
  mesma `_idempotency_key='K'`, `_parent_op_id` diferente.
- A primeira adquire `pg_advisory_xact_lock(738002, hashtext('K'))`,
  insere a attempt e commita; a segunda espera no advisory lock.
- Ao liberar, a segunda relê `user_op_attempts` pela chave e aborta com
  `idempotency_payload_conflict: key=K attempt_id=<A1>` (item 2).
- Nenhuma delas falha com `unique_violation` bruta; A1 permanece intacta e
  no estado original.

### R3B344-T5 — tentativa nova após attempt confirmed
- Op-pai com uma attempt em `state='confirmed'` (por exemplo: C1 fechou
  attempt+parent atomicamente e op-pai está `confirmed`).
- Chamar `attempt_open` sobre a mesma op-pai (com qualquer payload).
- Aborta com `attempt_already_confirmed: attempt_id=<A> attempt_no=<n>`
  (item 3). Nenhuma nova attempt_no é criada.
- Se, artificialmente, a op-pai continuar em `state='started'` mas a
  última attempt for `confirmed`, o retorno é
  `parent_state_inconsistent: … attempt_state=confirmed parent_state=started`.

### R3B344-T6 — C2/C4 recebendo resultado atrasado de attempt antiga após parent terminal
- Op-pai `disable` com A1 aberta. A1 é `failed` via `disable_fail(op, A1, err)`
  → op-pai segue `started`. A2 aberta e depois `confirmed` via
  `disable_confirm(op, A2, outcome)` → op-pai vira `confirmed`.
- Resultado tardio: chamar `disable_fail(op, A1, err_atrasado)`.
- Retorno **não** é `parent_terminal`; é
  `{ok:true, noop:true, reason:'stale_attempt', attempt_id:A1, current_attempt_id:A2}`
  (item 4). Nenhuma mutação em `last_error`/auditoria.
- Idem para C4 sob op-pai `reactivate` confirmada.

### R3B344-T7 — nenhuma atualização de current_attempt_id em attempt_kind_mismatch
- Antes: `user_auth_pending_ops.current_attempt_id = NULL` (ou = A_prev).
- Chamada `attempt_open` divergente (kind incompatível com parent.op_kind).
- Após o `RAISE`, `SELECT current_attempt_id FROM user_auth_pending_ops WHERE id=op`
  retorna o mesmo valor de antes (NULL ou A_prev).
- Nenhuma linha em `user_op_attempts` é criada com aquele `_kind`; a
  transação abortada garante o rollback (item 1 + item 7).

Item 6 permanece **parcial** até a execução dos 12 probes r3-b.3.4.1,
dos 9 probes r3-b.3.4.2, dos 7 probes r3-b.3.4.3 e dos 7 probes
r3-b.3.4.4 acima. Alinhamento TS ↔ SQL (itens 7 e 15) continua
pendente.


## Probes r3-b.3.4.5 (item 6, reordenamento diagnóstico + remoção de user_status_change_ops + endurecimento de uq_user_op_attempts_idem)

Seis probes bloqueantes adicionais. Complementam R3B344-T1..T7 e o
probe R3B344-T5 (atualizado) e são obrigatórios antes de qualquer
conclusão do item 6. **Nota r3-b.3.4.5**: `R3B344-T5` passa a apontar
para `rpc_admin_user_attempt_open` e cobrir **os dois** caminhos
(`attempt_already_confirmed` e `parent_state_inconsistent`) — a
enumeração original é substituída por esta redação.

T3B, T4, T5 e T6 abaixo são **probes pré-migração** executados em
fixture controlada. As regras são estritas:

1. montar o estado legado somente em transação isolada ou banco descartável;
2. executar apenas o trecho de preflight correspondente;
3. comprovar o bloqueio e a mensagem esperada;
4. executar rollback integral;
5. nunca adulterar o ambiente real para produzir o cenário.

### R3B345-T1 — attempt_open: parent confirmed + última attempt confirmed
- Op-pai em `user_auth_pending_ops` com `state='confirmed'`.
- Última attempt (por `attempt_no` DESC) em `state='confirmed'`.
- Chamar `rpc_admin_user_attempt_open('user_auth_pending_ops', op, kind, k, s)`.
- Aborta com `attempt_already_confirmed: attempt_id=<A> attempt_no=<n>`.
- Nenhuma nova attempt é criada; `current_attempt_id` da op-pai não muda.
- A rejeição ocorre no bloco `attempt-history precedes parent_terminal in
  attempt_open`; jamais é classificada como `parent_terminal`.

### R3B345-T2 — attempt_open: parent aberto + última attempt confirmed
- Op-pai em `user_auth_pending_ops` com `state='started'` (drift real).
- Última attempt em `state='confirmed'`.
- Chamar `rpc_admin_user_attempt_open(...)`.
- Aborta com `parent_state_inconsistent: attempt_id=<A>
  attempt_state=confirmed parent_state=started`.
- Nenhuma nova attempt é criada; `current_attempt_id` não muda.
- A rejeição ocorre no mesmo bloco de attempt-history; jamais como
  `parent_terminal`.

### R3B345-T3A — invalid_parent_table antes de SQL dinâmico, lock ou INSERT
- Chamar `rpc_admin_user_attempt_open('user_status_change_ops', qualquer,
  qualquer, qualquer, qualquer)`.
- Aborta com `invalid_parent_table: user_status_change_ops`.
- A rejeição ocorre ANTES de qualquer `EXECUTE format(...)`, qualquer
  `SELECT ... FOR UPDATE` e qualquer INSERT em `user_op_attempts`. O CHECK
  e o parent guard não são exercitados neste probe.

### R3B345-T3B — INSERT direto com user_status_change_ops rejeitado pelo CHECK/guard
- Probe **pré-migração** em fixture transacional controlada.
- Tentar INSERT direto em `public.user_op_attempts` com
  `parent_table='user_status_change_ops'`.
- Rejeitado pelo CHECK `user_op_attempts_parent_table_check` e/ou pelo
  trigger `trg_user_op_attempts_parent_guard`.
- Rollback integral ao término.

### R3B345-T4 — linha legada com user_status_change_ops bloqueia o ALTER
- Probe **pré-migração** em fixture transacional controlada.
- Popular `public.user_op_attempts` com linha(s) cujo `parent_table` seja
  `'user_status_change_ops'` (bypassando temporariamente o CHECK/guard em
  fixture, ou usando um snapshot legado).
- Executar apenas o trecho §2.1 da migration.
- Aborta com `r3-b.3.4.5: user_op_attempts contém <n> linha(s) legadas com
  parent_table='user_status_change_ops'; regularizar manualmente. IDs: <ids>`.
- Rollback integral ao término.

### R3B345-T5 — índice homônimo divergente bloqueia com indexdef
- Probe **pré-migração** em fixture transacional controlada.
- Criar um índice com o nome `uq_user_op_attempts_idem` mas com definição
  divergente do contrato (por exemplo, sem `WHERE idempotency_key IS NOT NULL`,
  ou com INCLUDE, ou multi-coluna).
- Executar apenas o trecho §3.2 da migration.
- Aborta com `r3-b.3.4.5: uq_user_op_attempts_idem já existe com definição
  divergente do contrato (regularizar manualmente). indexdef atual: <def>`.
- Rollback integral ao término.

### R3B345-T6 — duplicidade de idempotency_key bloqueia antes da criação do índice
- Probe **pré-migração** em fixture transacional controlada.
- Populate `public.user_op_attempts` com duas ou mais linhas compartilhando
  a mesma `idempotency_key` (em fixture onde o índice ainda não existe).
- Executar apenas o trecho §3.1 da migration.
- Aborta com `r3-b.3.4.5: duplicidade de idempotency_key em
  public.user_op_attempts (regularizar manualmente antes de criar
  uq_user_op_attempts_idem): <chave>=[<ids>]; ...`.
- Rollback integral ao término.

Item 6 permanece **parcial** até a execução dos 12 probes r3-b.3.4.1,
dos 9 probes r3-b.3.4.2, dos 7 probes r3-b.3.4.3, dos 7 probes
r3-b.3.4.4 (com `R3B344-T5` atualizado nesta fatia), dos 6 probes
r3-b.3.4.5 e dos 2 probes r3-b.3.4.5.3 abaixo. Alinhamento TS ↔ SQL
(itens 7 e 15) continua pendente.

## Probes r3-b.3.4.5.3 (item 6, unificação preflight+CREATE de uq_user_op_attempts_idem)

### R3B3453-T1 — bloco único cria o índice quando ausente
- Probe **pré-migração** em transação isolada ou banco descartável.
- Garantir que **nenhum** objeto `public.uq_user_op_attempts_idem` exista
  (nem índice, nem qualquer outra relação homônima).
- Executar apenas o bloco único de §3.2 da migration.
- Esperado: o `CREATE UNIQUE INDEX uq_user_op_attempts_idem` é executado
  dentro do próprio bloco. Após a execução, o índice existe com:
  - `indrelid = 'public.user_op_attempts'::regclass`;
  - `indisunique = true`;
  - `indnkeyatts = 1` e `indnatts = 1` (sem `INCLUDE`);
  - única coluna-chave = `idempotency_key`;
  - predicado normalizado = `idempotency_key IS NOT NULL`.
- Nenhum SQLSTATE de colisão (`duplicate_table` / `duplicate_object` /
  `duplicate_relation`) é capturado — se uma sessão concorrente criasse
  objeto homônimo, o CREATE falharia bloqueando o pacote.
- Rollback integral ao término.

### R3B3453-T2 — bloco único valida e preserva índice pré-existente correto
- Probe **pré-migração** em transação isolada ou banco descartável.
- Criar previamente `public.uq_user_op_attempts_idem` exatamente conforme
  o contrato (`UNIQUE`, coluna-chave `idempotency_key`, `WHERE idempotency_key
  IS NOT NULL`, sem `INCLUDE`, single-column).
- Executar novamente o bloco único de §3.2 da migration.
- Esperado: todas as validações catalogais passam (índice, `indrelid`
  correto, `indisunique`, `indnkeyatts=1`, `indnatts=1`, coluna-chave e
  predicado normalizado); nenhum `CREATE` é emitido; nenhuma tentativa
  de recriação; nenhum erro. O índice pré-existente é preservado.
- Rollback integral ao término.

