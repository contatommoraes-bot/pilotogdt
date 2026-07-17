# admin-users-v18-manifest.md (revisão r3-b.3.4.5.3)

Pacote documental v18-r3-b.3.4.5.3. **Inerte**. Nenhum arquivo fora de
`docs/` foi modificado. Nenhum SQL, DDL ou DML foi executado. Nenhuma
migration real foi criada em `supabase/migrations/`. TypeScript
**inalterado** nesta fatia (permanece byte a byte igual a r3-b.3.4.5).
**Não candidata à aprovação final**: `§R` termina com `RAISE EXCEPTION
'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d'` como
último statement executável. **Item 6 permanece parcial**.




## Aviso — versão única da verdade

Este manifesto é a **única fonte autoritativa** de status. As seções
históricas mais adiante ("Correções r3-b …", "Correções r3-b.1 …",
"Correções r3-b.2 …", "Correções r3-a.1", "Correções r3-a.2",
"Correções aplicadas in-place em r3-b") permanecem no arquivo apenas
como registro cronológico. **Nenhuma daquelas seções deve ser lida
como evidência de implementação atual.** Qualquer afirmação lá
contida sobre itens concluídos, retornos padronizados, matriz
completa de 38 contratos, disable/reactivate assimétrico, access link
funcional, reconciliação real ou verificações finais do §R fica
**historicamente revogada por contradição** e substituída pela
tabela autoritativa desta seção. A evidência de qualquer item
concluído aponta para o **corpo atual** do SQL (`docs/admin-users-migration-v18.sql`)
ou do TypeScript (`docs/admin-users-server-functions-v18.ts`), não
para essas seções.

## Arquivos alterados por fatia

