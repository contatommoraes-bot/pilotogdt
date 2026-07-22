# F1 SQL Review Manifest r1

Status: **RASCUNHO DOCUMENTAL** para revisão. Substitui integralmente
`F1-sql-review-manifest.md`. Nenhum SQL foi executado. Nenhum arquivo de
produção alterado. **F1-EXEC permanece não autorizada.**

Base normativa: `F0-4-pre-f1-architectural-decisions-r1.md` (APROVADO,
imutável) + `F1-technical-plan-r2-final.md` (APROVADO com erratas E1..E6)
+ correção "CORREÇÃO ÚNICA — F1-DOC SQL r1" (itens A..L).

## 1. Arquivos entregues nesta fatia

| Arquivo | SHA-256 |
|---|---|
| `docs/implementation-reports/pcp-ingest-v1/F1-schema-preflight-r1.md`   | (informado na mensagem de entrega) |
| `docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r1.sql`   | (informado na mensagem de entrega) |
| `docs/implementation-reports/pcp-ingest-v1/F1-test-plan-r1.sql`         | (informado na mensagem de entrega) |
| `docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest-r1.md`| `normalized_self_sha256` — ver §12 |

O SHA real deste manifesto varia conforme os SHAs dos três demais
arquivos aqui referenciados; por isso é publicado apenas na mensagem
de entrega, e não gravado dentro do próprio arquivo.

## 2. Inventário completo de objetos propostos

### Extensões
- `pgcrypto` (idempotente).

### Tipos ENUM
- `public.pcp_ingestion_status` (active, succeeded, failed, orphaned)
- `public.pcp_attempt_state` (reserved, uploaded, processing, succeeded,
  failed_retryable, failed_terminal, expired, orphaned)
- `public.pcp_integrity_cause` (sha_mismatch, size_mismatch,
  object_missing, object_path_conflict, unknown)

### Helpers (SQL / plpgsql, owner postgres, EXECUTE só service_role)
- `pcp_hash_token(text, text) → bytea` — separação de domínio.
- `pcp_bytea_eq_ct(bytea, bytea) → boolean` — comparação em tempo constante.
- `pcp_norm_extracted_at(timestamptz) → text` — formato do internal_path.
- `pcp_normalize_counters(jsonb) → jsonb` — whitelist fechada.
- `pcp_normalize_integrity_facts(jsonb) → jsonb` — whitelist fechada.
- `pcp_finalization_digest(uuid,text,jsonb,text,jsonb) → bytea`.

### Trigger function
- `pcp_ingestions_check_current_attempt()` (usado por constraint trigger
  `pcp_ingestions_current_attempt_chk` DEFERRABLE INITIALLY DEFERRED).

### Tabelas novas
- `public.pcp_ingestions`
- `public.pcp_ingestion_attempts`

### Tabelas alteradas
- `public.import_batches`
  - `imported_by` → NULL permitido;
  - novas colunas `actor_kind`, `origin`, `pcp_attempt_id`;
  - CHECK `import_batches_actor_shape_chk` (v.: system exige
    imported_by NULL + origin='pcp-connect' + pcp_attempt_id NOT NULL);
  - UNIQUE `import_batches_pcp_attempt_uk` (parcial).
  - Policy SELECT reescrita `import_batches_select_own_or_mgmt`.

### Índices
- `pcp_ingestions_source_sha_uk` (implícito pelo UNIQUE).
- `pcp_attempts_github_run_uk` UNIQUE(ingestion_id, github_run_id).
- `pcp_attempts_number_uk` UNIQUE(ingestion_id, attempt_number).
- `pcp_attempts_ingestion_state_idx` (ingestion_id, state).
- `pcp_attempts_one_open_per_ingestion_uk` UNIQUE parcial em state
  ∈ (reserved, uploaded, processing).
- `pcp_attempts_one_batch_uk` UNIQUE parcial em import_batch_id.
- `import_batches_pcp_attempt_uk` UNIQUE parcial em pcp_attempt_id.

