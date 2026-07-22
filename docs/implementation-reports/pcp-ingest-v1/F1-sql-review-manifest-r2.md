# F1 SQL Review Manifest r2

Status: **RASCUNHO DOCUMENTAL** para revisão. Substitui integralmente
`F1-sql-review-manifest-r1.md`. Nenhum SQL foi executado. Nenhum arquivo
de produção foi alterado. **F1-EXEC permanece não autorizada.**

Base normativa: `F0-4-pre-f1-architectural-decisions-r1.md` (APROVADO,
imutável) + `F1-technical-plan-r2-final.md` (APROVADO com erratas
E1..E6) + "CORREÇÃO FINAL F1-DOC SQL — PACOTE r2" itens 1..10.

## 1. Arquivos entregues nesta fatia

| Arquivo | SHA-256 |
|---|---|
| `docs/implementation-reports/pcp-ingest-v1/F1-schema-preflight-r2.md`     | (real — publicado na mensagem de entrega via `sha256sum`) |
| `docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r2.sql`     | (real — publicado na mensagem de entrega via `sha256sum`) |
| `docs/implementation-reports/pcp-ingest-v1/F1-test-plan-r2.sql`           | (real — publicado na mensagem de entrega via `sha256sum`) |
| `docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest-r2.md`  | `normalized_self_sha256` — ver §12 |

Os SHAs reais dos três arquivos externos são publicados via
`sha256sum` na mensagem de entrega. O SHA real deste manifesto varia
com esses SHAs e por isso não é gravado dentro dele.

## 2. Inventário completo de objetos propostos (r2)

### Extensões
- `pgcrypto` (idempotente).

### Tipos ENUM
- `public.pcp_ingestion_status` (active, succeeded, failed, orphaned)
- `public.pcp_attempt_state` (reserved, uploaded, processing, succeeded,
  failed_retryable, failed_terminal, expired, orphaned)
- `public.pcp_integrity_cause` (sha_mismatch, size_mismatch,
  object_missing, object_path_conflict, unknown)
- **NOVO r2:** `public.pcp_error_code` (transient_storage_error,
  transient_worker_error, transient_dependency_timeout,
  content_integrity_conflict, schema_validation_failed,
  invariant_violated, unrecoverable_processing_error).

### Helpers
- `pcp_hash_token(text, text) → bytea`
- `pcp_bytea_eq_ct(bytea, bytea) → boolean`
- `pcp_norm_extracted_at(timestamptz) → text`
- **NOVO r2:** `pcp_error_message_for(text, pcp_error_code) → text`
- `pcp_normalize_counters(jsonb, text) → jsonb` — assinatura agora
  inclui `_result` (item 6).
- `pcp_normalize_integrity_facts(jsonb) → jsonb`
- `pcp_finalization_digest(uuid,text,jsonb,text,jsonb, text) → bytea`
  — agora inclui `_error_code` no digest (item 6).

### Trigger functions
- `pcp_ingestions_check_current_attempt()` — constraint trigger
  DEFERRABLE (inalterada).
- **NOVO r2:** `pcp_check_attempt_batch_mirror()` — constraint trigger
  DEFERRABLE em `pcp_ingestion_attempts`.
- **NOVO r2:** `pcp_check_batch_attempt_mirror()` — constraint trigger
  DEFERRABLE em `import_batches`.

### Tabelas novas
- `public.pcp_ingestions` (agora com `succeeded_attempt_id` e CHECK
  `pcp_ingestions_succeeded_shape_chk`).
- `public.pcp_ingestion_attempts` (agora com
  `processing_lease_holder`, `finalization_lease_holder`, snapshot
  `open_layout_version` / `open_file_name` / `open_file_hash`
  / `open_total_rows` / `open_lease_holder` / `open_lease_version`,
  `finalization_error_code`, e CHECKs adicionais de integridade,
  error_code e open snapshot).