| Fatia | Alterados | Inalterados | Notas |
|---|---|---|---|
| r3-b.3.1 | 4: `migration-v18.sql`, `server-functions-v18.ts`, `v18-manifest.md`, `v18-manifest.sha256` | 15 | Remoção do §S3B3; ordem final; deduplicação TS `adminUserAccessLinkReissue`. |
| r3-b.3.2 | **3**: `server-functions-v18.ts`, `v18-manifest.md`, `v18-manifest.sha256` | 16 | Correção: `admin-users-migration-v18.sql` permaneceu **byte a byte** idêntico ao r3-b.3.1. Itens 3 e 4 aplicados no TS. |
| r3-b.3.3 | 3: `migration-v18.sql`, `v18-manifest.md`, `v18-manifest.sha256` | 16 | Item 5 (retornos padronizados) aplicado in-place nas RPCs A1/A2/A3/A6/A7/A8/A16/A18; limpeza do manifesto para versão única da verdade; TS inalterado. |
| r3-b.3.3.1 | 3: `migration-v18.sql`, `v18-manifest.md`, `v18-manifest.sha256` | 16 | Item 5 — correção mínima do replay idempotente em A1/A8/A16: carrega row persistida completa, valida identidade do payload, deriva retorno exclusivamente do persistido (incluindo `previous_op_id` via nova coluna `supersedes_id` em `user_access_link_ops`/`user_auth_pending_ops`), rejeita com `idempotency_payload_conflict` se a chave existir com payload diferente ou (A16) em outro `op_kind`. TS inalterado. |
| r3-b.3.3.2 | 4: `migration-v18.sql`, `test-plan-v18.md`, `v18-manifest.md`, `v18-manifest.sha256` | 15 | Item 5 — correções mínimas obrigatórias: (1) preflight bloqueante + `UNIQUE INDEX uq_access_link_idem` em `public.user_access_link_ops(idempotency_key)`; (2) `pg_advisory_xact_lock` determinístico por chave em A1/A8/A16 antes do primeiro `SELECT`; (3) comparação estendida do payload no replay; (4) `reason` + `target_email_snapshot` em `user_access_link_ops`/`user_auth_pending_ops`; (5) validação profile × Auth; (6) probes bloqueantes registrados. TS inalterado. |
| r3-b.3.4 | 3: `migration-v18.sql`, `v18-manifest.md`, `v18-manifest.sha256` | 16 | Item 6 — assimetria disable/reactivate aplicada nos corpos reais A6/A7 + C1..C4 (SQL). Item 9 (transportado): coluna `actor_user_id` em `user_access_link_ops` + replay com dupla comparação. TS **inalterado**. Bloqueio do §R preservado. |
| r3-b.3.4.1 | 4: `migration-v18.sql`, `test-plan-v18.md`, `v18-manifest.md`, `v18-manifest.sha256` | 15 | Item 6 — endurecimento in-place de A6 e C1..C4 no SQL: (a) **C1..C4 recebem `_attempt_id`** e validam integridade (attempt pertence à op-pai, `parent_table='user_auth_pending_ops'`, `op_kind` casado, attempt corrente = `MAX(attempt_no)`); attempt antiga retorna no-op `stale_attempt` sem alterar op-pai/perfil/auditoria terminal. (b) **C1/C3 idempotentes**: replay em op já `confirmed` com Auth compatível retorna `{ok:true,noop:true,state:'confirmed'}`; estado terminal incompatível rejeita `idempotent_conflict`; retry idêntico deixa de retornar `op_not_open`. (c) **C1 não regrava `status`/`status_changed_at`** — A6 já colocou o perfil em `disabled`; C1 apenas verifica que o perfil segue `disabled`, confirma `banned_until` real e fecha attempt+parent+auditoria na mesma transação. (d) **C1/C3 fecham attempt e op-pai atomicamente** (mesma transação PostgreSQL); a server function não deve mais chamar `attempt_close(confirmed)` antes de C1/C3. (e) **C2/C4 recebem `_attempt_id`** e fecham somente aquela attempt como `failed`, com `changed_fields=['last_error']`; parent segue `started`; resultado de attempt antiga não afeta tentativa mais nova (no-op `stale_attempt`); attempt já terminal → no-op idempotente. (f) **Autoria** de C1..C4 derivada da op-pai (`v_op.actor_user_id`/`v_op.actor_profile_id`); `actor_user_id` nunca é NULL nos audit rows terminais. (g) **A6 captura o status real do perfil** em `v_before_status`; transições permitidas explícitas: `active→disabled` e `pending→disabled`; `disabled→disabled` é rejeitado com `disable_noop_already_disabled`; demais valores rejeitados com `disable_transition_forbidden`. Envelope `before.status` reflete o valor real, nunca assume `active`. Assinaturas antigas de C1..C4 (`(uuid,jsonb)` e `(uuid,text)`) são adicionadas à lista de DROPs literais em §Q.0; as novas assinaturas `(uuid,uuid,jsonb)`/`(uuid,uuid,text)` são incorporadas às listas literais de §Q (ACL) e à VALUES esperada em §R (inventário de 38, com contagens A=17, C=14, R=7 preservadas). TS **inalterado** (alinhamento das novas assinaturas C1..C4 permanece como item 7 aberto e integra o item 15 — matriz de contratos). Bloqueio do §R preservado. |
| r3-b.3.4.2 | 4: `migration-v18.sql`, `test-plan-v18.md`, `v18-manifest.md`, `v18-manifest.sha256` | 15 | Item 6 — endurecimento adicional in-place no SQL, sem tocar TS: (1) `rpc_admin_user_attempt_open` serializa com a op-pai via `FOR UPDATE`; (2) Auth user ausente em C1/C3 → `auth_user_not_found`; (3) estado explícito da attempt em C1/C3; (4) C2/C4 respondem `parent_terminal` como no-op; (5) `current_attempt_id` gravado por `attempt_open` e comparado em C1..C4; (6) §R com novos checks; (7) 9 probes adicionais em `admin-users-test-plan-v18.md`. |
| r3-b.3.4.3 | 4: `migration-v18.sql`, `test-plan-v18.md`, `v18-manifest.md`, `v18-manifest.sha256` | 15 | Item 6 — endurecimento adicional in-place no SQL, sem tocar TS: (1) **`rpc_admin_user_attempt_open` valida estados por `parent_table`**; (2) replay idempotente movido para depois do lock; (3) `CREATE UNIQUE INDEX uq_user_op_attempts_one_started` + preflight; (4) `attempt_already_open` enquanto a corrente estiver `started`; (5) R3B343-T1 substitui R3B342-T1; (6) C2/C4 validam attempt antes do no-op terminal; (7) §R endurecido. TS **inalterado**. Bloqueio do §R preservado. |
| r3-b.3.4.4 | 4: `migration-v18.sql`, `test-plan-v18.md`, `v18-manifest.md`, `v18-manifest.sha256` | 15 | Item 6 — endurecimento adicional in-place no SQL, sem tocar TS: (1) **`rpc_admin_user_attempt_open` valida `_kind` contra a op-pai (attempt_kind_mismatch)**: `user_invitation_requests`→`invite`; `invitation_reconcile_ops`→`reconcile`; `user_access_link_ops`→`access_link`; `user_auth_pending_ops`→`parent.op_kind` literal (`disable`/`reactivate`/`password_reset`). Divergência aborta ANTES de qualquer INSERT e sem tocar `current_attempt_id`. **`user_status_change_ops` retirado da whitelist de attempts** até que exista mapeamento formal de op_kind. (2) **Serialização global determinística por `idempotency_key`** via `pg_advisory_xact_lock(738002, hashtext(_idempotency_key))`, adquirida DEPOIS do lock da op-pai e ANTES da leitura do índice; tolerância a `unique_violation` com releitura → `idempotency_payload_conflict`. Duas op-pai diferentes usando a mesma chave concorrentemente terminam em conflito estruturado, jamais em erro bruto de índice. (3) **Validação do estado da ÚLTIMA attempt**: nenhuma → cria; `failed`/`abandoned` → cria próxima; `started` → replay ou `attempt_already_open`; `confirmed` → aborta com `attempt_already_confirmed` (parent também `confirmed`) ou `parent_state_inconsistent` (parent ainda `started`). (4) **C2/C4 priorizam `stale_attempt`** sobre `parent_terminal`. (5) **R3B343-T2 corrigido**. (6) **Sete probes adicionais R3B344-T1..T7**. (7) **§R endurecido**. TS **inalterado**. Bloqueio do §R preservado. |
| r3-b.3.4.5 | 4: `migration-v18.sql`, `test-plan-v18.md`, `v18-manifest.md`, `v18-manifest.sha256` | 15 | Item 6 — reordenamento diagnóstico + remoção estrutural in-place no SQL, sem tocar TS: (1) **Reordenamento em `rpc_admin_user_attempt_open`** com marcadores literais `attempt-history` e `generic parent_terminal`; (2) **Remoção estrutural de `user_status_change_ops`** do contrato de attempts (preflight, CHECK renomeado, parent guard); (3) **Endurecimento de `uq_user_op_attempts_idem`** (§3.1 duplicidade, §3.2 divergência); (4) **§R com checks catalogais** (`pg_get_constraintdef`, `pg_get_functiondef`, `pg_index`, `pg_attribute`, `pg_get_expr`, marcadores por `strpos`); (5) Probes `R3B345-T1..T3A/T3B, T4, T5, T6`. TS **inalterado**. Bloqueio do §R preservado. Item 6 permanece **parcial**. |
| r3-b.3.4.5.3 (esta) | 4: `migration-v18.sql`, `test-plan-v18.md`, `v18-manifest.md`, `v18-manifest.sha256` | 15 | Item 6 — fatia corretiva mínima sobre `uq_user_op_attempts_idem`, sem tocar TS. (1) **Unificação preflight+CREATE em um único bloco DO §3.2**: resolução do nome via `pg_class` + `pg_namespace` **sem** filtrar `indrelid`; se nenhum objeto homônimo existir, o `CREATE UNIQUE INDEX uq_user_op_attempts_idem ... WHERE idempotency_key IS NOT NULL` é executado **dentro** do mesmo bloco; se existir, a validação catalogal roda no mesmo bloco (`relkind='i'`, `indrelid='public.user_op_attempts'::regclass`, `indisunique=true`, `indnkeyatts=1`, `indnatts=1`, coluna-chave `idempotency_key` via `pg_attribute`, predicado via `pg_get_expr` normalizado equivalente a `idempotency_key IS NOT NULL`). O segundo bloco DO que reconsultava por nome e criava condicionalmente **não existe mais**. Também **não existe mais** `CREATE UNIQUE INDEX IF NOT EXISTS` fora do bloco. (2) **Colisão concorrente é erro bloqueante**: nenhum SQLSTATE (`duplicate_table` / `duplicate_object` / `duplicate_relation`) é capturado por `EXCEPTION WHEN` no bloco unificado — o CREATE propaga qualquer falha de colisão. §3.1 (duplicidade de `idempotency_key`) preservado. §R inalterado (os mesmos checks catalogais r3-b.3.4.5 continuam confirmando o índice final). (3) Probes `R3B3453-T1` (bloco cria índice quando ausente) e `R3B3453-T2` (bloco valida e preserva índice pré-existente correto) adicionados em `admin-users-test-plan-v18.md`. TS **inalterado**. Bloqueio do §R preservado. Item 6 permanece **parcial**. |