### FKs
- `pcp_ingestion_attempts.ingestion_id → pcp_ingestions(id)` ON DELETE
  RESTRICT.
- `pcp_ingestion_attempts.import_batch_id → import_batches(id)` ON
  DELETE RESTRICT.
- `import_batches.pcp_attempt_id → pcp_ingestion_attempts(id)` ON
  DELETE RESTRICT.
- `pcp_ingestions.current_attempt_id → pcp_ingestion_attempts(id)`
  DEFERRABLE INITIALLY DEFERRED (FK circular criada por ALTER posterior).

### RPCs (SECURITY DEFINER, owner postgres,
  `search_path = pg_catalog, public, pg_temp`, EXECUTE só service_role)
- `pcp_prepare(text, bigint, integer, date, timestamptz, text, bytea) → jsonb`
- `pcp_commit_begin(uuid, text, integer, text, text, interval) → jsonb`
- `pcp_lease_renew(uuid, text, integer, text, interval) → jsonb`
- `pcp_lease_takeover(uuid, text, text, interval) → jsonb`
- `pcp_open_import_batch_system(uuid, text, integer, text, text, text, integer) → uuid`
- `pcp_finalize(uuid, text, integer, text, jsonb, text, jsonb, text, text) → jsonb`

## 3. Assinaturas exatas das RPCs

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
  _layout_version           text,
  _file_name                text,
  _file_hash                text,
  _total_rows               integer
) RETURNS uuid