### Tabelas alteradas
- `public.import_batches`
  - `imported_by` → NULL permitido;
  - novas colunas `actor_kind`, `origin`, `pcp_attempt_id`;
  - CHECK `import_batches_actor_shape_chk`;
  - UNIQUE parcial `import_batches_pcp_attempt_uk`;
  - Policy SELECT `import_batches_select_own_or_mgmt` reescrita.
  - **NOVO r2 — ACL corrigida (item 8):**
    `REVOKE ALL FROM PUBLIC, anon, authenticated;`
    `GRANT SELECT TO authenticated;`
    `GRANT ALL TO service_role;`

### FKs
- `pcp_ingestion_attempts.ingestion_id → pcp_ingestions(id)` ON DELETE RESTRICT.
- `pcp_ingestion_attempts.import_batch_id → import_batches(id)` ON DELETE RESTRICT.
- `import_batches.pcp_attempt_id → pcp_ingestion_attempts(id)` ON DELETE RESTRICT.
- `pcp_ingestions.current_attempt_id → pcp_ingestion_attempts(id)`
  DEFERRABLE INITIALLY DEFERRED (FK circular).
- **NOVO r2:** `pcp_ingestions.succeeded_attempt_id → pcp_ingestion_attempts(id)`
  DEFERRABLE INITIALLY DEFERRED.

### RPCs (SECURITY DEFINER, owner postgres,
  `search_path = pg_catalog, public, pg_temp`, EXECUTE só service_role)
- `pcp_prepare(text, bigint, integer, date, timestamptz, text, bytea) → jsonb`
- `pcp_commit_begin(uuid, text, integer, text, text, interval) → jsonb`
- `pcp_lease_renew(uuid, text, integer, text, interval) → jsonb`
- `pcp_lease_takeover(uuid, text, text, interval) → jsonb`
- **NOVA assinatura r2:**
  `pcp_open_import_batch_system(uuid, text, integer, text, text, text, text, integer) → uuid`
  — inclui `_processing_lease_holder text` como 4º argumento.
- **NOVA assinatura r2:**
  `pcp_finalize(uuid, text, integer, text, text, jsonb, text, jsonb, pcp_error_code) → jsonb`
  — inclui `_processing_lease_holder text` como 4º argumento; substitui
  `_error_message text` por `_error_code pcp_error_code`.

## 3. Assinaturas exatas das RPCs (r2)

```
pcp_prepare(
  _sha256                 text,
  _size_bytes             bigint,
  _row_count              integer,
  _reference_date         date,
  _extracted_at           timestamptz,
  _github_run_id          text,
  _reservation_token_hash bytea
) RETURNS jsonb

pcp_commit_begin(
  _attempt_id                 uuid,
  _reservation_token          text,
  _reservation_token_version  integer,
  _new_processing_lease_token text,
  _holder                     text,
  _lease_ttl                  interval
) RETURNS jsonb

pcp_lease_renew(
  _attempt_id    uuid,
  _lease_token   text,
  _lease_version integer,
  _holder        text,
  _extend_by     interval
) RETURNS jsonb

pcp_lease_takeover(
  _attempt_id      uuid,
  _new_lease_token text,
  _new_holder      text,
  _lease_ttl       interval
) RETURNS jsonb

pcp_open_import_batch_system(
  _attempt_id               uuid,
  _processing_lease_token   text,
  _processing_lease_version integer,
  _processing_lease_holder  text,
  _layout_version           text,
  _file_name                text,
  _file_hash                text,
  _total_rows               integer
) RETURNS uuid

pcp_finalize(
  _attempt_id               uuid,
  _processing_lease_token   text,
  _processing_lease_version integer,
  _processing_lease_holder  text,
  _result                   text,
  _counters                 jsonb,
  _integrity_cause          text,
  _integrity_facts          jsonb,
  _error_code               public.pcp_error_code
) RETURNS jsonb
```