## Tabela autoritativa de status (r3-b.3.4.1)



Fonte da verdade. Substitui todas as afirmações em seções históricas.

| # | Item | Estado | Localização do corpo real (evidência) |
|---|---|---|---|
| 3 | `assign/unassign_technician` usam `_target_profile_id` | **concluído** (r3-b.3) | `admin-users-server-functions-v18.ts`: handlers `adminUserAssignTechnician`/`adminUserUnassignTechnician` + linha `RPC_CONTRACT_MATRIX`. |
| 4 | `rpc_admin_user_ambiguous_metadata_flag` usa `_invitation_id`, `_auth_user_id`, `_raw_metadata`, `_kind` | **concluído** (r3-b.3.2) | `admin-users-server-functions-v18.ts`: catch do handler de password_reset + linha `RPC_CONTRACT_MATRIX`. |
| 5 | Retornos padronizados (`invitation_id`, `target_user_id`, `target_email`, `previous_op_id`) + replay idempotente exato | **parcial — SQL endurecido em r3-b.3.3.2 (unicidade real; advisory lock; payload estendido: reason/ator/tipo; `target_email_snapshot`; validação profile × Auth). Conclusão só após: (a) execução dos probes listados em `admin-users-test-plan-v18.md` §Item 5; (b) alinhamento TS ↔ envelope, incluindo A18 (`target_email` vs `email`) — reservado ao item 15.** | `admin-users-migration-v18.sql`: §C.6/§C.8 colunas `supersedes_id`, `reason`, `target_email_snapshot` + preflight/`uq_access_link_idem`; §F.A1/A8/A16 replay com `pg_advisory_xact_lock`, comparação estendida e binding-check. |
| 6 | Assimetria disable/reactivate real dentro de A6/A7 + C1..C4 vinculados a attempt | **parcial — SQL adicionalmente endurecido em r3-b.3.4.3: `rpc_admin_user_attempt_open` valida estados por `parent_table` (não universal `started`); replay idempotente executado APÓS o lock e comparando `parent_table`/`parent_op_id`/`op_kind`/`snapshot` (`idempotency_payload_conflict`); attempt concorrente sob a mesma op-pai retorna `replayed:true` para chamada idêntica ou aborta com `attempt_already_open` para chamada divergente; novo índice parcial `uq_user_op_attempts_one_started` + preflight bloqueante garantem no máximo uma attempt `started` por op-pai; nova `attempt_no` só é criada após `failed`/`abandoned`. C2/C4 validam attempt (`attempt_not_found`/`attempt_mismatch`) ANTES do no-op `parent_terminal`. §R agora exige `count=2` nas famílias C1/C3 e C2/C4, presença literal de `attempt_mismatch` em C2/C4, existência do índice parcial no catálogo e marcadores `user_invitation_requests`/`reserved`/`invitation_reconcile_ops`/`in_progress`/`attempt_already_open`/`idempotency_payload_conflict` no `prosrc` de `rpc_admin_user_attempt_open`. Bases r3-b.3.4.1 e r3-b.3.4.2 preservadas. Conclusão só após: (a) alinhamento TS ↔ server functions com as novas assinaturas C1..C4 (item 7); (b) execução dos 12 probes r3-b.3.4.1 + 9 probes r3-b.3.4.2 + 7 probes r3-b.3.4.3 (R3B342-T1 substituído por R3B343-T1) listados em `admin-users-test-plan-v18.md` §Item 6.** | `admin-users-migration-v18.sql`: §C.5 (índice parcial + preflight), §C.13 (attempt_open com regras por parent_table + replay pós-lock), §G C2/C4 (attempt-first, depois parent_terminal), §R (contagem 2, índice parcial, prosrc). |
| 7 | Conclusão transacional como RPC C pública (substitui `post_invite_start` no inventário sem alterar o total 38) | **aberto** | §G nova RPC C + §Q dicionários service_role + §R lista de 38. |
| 8 | Retry via `attempt_open` reabrindo attempt na mesma op-pai quando último em `failed/abandoned`, preservando `attempt_no`; sem coluna `reason`, sem estado `timeout` | **aberto** | §C.13 corpo real. |
| 9 | Autoria: `actor_user_id`/`actor_profile_id` preenchidos no início de cada RPC A/C que muta; sem trigger genérico apontando para coluna inexistente | **parcial — r3-b.3.4 adiciona coluna `actor_user_id` a `user_access_link_ops`; A8 persiste `actor_user_id = auth.uid()` e o replay compara ambos os IDs. A6/A7 já persistem `actor_user_id` no `user_auth_pending_ops`. Falta cobrir demais RPCs A/C mutantes (A2..A5, A10..A17, C5..C11) e adicionar checks em §R para cada tabela de op.** | §F A6/A7/A8 (aplicado); §F demais handlers + §G C5..C11 (aberto). |
| 10 | Entrega real do link: provedor `operation_id` **ou** remoção de `email_sent_at`; link/token nunca persistidos | **aberto** | TS handlers access-link/password-reset + tipos de outcome. |
| 11 | Reemissão funcional única com retorno real (op, previous_op_id), attempt, entrega real e conclusão transacional | **aberto** | TS `adminUserAccessLinkReissue` + §F A18. |
| 12 | `reconcile_next_page` real com outcomes fechados e mesma chave de página em SQL e TS | **aberto** | §G C37 corpo real + TS `nextReconcilePage`. |
| 13 | Substituir `rpc_admin_user_post_invite_start` no inventário pela conclusão transacional pública (item 7) | **aberto** | §Q lista literal + §R EXCEPT. |
| 14 | Remover incremento de `attempts_count` em A3 (renovação de `expires_at`); autoridade única em `user_op_attempts` | **aberto** | §F A3 + §I. |
| 15 | Materializar as 38 linhas da matriz de contrato | **aberto** | TS `RPC_CONTRACT_MATRIX`. |
| 16 | Bloco final do §R consultando `pg_proc` para owner/SECURITY DEFINER/search_path/ACL/volatilidade das 38 assinaturas literais, sem terminar em `NULL` | **aberto** | §R bloco final antes do `RAISE EXCEPTION`. |

Itens abertos permanecem formalmente pendentes até serem integrados
aos corpos reais em fatias subsequentes (`r3-b.3.4`, …), sempre
**dentro** dos blocos existentes. Nenhum apêndice será criado após o
§R. O `RAISE EXCEPTION` do §R permanece imutável até `r3-d`.

## Item 5 (esta fatia) — detalhamento