pcp_finalize(
  _attempt_id               uuid,
  _processing_lease_token   text,
  _processing_lease_version integer,
  _result                   text,
  _counters                 jsonb,
  _integrity_cause          text,
  _integrity_facts          jsonb,
  _error_code               text,
  _error_message            text
) RETURNS jsonb
```

Nenhuma RPC recebe hash como bearer. Apenas `pcp_prepare` e
`pcp_lease_takeover` produzem/renovam credenciais brutas; os tokens
brutos existem só em memória do chamador.

## 4. Matriz completa de estados (attempt)

| origem \ destino | reserved | uploaded | processing | succeeded | failed_retryable | failed_terminal | expired | orphaned |
|---|---|---|---|---|---|---|---|---|
| (novo)     | pcp_prepare | — | — | — | — | — | — | — |
| reserved   | pcp_prepare (replay) | pcp_commit_begin | — | — | — | — | watchdog | reconciliação manual |
| uploaded   | — | pcp_commit_begin (replay) | pcp_open_import_batch_system | — | pcp_finalize(failed_*) | pcp_finalize(failed_*) | watchdog | reconciliação manual |
| processing | — | — | pcp_lease_renew / pcp_lease_takeover | pcp_finalize | pcp_finalize | pcp_finalize | watchdog | reconciliação manual |
| succeeded / failed_* / expired / orphaned | — | — | — | — | — | — | — | — (terminais) |

Transições explicitamente proibidas: qualquer volta a estado anterior;
qualquer transição lateral entre terminais.

## 5. Matriz completa de códigos de erro (MESSAGE)

| Código | Emitido por | Contexto |
|---|---|---|
| `sha256_invalid` | pcp_prepare | SHA fora de `^[0-9a-fA-F]{64}$` |
| `size_bytes_invalid` | pcp_prepare | size <= 0 |
| `row_count_invalid` | pcp_prepare | row_count < 0 |
| `prepare_arg_invalid` | pcp_prepare | reference_date/extracted_at/run/hash faltando |
| `content_metadata_conflict` | pcp_prepare | mesmo (source,sha) com metadados diferentes |
| `ingestion_state_forbids_new_attempt` | pcp_prepare | status ∉ (active, failed) |
| `previous_attempt_blocks_new` | pcp_prepare | attempt corrente não é reserved/failed_retryable/expired |
| `commit_begin_arg_invalid` | pcp_commit_begin | argumentos nulos ou TTL <= 0 |
| `attempt_not_found` | todas | attempt inexistente |
| `invalid_state` | commit_begin / open_batch / finalize | estado corrente incompatível |
| `reservation_expired` | commit_begin | commit_deadline passado |
| `reservation_token_superseded` | commit_begin | versão diferente |
| `reservation_token_invalid` | commit_begin | hash não confere |
| `lease_renew_arg_invalid` | lease_renew | extend_by nulo/<=0 |
| `lease_takeover_arg_invalid` | lease_takeover | ttl nulo/<=0 |
| `lease_expired` | renew / open_batch / finalize | lease expirado |
| `lease_not_expired` | lease_takeover | tentativa antes da expiração |
| `lease_superseded` | renew / open_batch / finalize | versão diferente |
| `lease_invalid` | renew / open_batch / finalize | hash/holder não confere |
| `source_not_found` | open_batch | `data_sources` sem `code='connect' AND active=true` |
| `idempotent_conflict` | commit_begin / open_batch / finalize | replay com token/versão/resultado/digest divergente |
| `invalid_result` | finalize | _result fora do enum permitido |
| `counters_invalid` | finalize / pcp_normalize_counters | chave desconhecida, tipo errado, negativo ou soma > totalRows |
| `integrity_facts_rejected` | finalize / pcp_normalize_integrity_facts | chave/tipo fora da whitelist |
| `batch_update_row_count_mismatch` | finalize | UPDATE de import_batches não afetou exatamente 1 linha |
| `current_attempt_not_found` | trigger current_attempt | attempt referenciado inexistente |
| `current_attempt_ingestion_mismatch` | trigger current_attempt | attempt pertence a outra ingestion |

## 6. Matriz de ACL

| Objeto | anon | authenticated | service_role |
|---|---|---|---|
| pcp_ingestions            | — (REVOKE ALL) | — (REVOKE ALL) | ALL |
| pcp_ingestion_attempts    | — (REVOKE ALL) | — (REVOKE ALL) | ALL |
| import_batches            | (herdado do owner; RLS ativa) | SELECT via policy `own_or_mgmt` reescrita | (herdado do owner) |
| Todas as RPCs pcp_*       | — | — | EXECUTE |
| Helpers pcp_*             | — | — | EXECUTE |
| fn_open_import_batch (existente) | — | EXECUTE (inalterado) | EXECUTE |
| fn_close_import_batch_success/error (existentes) | — | EXECUTE (inalterado) | EXECUTE |

`pcp_ingestions` e `pcp_ingestion_attempts` têm RLS habilitada **sem**
policies. Não há SELECT/INSERT/UPDATE/DELETE direto para
`anon`/`authenticated`.

## 7. Constraints e triggers

- `pcp_ingestions_source_sha_uk` UNIQUE(source, sha256).
- `pcp_ingestions.source CHECK (source = 'pcp-connect')`.
- `pcp_ingestions.sha256 CHECK ('^[0-9a-f]{64}$')`.
- `pcp_ingestions.size_bytes CHECK (>0)`, `row_count CHECK (>=0)`.
- `pcp_ingestions_current_attempt_fk` FK circular DEFERRABLE.
- `pcp_ingestions_current_attempt_chk` CONSTRAINT TRIGGER DEFERRABLE.
- `pcp_attempts_lease_pair_consistency` CHECK — todas as 4 colunas de
  lease NULL juntas ou NOT NULL juntas.
- `pcp_attempts_final_pair_consistency` CHECK — todas as 5 colunas de
  finalização NULL juntas ou NOT NULL juntas.
- `pcp_attempts_number_uk` UNIQUE(ingestion_id, attempt_number).
- `pcp_attempts_github_run_uk` UNIQUE(ingestion_id, github_run_id).
- `pcp_attempts_one_open_per_ingestion_uk` UNIQUE parcial.
- `pcp_attempts_one_batch_uk` UNIQUE parcial em import_batch_id.
- `import_batches_actor_shape_chk` CHECK.
- `import_batches_pcp_attempt_uk` UNIQUE parcial em pcp_attempt_id.

## 8. Ordem de aplicação (F1-EXEC — quando/se autorizada)

1. `CREATE EXTENSION IF NOT EXISTS pgcrypto`
2. `CREATE TYPE` (3 enums)
3. `CREATE FUNCTION` helpers (pcp_hash_token, pcp_bytea_eq_ct,
   pcp_norm_extracted_at) + ALTER OWNER + REVOKE/GRANT.
4. `CREATE TABLE pcp_ingestions` (sem FK circular) + REVOKE/GRANT +
   ENABLE RLS.
5. `CREATE TABLE pcp_ingestion_attempts` + índices + REVOKE/GRANT +
   ENABLE RLS.
6. `CREATE FUNCTION` trigger + CONSTRAINT TRIGGER.
7. `ALTER TABLE import_batches` (DROP NOT NULL de imported_by; novas
   colunas; CHECK; UNIQUE parcial; policy reescrita).
8. `CREATE FUNCTION` pcp_normalize_counters,
   pcp_normalize_integrity_facts, pcp_finalization_digest.
9. `CREATE FUNCTION` pcp_prepare, pcp_commit_begin, pcp_lease_renew,
   pcp_lease_takeover, pcp_open_import_batch_system, pcp_finalize
   (+ ALTER OWNER, REVOKE/GRANT em cada).
10. `ALTER TABLE pcp_ingestions ADD CONSTRAINT ... FK current_attempt_id`
    DEFERRABLE INITIALLY DEFERRED.

## 9. Rollback completo (ordem inversa)

Ver bloco documental ao final de `F1-migration-draft-r1.sql`. Ordem
essencial:

1. DROP FK circular.
2. DROP das 6 RPCs.
3. DROP dos 3 helpers de normalização/digest.
4. DROP trigger + trigger function.
5. DROP UNIQUE parcial `import_batches_pcp_attempt_uk`.
6. Restaurar policy SELECT original de import_batches.
7. DROP CHECK actor_shape.
8. DROP COLUMN pcp_attempt_id, origin, actor_kind.
9. Verificar ausência de linhas com imported_by NULL antes de
   `ALTER COLUMN imported_by SET NOT NULL`.
10. DROP TABLE pcp_ingestion_attempts, pcp_ingestions.
11. DROP dos helpers pcp_norm_extracted_at, pcp_bytea_eq_ct,
    pcp_hash_token.
12. DROP dos 3 ENUMs.

## 10. Aderência às erratas E1..E6 e à correção r1

- **A (SQL autossuficiente)** — removido índice ilustrativo
  `source_code_from_ingestion`; a identidade de tentativa passou a ser
  `(ingestion_id, github_run_id)` e `attempt_number` interno;
  `idempotency_key` foi eliminada. Advisory lock corrigido para
  `pg_advisory_xact_lock(bigint)` com `hashtextextended(v_source ||
  ':' || v_sha, 0)`.
- **B (identidade e prepare)** — `source` fixado em `'pcp-connect'`
  dentro da RPC; `idempotency_key` removida; `sha256` normalizado para
  minúsculas e validado por CHECK; entrada mínima conforme item B;
  replay reserved rotaciona hash/versão/deadline e não devolve token.
- **C (metadados imutáveis)** — comparação size/row_count/reference_date
  antes de qualquer mutação; `content_metadata_conflict` sem rotação.
- **D (tokens)** — helper `pcp_hash_token` com separação de domínio;
  comparação `pcp_bytea_eq_ct` em tempo constante; hash persistido
  nunca aceito como bearer (teste T24).
- **E (estados e lease)** — `uploaded` persistido; commit_begin
  idempotente com replay; introduzidos `pcp_lease_renew` e
  `pcp_lease_takeover`; fencing por versão.
- **F (import_batches)** — lote só em `pcp_open_import_batch_system`,
  exigindo lease vigente; autoridade única do vínculo em
  `import_batches.pcp_attempt_id` mais espelho unique em attempts;
  UNIQUE parciais em ambos os lados impedem múltiplos lotes por
  attempt; CHECK completo para `actor_kind='system'`.
- **G (finalização)** — digest server-side sobre attempt_id + result +
  counters normalizados + integrity_cause + integrity_facts
  normalizados; contadores e integrity_facts whitelisted; payload
  inválido rejeita com `integrity_facts_rejected` sem persistir;
  `integrity_facts_rejected` **removido do schema**; `error_code` e
  `error_message` neutros como colunas próprias; sucesso a partir de
  `uploaded` sem batch é rejeitado; UPDATE do batch exige exatamente 1
  linha afetada (`batch_update_row_count_mismatch`); replay terminal
  não exige lease vigente.
- **H (integridade referencial)** — `pcp_ingestions_current_attempt_chk`
  garante que `current_attempt_id` pertence à mesma ingestão.
- **I (ACL)** — RLS ON, zero policies em `pcp_ingestions` e
  `pcp_ingestion_attempts`; `REVOKE ALL FROM PUBLIC, anon,
  authenticated`; RPCs REVOKE de PUBLIC/anon/authenticated e GRANT
  apenas a service_role; `search_path = pg_catalog, public, pg_temp`.
- **J (testes executáveis)** — `F1-test-plan-r1.sql` reescrito com
  `\set ON_ERROR_STOP on`, guardrail exigindo tabela
  `public.pcp_local_test_marker`, helpers `assert_true` /
  `assert_raises`, uso exclusivo de blocos `DO $$ ... $$` para PERFORM
  e EXCEPTION.
- **K (preflight r1)** — `F1-schema-preflight-r1.md` acrescenta
  dependências de `imported_by` (nenhuma view/trigger dependente),
  privilégios efetivos observados no `relacl`, owner e search_path das
  três RPCs legadas, code ativo `connect` em `data_sources`, e
  confirmação de que `imported_by DROP NOT NULL` não quebra objetos.
- **L (manifesto)** — placeholders `SHA_*` removidos; SHAs reais são
  publicados na mensagem de entrega; `normalized_self_sha256` definido
  na §12.

## 11. Confirmação de zero execução

- Nenhum `CREATE`/`ALTER`/`DROP`/`INSERT`/`UPDATE`/`DELETE` foi
  executado contra o projeto remoto nesta fatia.
- Nenhum arquivo em `src/`, `supabase/migrations/` ou qualquer outro
  caminho de produção foi criado ou modificado.
- Nenhuma Edge Function foi criada, alterada ou implantada.
- Nenhum workflow foi modificado.
- Nenhum robô foi acionado.
- F1-EXEC permanece **não autorizada**.

## 12. Regra de auto-hash (`normalized_self_sha256`)

Como o valor real de SHA-256 deste arquivo depende do próprio conteúdo
(incluindo o campo SHA), publicamos apenas um valor **normalizado**
computado assim:

1. Substituir a linha da §1 correspondente a este arquivo por
   `| ... | (self) |` (literal), preservando o restante do documento.
2. Normalizar quebras de linha para `\n` (LF).
3. Remover BOM se presente.
4. Aplicar `sha256sum` sobre o resultado.

O valor `normalized_self_sha256` obtido deve ser reproduzível por
qualquer revisor com o mesmo procedimento. O SHA real do arquivo, no
formato entregue no repositório, é publicado apenas na mensagem de
entrega, junto com os SHAs reais dos três demais arquivos.

## 13. Pontos abertos

Nenhum. Todos os itens A..L foram endereçados no par
`F1-migration-draft-r1.sql` + `F1-test-plan-r1.sql` +
`F1-schema-preflight-r1.md`. Qualquer alteração posterior deverá
gerar novo pacote r2 seguindo o mesmo formato.