Nenhuma RPC recebe hash como bearer. Apenas `pcp_prepare` e
`pcp_lease_takeover` produzem/renovam credenciais brutas; os tokens
brutos existem só em memória do chamador.

## 4. Matriz completa de resoluções de `pcp_prepare` (r2)

| Estado da ingestão | Estado da attempt corrente | github_run_id | Resolução |
|---|---|---|---|
| (inexistente)   | — | qualquer     | `new_ingestion` |
| active/failed   | reserved (mesmo run) | igual | `replay` (rotaciona token/versão) |
| active/failed   | reserved (outro run) | diff  | `previous_attempt_blocks_new` (erro) |
| active/failed   | failed_retryable / expired | qualquer | `new_attempt` |
| active/failed   | processing / uploaded / succeeded | qualquer | `previous_attempt_blocks_new` / `ingestion_state_forbids_new_attempt` |
| **succeeded**   | (qualquer)  | **igual OU diff** | **`duplicate` (sem mutação)** |
| orphaned        | (qualquer)  | qualquer          | `ingestion_state_forbids_new_attempt` |

## 5. Matriz completa de códigos de erro (MESSAGE) (r2)

| Código | Emitido por | Contexto |
|---|---|---|
| `sha256_invalid` | pcp_prepare | SHA fora do padrão |
| `size_bytes_invalid` | pcp_prepare | size <= 0 |
| `row_count_invalid` | pcp_prepare | row_count < 0 |
| `prepare_arg_invalid` | pcp_prepare | args ausentes/hash != 32 bytes |
| `content_metadata_conflict` | pcp_prepare | metadados divergentes |
| `ingestion_state_forbids_new_attempt` | pcp_prepare | status ∉ (active, failed) |
| `previous_attempt_blocks_new` | pcp_prepare | current_attempt não retryable/expired |
| `commit_begin_arg_invalid` | pcp_commit_begin | argumentos nulos ou TTL <= 0 ou holder vazio |
| `attempt_not_found` | todas | attempt inexistente |
| `invalid_state` | commit_begin / open_batch / finalize | estado incompatível |
| `reservation_expired` | commit_begin | commit_deadline passado |
| `reservation_token_superseded` | commit_begin | versão diferente |
| `reservation_token_invalid` | commit_begin | hash não confere |
| `lease_renew_arg_invalid` | lease_renew | extend_by nulo/<=0 |
| `lease_takeover_arg_invalid` | lease_takeover | ttl nulo/<=0 ou holder vazio |
| `lease_expired` | renew / open_batch / finalize | lease expirado |
| `lease_not_expired` | lease_takeover | tentativa antes da expiração |
| `lease_superseded` | renew / open_batch / finalize | versão diferente |
| `lease_invalid` | renew / open_batch / finalize | hash/holder não confere |
| `open_batch_arg_invalid` | open_batch | args nulos/hash inválido/total<0 |
| `open_batch_content_mismatch` | open_batch | file_hash ≠ ingestion.sha256 ou total_rows ≠ ingestion.row_count |
| `source_not_found` | open_batch | data_sources sem `code='connect' AND active=true` |
| `idempotent_conflict` | commit_begin / open_batch / finalize | replay com token/versão/holder/metadado/resultado/digest divergente |
| `invalid_result` | finalize | _result fora do enum |
| `finalize_arg_invalid` | finalize | holder vazio |
| `error_code_not_allowed` | finalize | code fora da whitelist para o resultado |
| `error_code_required` | finalize | failed_* sem code |
| `integrity_pair_invalid` | finalize | cause/facts não pareados |
| `integrity_requires_terminal` | finalize | cause com result != failed_terminal |
| `integrity_requires_content_conflict` | finalize | cause + error_code != content_integrity_conflict |
| `counters_invalid` | finalize / pcp_normalize_counters | chave desconhecida, tipo errado, negativo, excede int32, soma != totalRows (succeeded), totalRows != ingestion.row_count, totalRows != batch.total_rows, faltando required |
| `integrity_facts_rejected` | finalize / pcp_normalize_integrity_facts | chave/tipo fora da whitelist |
| `batch_update_row_count_mismatch` | finalize | UPDATE afetou !=1 linha |
| `current_attempt_not_found` | trigger | attempt referenciado inexistente |
| `current_attempt_ingestion_mismatch` | trigger | attempt de outra ingestion |
| `attempt_batch_mirror_mismatch` | trigger | espelho inconsistente |
| `batch_attempt_mirror_mismatch` | trigger | espelho inconsistente |