Todas as RPCs de mutação abaixo passaram a retornar o mesmo envelope
mínimo `{ ok, invitation_id?, op_id?, target_user_id?, target_email,
previous_op_id }`. O campo `previous_op_id` é `NULL` quando não há
op anterior de mesma natureza para o alvo; em A1 é preenchido no
caminho de supersede de reserva expirada; em A18 é o `_previous_op_id`
recebido; em A6/A7/A8/A16 é a op anterior de mesmo `op_kind`/`link_kind`
para o mesmo `target_profile_id`, encontrada por
`ORDER BY created_at DESC LIMIT 1`.

Contratos exatos aplicados in-place:

- `rpc_admin_user_invite_reserve` → `{ ok, invitation_id, target_email, previous_op_id, [replayed] }`.
- `rpc_admin_user_invite_cancel`  → `{ ok, invitation_id, target_email, previous_op_id }`.
- `rpc_admin_user_invite_renew`   → `{ ok, invitation_id, target_email, previous_op_id }`.
- `rpc_admin_user_disable_start`  → `{ ok, op_id, target_user_id, target_email, previous_op_id }`.
- `rpc_admin_user_reactivate_start` → idem disable.
- `rpc_admin_user_access_link_start` → `{ ok, op_id, target_user_id, target_email, previous_op_id, [replayed] }`.
- `rpc_admin_user_password_reset_start` → idem access_link_start.
- `rpc_admin_user_access_link_reissue` → `{ ok, op_id, target_user_id, target_email, previous_op_id }`.

Este contrato substitui os retornos anteriores (`{ ok, id }`,
`{ ok, op_id }`, `{ ok, op_id, target_user_id }`) sem alterar
assinaturas nem inventário. Nenhuma consumidora atual no TypeScript
foi ajustada nesta fatia — o alinhamento TS ↔ contrato de retorno
segue como item 15 (matriz completa). Registro: a consumidora TS
de `rpc_admin_user_access_link_reissue` ainda espera o campo `email`
enquanto a RPC retorna `target_email`; esse alinhamento permanece
formalmente reservado ao item 15.

## Item 5 — correção r3-b.3.3.1 (esta fatia)

Regra geral de idempotência aplicada:

```
mesma chave + mesmo payload     → mesmo resultado sem novo efeito
mesma chave + payload diferente → idempotency_payload_conflict
```

Correções mínimas aplicadas in-place no SQL, sem tocar o TypeScript:

- **A1 `rpc_admin_user_invite_reserve`**: replay carrega a reserva
  persistida completa por `idempotency_key` (`SELECT * INTO v_existing`),
  valida `email`, `full_name`, `requested_role`, `confirm_admin_change`
  contra o payload atual. Divergência → `idempotency_payload_conflict`.
  Retorno derivado exclusivamente do persistido:
  `invitation_id = v_existing.id`, `target_email = v_existing.email`,
  `previous_op_id = v_existing.supersedes_id`. Nunca mistura e-mail da
  chamada atual com ID de outra reserva.
- **A8 `rpc_admin_user_access_link_start`**: replay carrega a op
  persistida completa, valida `target_profile_id` e `link_kind`.
  Chave pertencente a outro alvo ou outro `link_kind` →
  `idempotency_payload_conflict`. `previous_op_id` agora é persistido
  na própria op via nova coluna `supersedes_id` no INSERT, e o replay
  retorna `v_replay.supersedes_id` — permitindo repetir exatamente o
  vínculo anterior da chamada original.
- **A16 `rpc_admin_user_password_reset_start`**: busca por
  `idempotency_key` exige `op_kind = 'password_reset'`. Chave existente
  em outro `op_kind` (`disable`/`reactivate`) →
  `idempotency_payload_conflict`. Valida `target_profile_id` e retorna
  `target_user_id`, `target_email` e `previous_op_id` (via
  `supersedes_id`) derivados do persistido, nunca do alvo informado
  na nova chamada.
- **Suporte de schema**: novas colunas `supersedes_id UUID REFERENCES …`
  em `public.user_auth_pending_ops` (§C.6) e
  `public.user_access_link_ops` (§C.8), adicionadas via
  `ADD COLUMN IF NOT EXISTS` logo após o `CREATE TABLE` correspondente
  — nenhuma alteração após o §R. A1 continua usando o `supersedes_id`
  já existente em `admin_internal.user_invitation_requests`.

A6/A7 (disable/reactivate) não expõem `_idempotency_key` no r3-b.3.3
e portanto não têm caminho de replay a corrigir nesta fatia.

Testes formais do item 5 (contrato de replay idempotente) foram
introduzidos em r3-b.3.3.2 no `admin-users-test-plan-v18.md`; ver
seção "Item 5 — probes bloqueantes (r3-b.3.3.2)".

## Item 5 — correção r3-b.3.3.2 (esta fatia)

Endurecimento mínimo aplicado in-place no SQL, **sem** tocar o TypeScript
e **sem** apêndice após o §R.

1. **Unicidade real da chave em access-link (item 1)**. Preflight
   bloqueante lista IDs duplicados de `idempotency_key` em
   `public.user_access_link_ops`; se houver duplicidade, aborta com
   `RAISE EXCEPTION` listando os IDs. Somente em base limpa é criado
   `CREATE UNIQUE INDEX IF NOT EXISTS uq_access_link_idem …
   WHERE idempotency_key IS NOT NULL`. Nenhuma linha é escolhida
   arbitrariamente.
2. **Concorrência idempotente (item 2)**. A1/A8/A16 executam
   `pg_advisory_xact_lock(hashtextextended('<rpc>:' || _idempotency_key, 0))`
   **antes** do primeiro `SELECT` do bloco de replay. Duas chamadas
   concorrentes com a mesma chave e mesmo payload convergem para o
   mesmo `invitation_id`/`op_id` e o mesmo envelope. Uma chamada
   jamais termina apenas em `unique_violation` — a segunda espera o
   lock, encontra a op persistida e retorna via replay.
3. **Payload estendido (item 3)**. A1 compara adicionalmente
   `reason`, `requested_by_user_id` (`auth.uid()`) e `requested_by`
   (perfil ator). A8/A16 persistem e comparam `reason`,
   `actor_profile_id`, `actor_user_id`, `target_profile_id`,
   `target_user_id` e o tipo (`link_kind`/`op_kind`). Divergência em
   qualquer campo → `idempotency_payload_conflict`.
4. **Snapshot inequívoco do e-mail (item 4)**. Colunas
   `target_email_snapshot CITEXT` em `public.user_access_link_ops` e
   `public.user_auth_pending_ops` são preenchidas na criação (A8/A16)
   a partir de `user_profiles.email`. O replay retorna
   `target_email_snapshot`; **não** reconsulta o e-mail atual. Para
   linhas legadas sem snapshot, o replay bloqueia com
   `target_email_snapshot_missing` (backfill inequívoco só quando o
   par `(target_profile_id, target_user_id)` for único; do contrário,
   intervenção manual auditada).
5. **Validação profile × Auth (item 5)**. No replay de A8/A16,
   confirma `user_profiles.auth_user_id = op.target_user_id`;
   divergência → `target_auth_binding_changed`. Nunca devolve
   `target_user_id` antigo junto a informações atuais de outro
   vínculo.
6. **Testes bloqueantes (item 6)**. Registrados no
   `admin-users-test-plan-v18.md` §Item 5 — cobrem replay idêntico,
   payload divergente, reason divergente, ator divergente, alvo
   divergente, `op_kind` divergente, concorrência simultânea,
   alteração posterior de e-mail (snapshot preservado), alteração
   do vínculo Auth (rejeitado) e preservação exata de
   `previous_op_id` e `target_email_snapshot`.

Item 5 permanece **parcial** até esses probes passarem e o
alinhamento TS ↔ envelope (item 15) fechar a diferença
`target_email` vs `email` esperada pela consumidora de A18.



## Item 6 e Item 9 — correção r3-b.3.4 (esta fatia)

Aplicado in-place no SQL, **sem** tocar o TypeScript e **sem** apêndice
após o §R.

### Item 6 — assimetria disable/reactivate

- **A6 `rpc_admin_user_disable_start`**: já adquiria `KEY_ADMIN_POOL`
  e travava o perfil `FOR UPDATE`; passa a **também** flipar
  `user_profiles.status='disabled'` na mesma transação, imediatamente
  após validar o último Admin ativo e criar a op-pai. `actor_user_id`
  passa a ser persistido em `user_auth_pending_ops` no INSERT. O
  banco fica em `disabled` mesmo que o Auth ban da server function
  falhe depois; o parent op segue `'started'` até o Auth ser
  verificado por `rpc_admin_user_disable_confirm`.
- **A7 `rpc_admin_user_reactivate_start`**: agora valida
  `user_profiles.status='disabled'` corrente e rejeita com
  `reactivate_requires_disabled_status: current=<x>` caso contrário.
  **NÃO** altera o status do banco — cria a op-pai de reativação com
  `actor_user_id` persistido; só `rpc_admin_user_reactivate_confirm`
  (C3) flipa para `'active'` após verificar `banned_until IS NULL` em
  `auth.users`.
- **C1/C3 (`disable_confirm`/`reactivate_confirm`)**: preservam a
  verificação obrigatória `auth_verified=true` **e** a checagem
  direta de `auth.users.banned_until` (nunca confiam somente no JSON
  enviado pela server function). C1 continua fazendo `status='disabled'`
  como no-op idempotente. C3 permanece como único caminho para
  `status='active'`.
- **C2/C4 (`disable_fail`/`reactivate_fail`)**: falha de attempt
  **não** encerra a op-pai. Registra `last_error` e audita, mas o
  parent op permanece `'started'` para permitir novo `attempt_open`.
  Resultado atrasado (parent já em estado terminal) devolve
  `{ ok, noop, state }` idempotentemente, sem sobrescrever a
  tentativa mais nova.
- **Ator**: `actor_user_id` e `actor_profile_id` de C1/C2/C3/C4
  continuam derivando exclusivamente da op-pai (`v_op.actor_*`),
  nunca do JSON da server function.

### Item 9 — autoria em `user_access_link_ops` (pendência transportada)

- Adicionada a coluna `actor_user_id UUID REFERENCES auth.users(id)`
  em `public.user_access_link_ops` (via `ADD COLUMN IF NOT EXISTS`
  logo após o `CREATE TABLE` correspondente).
- A8 (`rpc_admin_user_access_link_start`) passa a persistir
  `actor_user_id = auth.uid()` junto ao `actor_profile_id` no INSERT.
- O replay idempotente de A8 passa a comparar **ambos** os IDs
  (`actor_profile_id` e `actor_user_id`); divergência em qualquer um
  → `idempotency_payload_conflict`.
- As demais RPCs A/C mutantes (A2..A5, A10..A17, C5..C11) permanecem
  sem cobertura completa de dupla autoria — item 9 segue **parcial**
  até fatia subsequente.

### §R — verificações adicionais

- Consulta em `pg_indexes` valida a **definição literal** de
  `uq_access_link_idem` (colunas `(idempotency_key)` + predicate
  `WHERE idempotency_key IS NOT NULL`), fechando o gap do
  `CREATE INDEX IF NOT EXISTS`.
- Verifica presença da coluna `actor_user_id` em
  `public.user_access_link_ops` (item 9).

Nenhum bloco novo aparece após o `RAISE EXCEPTION` do §R; ambos os
checks foram inseridos **antes** do bloqueio de pacote parcial.

## Item 6 — correção r3-b.3.4.5 (esta fatia)

Aplicado in-place no SQL, **sem** tocar o TypeScript e **sem** apêndice
após o §R. Nenhuma execução SQL, DDL, DML ou migration real foi
autorizada nesta fatia; a alteração é exclusivamente documental.

### 1. Reordenamento diagnóstico em `rpc_admin_user_attempt_open`

Ordem obrigatória: (1) whitelist; (2) `invalid_parent_table` antes de
qualquer SQL dinâmico, lock ou INSERT; (3) resolução de schema;
(4) `SELECT ... FOR UPDATE` na op-pai; (5) carga da última attempt;
(6) `attempt_already_confirmed`/`parent_state_inconsistent` quando a
última attempt está `confirmed`; (7) só então `parent_terminal`
genérico; (8) demais validações (`attempt_kind_mismatch`, replay por
chave, uma única `started`, `attempt_already_open`, INSERT com
tolerância a `unique_violation`).

Dois marcadores literais e únicos foram inseridos no corpo:

```sql
-- r3-b.3.4.5: attempt-history precedes parent_terminal in attempt_open
-- r3-b.3.4.5: generic parent_terminal after attempt-history
```

C2/C4 mantêm a ordem r3-b.3.4.4 e não são alterados. Nomes
inexistentes (`rpc_admin_user_attempt_confirm`,
`rpc_admin_user_attempt_fail`) não aparecem no SQL. O probe
`R3B344-T5` passa a apontar `rpc_admin_user_attempt_open` e cobre os
dois caminhos (`attempt_already_confirmed`/`parent_state_inconsistent`).