## 6. Matriz de ACL (r2)

| Objeto | anon | authenticated | service_role |
|---|---|---|---|
| pcp_ingestions            | — (REVOKE ALL) | — (REVOKE ALL) | ALL |
| pcp_ingestion_attempts    | — (REVOKE ALL) | — (REVOKE ALL) | ALL |
| **import_batches (r2)**   | — (REVOKE ALL) | SELECT via policy `own_or_mgmt` | ALL |
| Todas as RPCs pcp_*       | — | — | EXECUTE |
| Helpers pcp_*             | — | — | EXECUTE |
| fn_open_import_batch (existente) | — | EXECUTE (inalterado) | EXECUTE |
| fn_close_import_batch_success/error (existentes) | — | EXECUTE (inalterado) | EXECUTE |

`pcp_ingestions` e `pcp_ingestion_attempts` têm RLS habilitada **sem**
policies. `import_batches` mantém a RLS existente e ganha ACL mínima
explícita para corrigir a herança ampla observada no snapshot da r1.

## 7. Constraints, triggers e índices (r2)

- `pcp_ingestions_source_sha_uk` UNIQUE(source, sha256).
- `pcp_ingestions.sha256 CHECK ('^[0-9a-f]{64}$')`.
- `pcp_ingestions_succeeded_shape_chk` CHECK.
- `pcp_ingestions_current_attempt_fk` FK DEFERRABLE.
- `pcp_ingestions_succeeded_attempt_fk` FK DEFERRABLE (novo).
- `pcp_ingestions_current_attempt_chk` CONSTRAINT TRIGGER DEFERRABLE.
- `pcp_attempts_lease_pair_consistency` CHECK (agora inclui holder).
- `pcp_attempts_final_pair_consistency` CHECK (agora inclui holder).
- `pcp_attempts_integrity_pair_chk` CHECK (novo).
- `pcp_attempts_integrity_terminal_chk` CHECK (novo).
- `pcp_attempts_error_code_shape_chk` CHECK (novo, por resultado).
- `pcp_attempts_open_snapshot_chk` CHECK (novo).
- `pcp_attempts_number_uk` UNIQUE(ingestion_id, attempt_number).
- `pcp_attempts_github_run_uk` UNIQUE(ingestion_id, github_run_id).
- `pcp_attempts_one_open_per_ingestion_uk` UNIQUE parcial.
- `pcp_attempts_one_batch_uk` UNIQUE parcial em import_batch_id.
- `import_batches_pcp_attempt_uk` UNIQUE parcial em pcp_attempt_id.
- `import_batches_actor_shape_chk` CHECK.
- **`pcp_attempt_batch_mirror_chk`** CONSTRAINT TRIGGER DEFERRABLE (novo).
- **`pcp_batch_attempt_mirror_chk`** CONSTRAINT TRIGGER DEFERRABLE (novo).

## 8. Migration atômica (item 7 da r2)

Todo o `F1-migration-draft-r2.sql` está envolvido em um único
`BEGIN;...COMMIT;`. Qualquer falha de DDL/DML durante a aplicação
desfaz integralmente o pacote. O bloco documental de ROLLBACK ao final
segue a mesma disciplina.

## 9. Ordem de aplicação (F1-EXEC — quando/se autorizada)