### 2. Remoção estrutural de `user_status_change_ops`

- 2.1 Preflight `DO $iv$` sobre `public.user_op_attempts` bloqueia a
  migration com `RAISE EXCEPTION` listando os IDs sempre que houver
  linha legada com `parent_table='user_status_change_ops'`. Sem
  DELETE, sem correção automática, sem migração de dados.
- 2.2 Identificação dinâmica do CHECK sobre `parent_table` via
  `pg_get_constraintdef(c.oid)` (nunca `pg_constraint.consrc`):
  - 0 candidatos → bloquear;
  - mais de 1 candidato → bloquear e listar os `conname` encontrados;
  - exatamente 1 candidato → remover com
    `EXECUTE format('ALTER TABLE public.user_op_attempts DROP CONSTRAINT %I', v_conname)`
    e recriar com nome explícito e estável
    `user_op_attempts_parent_table_check`.
  Whitelist final: `user_invitation_requests`,
  `user_auth_pending_ops`, `user_access_link_ops`,
  `invitation_reconcile_ops`.
- 2.3 `admin_internal.user_op_attempts_parent_guard` passa a aceitar
  somente as quatro tabelas da whitelist final; nenhum branch, `CASE`
  ou fallback com `user_status_change_ops`.

### 3. Endurecimento de `uq_user_op_attempts_idem`

- 3.1 Preflight bloqueante detecta duplicidades por
  `GROUP BY idempotency_key HAVING count(*) > 1`, listando pares
  `chave=[ids]`. Sem correção automática.
- 3.2 Índice homônimo divergente é bloqueado via consulta a
  `pg_indexes` exibindo o `indexdef` atual; `CREATE UNIQUE INDEX IF
  NOT EXISTS` só é executado após ambos os preflights passarem.

### 4. §R — checks catalogais estruturados

- §4.1 `pg_get_constraintdef(c.oid)` valida
  `user_op_attempts_parent_table_check`: contém as 4 tabelas
  permitidas e **não** contém `user_status_change_ops`.
- §4.2 `pg_get_functiondef(...)` de
  `admin_internal.user_op_attempts_parent_guard` valida a mesma
  whitelist e ausência de `user_status_change_ops`.
- §4.3 `pg_index.indisunique=true`, `indnkeyatts=1`, `indnatts=1`
  (sem INCLUDE); coluna-chave resolvida por `pg_attribute` a partir
  de `indkey[0]` = `idempotency_key`; predicado via `pg_get_expr` e
  normalização (lowercase, remoção de parênteses, colapso de
  espaços) equivalente a `idempotency_key is not null`.
- §4.4 Ordem dos dois marcadores literais em
  `rpc_admin_user_attempt_open` via `pg_get_functiondef(...)` e
  `strpos`: ambos existem e `strpos(marker_history) <
  strpos(marker_generic)`. A verificação **não** usa a primeira
  ocorrência genérica do texto `parent_terminal` — apenas os
  marcadores literais r3-b.3.4.5.

### 5. Probes (`admin-users-test-plan-v18.md`)

- `R3B344-T5` atualizado (aponta `rpc_admin_user_attempt_open` e
  cobre os dois caminhos).
- `R3B345-T1..T3A/T3B, T4, T5, T6` adicionados. T3A separa o probe
  da RPC (rejeição em `invalid_parent_table` antes de SQL dinâmico,
  lock ou INSERT) do probe estrutural T3B (INSERT direto bloqueado
  pelo CHECK/guard). T3B, T4, T5 e T6 são **probes pré-migração**
  em fixture controlada, com montagem do estado legado, execução
  isolada do preflight, comprovação do bloqueio, e rollback
  integral. Nunca adulterar o ambiente real para produzir o
  cenário.

### 6. Pendências documentais

As referências desatualizadas em
`admin-users-unique-index-strategy-v18.md`,
`admin-users-server-functions-v18.md` e demais docs a
`user_status_change_ops` no contrato de attempts **não** foram
alteradas nesta fatia — ficam registradas como pendência documental
para uma fatia posterior. O escopo autorizado desta fatia é
rigorosamente restrito aos quatro arquivos abaixo.

## Item 6 — correção r3-b.3.4.5.3 (esta fatia)

Aplicado in-place no SQL, **sem** tocar o TypeScript e **sem** apêndice
após o §R. Nenhuma execução SQL, DDL, DML ou migration real foi
autorizada nesta fatia; a alteração é exclusivamente documental.
Escopo rigorosamente restrito ao ponto §3.2 de `uq_user_op_attempts_idem`
e aos probes correspondentes.

### 1. Unificação preflight + CREATE de `uq_user_op_attempts_idem`

O antigo par (bloco DO com `pg_indexes`/ILIKE + `CREATE UNIQUE INDEX IF
NOT EXISTS` fora do bloco) foi **substituído** por um único bloco `DO
$iv$` em §3.2. O bloco:

1. Resolve o nome `public.uq_user_op_attempts_idem` via `pg_class` +
   `pg_namespace` **sem** filtrar por `indrelid`. Isso detecta
   qualquer homônimo — índice associado a outra tabela ou objeto de
   `relkind` diferente de `i`.
2. Se `v_relkind IS NULL` (nenhum objeto homônimo), executa
   `EXECUTE 'CREATE UNIQUE INDEX uq_user_op_attempts_idem ON
   public.user_op_attempts(idempotency_key) WHERE idempotency_key IS
   NOT NULL'` **dentro** do próprio bloco e retorna. Não há mais um
   `CREATE UNIQUE INDEX IF NOT EXISTS` fora do bloco.
3. Se o objeto existir, validação catalogal completa: `relkind='i'`,
   `indrelid = 'public.user_op_attempts'::regclass`, `indisunique =
   true`, `indnkeyatts = 1`, `indnatts = 1` (sem `INCLUDE`), única
   coluna-chave `idempotency_key` via `pg_attribute` a partir de
   `indkey[0]`, e predicado obtido via `pg_get_expr(indpred, indrelid)`
   e normalizado (lowercase + remoção de parênteses/espaços) para
   `idempotency_keyisnotnull`.

O segundo bloco DO que reconsultava por nome e criava o índice quando
`v_relkind IS NULL` **não existe mais** — a criação ficou incorporada
ao bloco único. `CREATE UNIQUE INDEX IF NOT EXISTS` deixa de aparecer
no arquivo.

### 2. Colisão concorrente é erro bloqueante

O bloco unificado **não** possui `EXCEPTION WHEN duplicate_table`,
`WHEN duplicate_object` ou `WHEN duplicate_relation`. Se uma sessão
concorrente criar `uq_user_op_attempts_idem` entre a resolução
inicial e o `CREATE`, o `CREATE UNIQUE INDEX` falha e a exceção
propaga, abortando a migration. Nenhum SQLSTATE de colisão é
capturado ou ignorado — é regra explícita do plano r3-b.3.4.5.3.

### 3. §3.1 e §R preservados

- §3.1 (preflight de duplicidade real de `idempotency_key`) permanece
  como bloco separado antes de §3.2.
- §R **não é alterado**. Os mesmos checks catalogais introduzidos em
  r3-b.3.4.5 (`pg_index.indisunique`, `indnkeyatts=1`, `indnatts=1`,
  coluna-chave via `pg_attribute`, predicado via `pg_get_expr`)
  continuam validando o índice final independentemente de qual dos
  dois caminhos (CREATE novo ou preservação de índice pré-existente)
  o bloco §3.2 tenha percorrido.

### 4. Probes

Adicionados dois probes em `admin-users-test-plan-v18.md`:

- `R3B3453-T1` — bloco único cria o índice quando ausente.
- `R3B3453-T2` — bloco único valida e preserva índice pré-existente
  correto (nenhum CREATE emitido; nenhum erro).

Ambos são probes pré-migração em fixture controlada, com rollback
integral. `R3B3452-T1..T2` mencionados no plano original não foram
incorporados na base porque o próprio bloco unificado desta fatia
substitui a estratégia validada por eles.

### 5. Pendências documentais

`admin-users-unique-index-strategy-v18.md`,
`admin-users-server-functions-v18.md` e demais docs que referenciam
o antigo par preflight+CREATE **não** foram alterados nesta fatia —
pendência documental registrada para fatia posterior. Escopo desta
fatia restrito aos quatro arquivos do ZIP abaixo.

## Bloqueio §R

Preservado exatamente como r3-b.3.1/r3-b.3.2/r3-b.3.3/r3-b.3.3.2/
r3-b.3.4/r3-b.3.4.1/r3-b.3.4.2/r3-b.3.4.3/r3-b.3.4.4:

```sql
RAISE EXCEPTION
  'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
```

Continua sendo o último statement executável da migration. Item 6
permanece **parcial**.

## Arquivos do ZIP r3-b.3.4.5.3 (19 arquivos)

| Arquivo | Alterado em r3-b.3.4.5.3? |
|---|---|
| admin-users-v18-plan.md | não |
| admin-users-migration-v18.sql | **sim** (§3.2 unificado em um único bloco `DO $iv$`: resolução por nome via `pg_class`+`pg_namespace` sem filtrar `indrelid`; CREATE inline quando ausente; validação catalogal completa quando presente; `CREATE UNIQUE INDEX IF NOT EXISTS` externo removido; nenhum SQLSTATE de colisão capturado) |
| admin-users-server-functions-v18.md | não (pendência documental registrada) |
| admin-users-server-functions-v18.ts | não (TypeScript inalterado; hash preservado) |
| admin-users-test-plan-v18.md | **sim** (nova subseção "Probes r3-b.3.4.5.3" com `R3B3453-T1` e `R3B3453-T2`; texto de encerramento do item 6 atualizado) |
| admin-users-acl-snapshot-v18.md | não |
| admin-users-policies-snapshot-v18.md | não |
| admin-users-audit-registry-preview-v18.md | não |
| admin-users-baseline-check-v18.md | não |
| admin-users-role-baseline-v18.md | não |
| admin-users-extra-permissions-schema-v18.md | não |
| admin-users-first-access-audit-v18.md | não |
| admin-users-triggers-audit-v18.md | não |
| admin-users-v18-manifest.md | **sim** (este arquivo) |
| admin-users-v18-manifest.sha256 | **sim** (rehashed) |
| admin-users-admin-unconfirmed-v18.md | não |
| admin-users-role-decisions-v18.md | não |
| admin-users-role-repair-v18.sql | não |
| admin-users-unique-index-strategy-v18.md | não (pendência documental registrada) |

Total: 19 arquivos. Quatro alterados. TypeScript inalterado. §R como
último bloco executável. Item 6 permanece parcial.




---

# Seções históricas (não-autoritativas)

**Aviso:** o conteúdo abaixo permanece como registro cronológico
das fatias anteriores. Cada afirmação de "concluído", "aplicado",
"materializado" ou "verificado" nessas seções está **historicamente
revogada por contradição** com a Tabela autoritativa de status
acima. Nenhuma dessas seções deve ser lida como evidência de
implementação atual. Consultar sempre o corpo do SQL/TS.

## [histórico — r3-b.3.2] Itens 3–16 — mapa antigo (revogado)

A tabela publicada em r3-b.3.2 dessa forma está superseded pela
Tabela autoritativa desta fatia. Sua leitura é permitida apenas
como referência histórica de intenção; **não** como estado atual.

## [histórico — r3-b.2.1] Correção do parent guard (registro)

Retificação sobre o manifesto r3-b.2: a afirmação de que o parent
guard "já cobria `user_invitation_requests` em `public.%I`" era
**falsa**. A tabela nunca existiu em `public`. O r3-b.2.1
adicionou `'user_invitation_requests'` à whitelist do parent guard
e resolveu o schema como `admin_internal.%I` para as duas classes
canônicas. Registro histórico apenas.

## [histórico — r3-b.2] Correções aplicadas in-place (registro)

- Item 1: `attempt_open`/`attempt_close` alinhados a `op_kind`/`auth_snapshot`/`auth_error`.
- Item 2 (whitelist RPC): `user_invitation_requests` na whitelist do `attempt_open`.
- Item 9: C11 sem `ON CONFLICT (invitation_id)`.
- Item 15: A5 rejeita destino `supervisor`/`consulta`.

## [histórico — r3-b.1] Correções aplicadas in-place (registro)

- Colunas canônicas: `op_kind`, `window_start/end`, `last_seen_created_at`.
- Parâmetros: `_requested_role`, `_full_name`, `_revoke_incompatible`, `_window_start/_window_end`.
- Convite real com `auth.admin.inviteUserByEmail`.
- `check_admin_active()` em R6/R7.
- Bloqueio de execução do §R mantido.

## [histórico — r3-a.1] Correções aplicadas (registro)