1. `BEGIN`
2. `CREATE EXTENSION IF NOT EXISTS pgcrypto`
3. `CREATE TYPE` (4 enums, incluindo `pcp_error_code`).
4. Helpers `pcp_hash_token`, `pcp_bytea_eq_ct`, `pcp_norm_extracted_at`,
   `pcp_error_message_for` + ALTER OWNER + REVOKE/GRANT.
5. `CREATE TABLE pcp_ingestions` + REVOKE/GRANT + ENABLE RLS.
6. `CREATE TABLE pcp_ingestion_attempts` + índices + REVOKE/GRANT
   + ENABLE RLS.
7. `CREATE FUNCTION` trigger + `CREATE CONSTRAINT TRIGGER
   pcp_ingestions_current_attempt_chk`.
8. `ALTER TABLE import_batches` (DROP NOT NULL, colunas, CHECK, UNIQUE,
   policy, ACL — REVOKE + GRANT).
9. `CREATE FUNCTION`s de mirror + `CREATE CONSTRAINT TRIGGER` em ambas
   as tabelas.
10. `CREATE FUNCTION` `pcp_normalize_counters`,
    `pcp_normalize_integrity_facts`, `pcp_finalization_digest`.
11. `CREATE FUNCTION` das 6 RPCs (+ ALTER OWNER, REVOKE/GRANT).
12. `ALTER TABLE pcp_ingestions ADD CONSTRAINT` FKs circulares.
13. `COMMIT`.

## 10. Rollback (ordem inversa)

Bloco documental ao final de `F1-migration-draft-r2.sql`, também
envolvido em `BEGIN;...COMMIT;`. Ordem essencial:

1. DROP FKs circulares (succeeded_attempt, current_attempt).
2. DROP das 6 RPCs.
3. DROP dos 3 helpers de normalização/digest.
4. DROP mirror triggers e funções mirror.
5. Restaurar ACL, policy, drop colunas, restaurar NOT NULL.
6. DROP trigger current_attempt + função.
7. DROP TABLE attempts, ingestions.
8. DROP helpers restantes.
9. DROP dos 4 ENUMs.

O `T29` de `F1-test-plan-r2.sql` **executa** esse rollback e verifica.

## 11. Aderência aos itens 1..10 da correção r2

- **1 duplicate após sucesso** — `pcp_prepare` retorna
  `resolution='duplicate'` sem qualquer mutação; vale para run_id
  igual OU diferente; testes T30 e T31.
- **2 janela de token** — baseline única `PCP_UPLOAD_TOKEN_TTL = 2h`,
  `token_may_remain_valid_until = last_upload_token_issued_at + 2h`;
  documentada na §7 do preflight r2; teste T43.
- **3 identidade do lease** — `_holder` obrigatório em commit_begin
  (replay compara holder), open_batch e finalize; coluna
  `finalization_lease_holder` persistida; replay terminal compara
  token+versão+holder+result+digest; testes T32, T33, T34.
- **4 open import batch** — primeira abertura valida
  `_file_hash = ingestion.sha256` e `_total_rows = ingestion.row_count`
  e `_total_rows >= 0` (`open_batch_content_mismatch`); persistido
  snapshot em `open_*` para replay; replay compara layout, file_name,
  file_hash, total_rows, token, versão e holder; testes T13, T35, T36, T37.
- **5 vínculo attempt ↔ batch** — mantidas as duas colunas espelho
  mais duas CONSTRAINT TRIGGERs DEFERRABLE (`pcp_attempt_batch_mirror_chk`
  e `pcp_batch_attempt_mirror_chk`) exigindo `attempt.import_batch_id =
  batch.id AND batch.pcp_attempt_id = attempt.id`; teste T42.
- **6 counters/erros** — `pcp_normalize_counters` passa a receber
  `_result` e exige counters completos para succeeded (soma = totalRows),
  limites int32; `pcp_finalize` remove `_error_message` livre; introduz
  enum `pcp_error_code` whitelisted por resultado; `error_message` é
  gerada server-side por `pcp_error_message_for`; `error_code` entra no
  digest; regras `cause NULL ⇔ facts NULL` e `cause ⇒ failed_terminal`;
  testes T20, T38, T39, T40, T41, T44.
- **7 migration atômica** — `BEGIN;...COMMIT;` cercando todo o pacote;
  rollback também cercado.
- **8 ACL import_batches** — `REVOKE ALL FROM PUBLIC, anon,
  authenticated; GRANT SELECT TO authenticated; GRANT ALL TO
  service_role;` preservando policy e as três RPCs manuais; ampliação
  do T25 cobrindo INSERT/UPDATE/DELETE/TRUNCATE/REFERENCES/TRIGGER
  ausentes para `anon` e `authenticated`.
- **9 testes** — T16 injeta triggers reais em `import_batches` e
  `pcp_ingestion_attempts` e prova rollback integral; T26 executa
  `SET CONSTRAINTS ... IMMEDIATE` na mesma asserção; T28 executa fluxo
  manual real com role `authenticated`; T29 aplica de fato o bloco de
  rollback e verifica. Novos T30..T44 cobrem: duplicate após succeeded,
  holder divergente em cada RPC, replay open_batch com cada metadado
  divergente, totalRows != ingestion, counters incompletos, error_code
  não autorizado, ausência da assinatura livre `_error_message`,
  divergência de espelho attempt/batch e TTL do upload token.
- **10 manifesto** — SHAs reais publicados na mensagem de entrega
  (não gravados dentro do arquivo, para manter reprodutibilidade).
  `normalized_self_sha256` recalculado pelo procedimento documentado
  em §12; o valor da r1
  (`b00e090970f900af677a71b6c6635eb1bc38e8ccafa7f24ff06f70ba85254236`)
  **NÃO se aplica** à r2, pois todo o conteúdo mudou (novos objetos,
  novas assinaturas, novas ACLs, novos testes). O novo valor
  normalizado deve ser recalculado com o mesmo procedimento pelo
  revisor.

## 12. Regra de auto-hash (`normalized_self_sha256`)

O valor real de SHA-256 deste arquivo depende do próprio conteúdo
(incluindo o campo SHA). O valor **normalizado** deve ser computado
assim:

1. Substituir a linha da §1 correspondente a este arquivo por
   `| ... | (self) |` (literal), preservando o restante do documento.
2. Normalizar quebras de linha para `\n` (LF).
3. Remover BOM se presente.
4. Aplicar `sha256sum` sobre o resultado.

O valor obtido deve ser reproduzível por qualquer revisor com o mesmo
procedimento. O SHA real do arquivo, no formato entregue no
repositório, é publicado apenas na mensagem de entrega, junto com os
SHAs reais dos três demais arquivos.

## 13. Confirmação de zero execução

- Nenhum `CREATE`/`ALTER`/`DROP`/`INSERT`/`UPDATE`/`DELETE` foi
  executado contra o projeto remoto nesta fatia.
- Nenhum arquivo em `src/`, `supabase/migrations/` ou qualquer outro
  caminho de produção foi criado ou modificado.
- Nenhuma Edge Function foi criada, alterada ou implantada.
- Nenhum workflow foi modificado.
- Nenhum robô foi acionado.
- Nenhum teste foi executado contra projeto remoto.
- Nenhum arquivo foi movido para `supabase/migrations/`.
- F1-EXEC permanece **não autorizada**.

## 14. Pontos abertos

Nenhum. Todos os itens 1..10 da correção r2 foram endereçados no par
`F1-migration-draft-r2.sql` + `F1-test-plan-r2.sql` +
`F1-schema-preflight-r2.md`. Qualquer alteração posterior deverá
gerar novo pacote r3 seguindo o mesmo formato.