- CTE `observed` fechada no §R.
- §R passou a abortar via `RAISE EXCEPTION` explícito.
- §C.2 migração real de `user_roles`.
- §C.12 `metadata_incidents` sem UNIQUE em `invitation_id`.
- Trigger `op_attempts_terminal_guard` rejeitando qualquer UPDATE terminal.
- TS integralmente inalterado em r3-a.1 (alinhamento em r3-b).

## [histórico — r3-a.2] Matriz de RPCs congelada (registro)

Aritmética: `33 − 6 − 1 = 26 mantidas`; `26 + 12 = 38 finais`.
Inventário final = **38 RPCs** (A=17, C=14, R=7), 26 mantidas + 12
novas (das quais 6 substituem `ban_*/unban_*/change_status`).

### Tabela literal das 38 assinaturas finais (referência)

| # | código | classe | origem | TS | assinatura completa |
|---|---|---|---|---|---|
| 1 | A | authenticated | mantida | `inviteUser` | `public.rpc_admin_user_invite_reserve(text, text, app_role, text, boolean, text)` |
| 2 | A | authenticated | mantida | `cancelInvite` | `public.rpc_admin_user_invite_cancel(uuid, text)` |
| 3 | A | authenticated | mantida | `renewInvite` | `public.rpc_admin_user_invite_renew(uuid, text)` |
| 4 | A | authenticated | mantida | `updateUserFullName` | `public.rpc_admin_user_update_full_name(uuid, text, text)` |
| 5 | A | authenticated | mantida | `changeUserRole` | `public.rpc_admin_user_change_role(uuid, app_role, text, boolean, boolean)` |
| 6 | A | authenticated | mantida | `startAccessLink` | `public.rpc_admin_user_access_link_start(uuid, text, text, text)` |
| 7 | A | authenticated | mantida | `grantExtraPermission` | `public.rpc_admin_user_grant_extra_permission(uuid, text, text)` |
| 8 | A | authenticated | mantida | `revokeExtraPermission` | `public.rpc_admin_user_revoke_extra_permission(uuid, text, text)` |
| 9 | A | authenticated | mantida | `startReconcile` | `public.rpc_admin_user_reconcile_start(timestamp with time zone, timestamp with time zone, integer)` |
| 10 | A | authenticated | mantida | (interno) | `public.rpc_admin_user_watchdog_start(text, uuid)` |
| 11 | A | authenticated | mantida | `assignTechnician` | `public.rpc_admin_user_assign_technician(uuid, uuid, text)` |
| 12 | A | authenticated | mantida | `unassignTechnician` | `public.rpc_admin_user_unassign_technician(uuid, uuid, text)` |
| 13 | A | authenticated | mantida | `startPasswordReset` | `public.rpc_admin_user_password_reset_start(uuid, text, text)` |
| 14 | A | authenticated | mantida | `finalizeFirstAccess` | `public.rpc_admin_user_finalize_first_access()` |
| 15 | C | service_role | mantida | `confirmPasswordReset` (interno) | `public.rpc_admin_user_password_reset_confirm(uuid, jsonb)` |
| 16 | C | service_role | mantida | `completeAccessLink` (interno) | `public.rpc_admin_user_access_link_complete(uuid, jsonb)` |
| 17 | C | service_role | mantida | `failAccessLink` (interno) | `public.rpc_admin_user_access_link_fail(uuid, text)` |
| 18 | C | service_role | mantida | (interno) | `public.rpc_admin_user_post_invite_start(uuid, uuid)` |
| 19 | C | service_role | mantida | `completeReconcile` (interno) | `public.rpc_admin_user_reconcile_complete(uuid, jsonb)` |
| 20 | C | service_role | mantida | `failReconcile` (interno) | `public.rpc_admin_user_reconcile_fail(uuid, text)` |
| 21 | C | service_role | mantida | `flagAmbiguousMetadata` (interno) | `public.rpc_admin_user_ambiguous_metadata_flag(uuid, uuid, jsonb, text)` |
| 22 | R | authenticated | mantida | `getMyAccessState` | `public.rpc_get_my_access_state()` |
| 23 | R | authenticated | mantida | `listUserProfiles` | `public.rpc_admin_list_user_profiles(integer, integer)` |
| 24 | R | authenticated | mantida | `getUserRoleHistory` | `public.rpc_admin_get_user_role_history(uuid)` |
| 25 | R | authenticated | mantida | `getUserAudit` | `public.rpc_admin_get_user_audit(uuid, integer)` |
| 26 | R | authenticated | mantida | `listInvitations` | `public.rpc_admin_list_invitations(text)` |
| 27 | A | authenticated | nova (substitui `ban_start`) | `disableUser` | `public.rpc_admin_user_disable_start(uuid, text)` |
| 28 | C | service_role | nova (substitui `ban_confirm`) | `confirmDisable` (interno) | `public.rpc_admin_user_disable_confirm(uuid, jsonb)` |
| 29 | C | service_role | nova (substitui `ban_fail`) | `failDisable` (interno) | `public.rpc_admin_user_disable_fail(uuid, text)` |
| 30 | A | authenticated | nova (substitui `unban_start`) | `reactivateUser` | `public.rpc_admin_user_reactivate_start(uuid, text)` |
| 31 | C | service_role | nova (substitui `unban_confirm`) | `confirmReactivate` (interno) | `public.rpc_admin_user_reactivate_confirm(uuid, jsonb)` |
| 32 | C | service_role | nova (substitui `unban_fail`) | `failReactivate` (interno) | `public.rpc_admin_user_reactivate_fail(uuid, text)` |
| 33 | C | service_role | nova | `openAttempt` (interno) | `public.rpc_admin_user_attempt_open(text, uuid, text, text, jsonb)` |
| 34 | C | service_role | nova | `closeAttempt` (interno) | `public.rpc_admin_user_attempt_close(uuid, text, jsonb, text)` |
| 35 | A | authenticated | nova | `reissueAccessLink` | `public.rpc_admin_user_access_link_reissue(uuid, text)` |
| 36 | R | authenticated | nova | `listExtraPermissions` | `public.rpc_admin_user_extra_permission_list(uuid)` |
| 37 | C | service_role | nova | `nextReconcilePage` (interno) | `public.rpc_admin_user_reconcile_next_page(uuid)` |
| 38 | R | authenticated | nova | `listUsers` | `public.rpc_admin_user_list(text, integer, integer)` |

Contagens por eixo: A=17, C=14, R=7; authenticated=24, service_role=14.

## Correções pendentes agrupadas

- Registry, emissores históricos, guards, envelope, policies, matriz
  role×action e extras → **r3-c**.
- Documentação final e testes integrais + remoção do bloqueio explícito
  do §R e habilitação da matriz → **r3-d**.

Fim.
