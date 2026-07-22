# F1 SQL Review Manifest

Status: **RASCUNHO DOCUMENTAL** para revisão. Nenhum SQL executado. Nenhum
arquivo de produção alterado. **F1-EXEC permanece não autorizada.**

Base normativa:
- `F0-4-pre-f1-architectural-decisions-r1.md` (APROVADO, imutável)
- `F1-technical-plan-r2-final.md` (APROVADO com erratas E1..E6)

## 1. Arquivos entregues nesta fatia

| Arquivo | SHA-256 |
|---|---|
| `docs/implementation-reports/pcp-ingest-v1/F1-schema-preflight.md`   | `SHA_PREFLIGHT` |
| `docs/implementation-reports/pcp-ingest-v1/F1-migration-draft.sql`   | `SHA_MIGRATION` |
| `docs/implementation-reports/pcp-ingest-v1/F1-test-plan.sql`         | `SHA_TESTPLAN` |
| `docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest.md`| (este arquivo) |

> Os placeholders `SHA_*` são substituídos pelo bloco de verificação
> anexado ao final desta entrega (ver §11 — Verificação de hashes).

## 2. Inventário de objetos propostos

### Tipos
- `public.pcp_ingestion_status` (enum: active, succeeded, failed, orphaned)
- `public.pcp_attempt_state` (enum: reserved, uploaded, processing, succeeded, failed_retryable, failed_terminal, expired, orphaned)
- `public.pcp_integrity_cause` (enum: sha_mismatch, size_mismatch, object_missing, object_path_conflict, unknown)

### Tabelas novas
- `public.pcp_ingestions`
- `public.pcp_ingestion_attempts`

### Tabelas alteradas
- `public.import_batches` — colunas `actor_kind`, `origin`, `pcp_attempt_id`;
  nulabilidade de `imported_by`; CHECK `import_batches_actor_shape_chk`;
  policy SELECT reescrita.

### Índices
- `pcp_attempts_idem_uk`, `pcp_attempts_ingestion_state_idx`,
  `pcp_attempts_github_run_uk`, `pcp_attempts_one_open_per_ingestion_uk`.

### RPCs
- `public.pcp_prepare(text, text, bigint, integer, date, text, text) → jsonb`
- `public.pcp_commit_begin(uuid, text, integer, text, text, interval) → jsonb`
- `public.pcp_open_import_batch_system(uuid, text, integer, text, text, text, text, integer) → uuid`
- `public.pcp_finalize(uuid, text, integer, text, jsonb, text, jsonb) → jsonb`

### FKs
- `pcp_ingestion_attempts.ingestion_id → pcp_ingestions(id)` (ON DELETE RESTRICT)
- `pcp_ingestion_attempts.import_batch_id → import_batches(id)` (ON DELETE RESTRICT)
- `pcp_ingestions.current_attempt_id → pcp_ingestion_attempts(id)`
  (DEFERRABLE INITIALLY DEFERRED — FK circular, criada por ALTER posterior)
- `import_batches.pcp_attempt_id → pcp_ingestion_attempts(id)` (ON DELETE RESTRICT)

## 3. Assinaturas exatas das RPCs

```
pcp_prepare(
  _source_code     text,
  _sha256          text,
  _size_bytes      bigint,
  _row_count       integer,
  _reference_date  date,
  _github_run_id   text,
  _idempotency_key text
) RETURNS jsonb

pcp_commit_begin(
  _attempt_id                 uuid,
  _reservation_token          text,
  _reservation_token_version  integer,
  _new_processing_lease_token text,
  _holder                     text,
  _lease_ttl                  interval
) RETURNS jsonb

pcp_open_import_batch_system(
  _attempt_id               uuid,
  _processing_lease_token   text,
  _processing_lease_version integer,
  _source_code              text,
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
  _integrity_facts          jsonb
) RETURNS jsonb
```

Nenhuma RPC retorna tokens brutos nem hashes de tokens.

## 4. Matriz de estados (attempt)

| origem \ destino | reserved | uploaded | processing | succeeded | failed_retryable | failed_terminal | expired | orphaned |
|---|---|---|---|---|---|---|---|---|
| (novo)     | pcp_prepare | — | — | — | — | — | — | — |
| reserved   | — | (interno commit_begin) | commit_begin | — | — | — | watchdog | reconcile |
| uploaded   | — | — | commit_begin (idempotente) | — | — | — | watchdog | reconcile |
| processing | — | — | — | pcp_finalize | pcp_finalize | pcp_finalize | watchdog | reconcile |
| succeeded / failed_* / expired / orphaned | — | — | — | — | — | — | — | — (terminais) |

Transições explicitamente proibidas: qualquer volta a estado anterior;
qualquer troca lateral entre terminais.

## 5. Matriz de erros (código textual em MESSAGE)

| Código | Emitido por | Contexto |
|---|---|---|
| `content_metadata_conflict` | pcp_prepare | E4 — mesma (source,sha) com size/row_count/reference_date diferente |
| `ingestion_state_forbids_new_attempt` | pcp_prepare | ingestion.status ∉ (active, failed) |
| `previous_attempt_blocks_new` | pcp_prepare | current_attempt não é failed_retryable/expired |
| `attempt_not_found` | commit_begin / finalize / open_batch | id inexistente |
| `invalid_state` | commit_begin / finalize / open_batch | estado corrente incompatível |
| `reservation_expired` | commit_begin | commit_deadline passado |
| `reservation_token_superseded` | commit_begin | versão diferente |
| `reservation_token_invalid` | commit_begin | hash não confere |
| `lease_expired` | finalize / open_batch | lease expirou |
| `lease_superseded` | finalize / open_batch | versão diferente |
| `lease_invalid` | finalize / open_batch | hash não confere |
| `idempotent_conflict` | finalize | replay com token/versão/resultado/digest divergente |
| `invalid_result` | finalize | _result fora do enum permitido |
| `source_not_found` | open_batch | data_sources sem code ativo |

O erro externo neutro `content_integrity_conflict` (HTTP 409) permanece
como responsabilidade da Edge Function (fora do escopo desta fatia) e
mapeia internamente as causas `sha_mismatch` / `object_path_conflict`
detectadas no fluxo de commit_begin/open_batch.

## 6. Matriz de ACL

| Objeto | anon | authenticated | service_role |
|---|---|---|---|
| pcp_ingestions            | — | SELECT (policy `is_management`) | ALL |
| pcp_ingestion_attempts    | — | SELECT (policy `is_management`) | ALL |
| import_batches            | — | SELECT (policy `own_or_mgmt` reescrita) | ALL (inalterado) |
| pcp_prepare               | — | — | EXECUTE |
| pcp_commit_begin          | — | — | EXECUTE |
| pcp_open_import_batch_system | — | — | EXECUTE |
| pcp_finalize              | — | — | EXECUTE |
| fn_open_import_batch (existente) | — | EXECUTE (inalterado) | EXECUTE |
| fn_close_import_batch_success/error (existentes) | — | EXECUTE (inalterado) | EXECUTE |

Todas as RPCs pcp_* são SECURITY DEFINER com `search_path = public, pg_temp`,
`REVOKE EXECUTE FROM PUBLIC, anon, authenticated` e
`GRANT EXECUTE TO service_role`.

## 7. Ordem de aplicação (F1-EXEC — quando/se autorizada)

1. `CREATE EXTENSION IF NOT EXISTS pgcrypto`
2. `CREATE TYPE` (3 enums)
3. `CREATE TABLE pcp_ingestions` (sem FK circular)
4. `CREATE TABLE pcp_ingestion_attempts`
5. Índices em pcp_ingestion_attempts
6. `GRANT` / `ALTER ... ENABLE ROW LEVEL SECURITY` / `CREATE POLICY` de pcp_*
7. `ALTER TABLE import_batches` (DROP NOT NULL de imported_by; novas colunas; CHECK; policy)
8. `CREATE OR REPLACE FUNCTION` pcp_prepare
9. `CREATE OR REPLACE FUNCTION` pcp_commit_begin
10. `CREATE OR REPLACE FUNCTION` pcp_open_import_batch_system
11. `CREATE OR REPLACE FUNCTION` pcp_finalize
12. `REVOKE`/`GRANT EXECUTE` das 4 RPCs
13. `ALTER TABLE pcp_ingestions ADD CONSTRAINT ... FK current_attempt_id`
    (DEFERRABLE INITIALLY DEFERRED)

## 8. Rollback completo (ordem inversa)

Ver bloco documental ao final de `F1-migration-draft.sql`. Passos em ordem:

1. `DROP CONSTRAINT pcp_ingestions_current_attempt_fk`
2. `DROP FUNCTION` pcp_finalize, pcp_open_import_batch_system, pcp_commit_begin, pcp_prepare
3. Restaurar policy SELECT original de `import_batches`
4. Remover CHECK `import_batches_actor_shape_chk`
5. `DROP COLUMN` `pcp_attempt_id`, `origin`, `actor_kind`
6. `ALTER COLUMN imported_by SET NOT NULL` (⚠ requer ausência de linhas
   `actor_kind='system'` — a rotina de rollback deve validar/limpar antes)
7. `DROP TABLE pcp_ingestion_attempts`
8. `DROP TABLE pcp_ingestions`
9. `DROP TYPE` dos 3 enums

## 9. Aderência às erratas

- **E1 COMMIT BEGIN** — implementada em `pcp_commit_begin`: lock FOR UPDATE,
  hash + versão + deadline + estado reserved, rotação de lease, persistência
  apenas de hashes, transição reserved → processing, retorno sem tokens.
  Diferença deliberada frente ao texto da errata: não há estado intermediário
  `uploaded` persistido pela própria RPC — a transição é reserved → processing
  em um único passo transacional. Se a revisão exigir `uploaded` explícito,
  ajustar antes do F1-EXEC (registrado como ponto aberto).
- **E2 IMPORT_BATCHES** — `pcp_prepare` **não** cria lote. Lote só nasce em
  `pcp_open_import_batch_system`, que exige `state='processing'` e lease
  vigente. Attempts em reserved/expired/failed integridade nunca originam
  `import_batches` running.
- **E3 REPLAY** — colunas `finalization_lease_token_hash`,
  `finalization_lease_version`, `finalization_payload_digest`,
  `finalization_result`, `finalization_counters` persistidas. Replay compara
  hash + versão + resultado + digest; expiração ignorada em replay; digest
  isolado nunca autentica.
- **E4 CONTENT METADATA CONFLICT** — `pcp_prepare` compara `size_bytes`,
  `row_count`, `reference_date` e retorna `content_metadata_conflict` sem
  criar tentativa/token/lote.
- **E5 ORPHANED** — nova tentativa exige `status ∈ (active, failed)` e
  current_attempt em `failed_retryable` ou `expired`. `orphaned` não
  destranca automaticamente.
- **E6 PREFLIGHT IMPORT_BATCHES** — realizado em `F1-schema-preflight.md`.
  Nenhum UUID fictício em `auth.users`. Autoria de sistema modelada via
  `actor_kind='system'` + `origin='pcp-connect'` + `imported_by NULL`,
  compatível com a ausência de FK observada.

## 10. Confirmação de zero execução

- Nenhum `CREATE`/`ALTER`/`DROP`/`INSERT`/`UPDATE`/`DELETE` foi executado
  contra o projeto remoto nesta fatia.
- Nenhum arquivo em `src/`, `supabase/migrations/` ou qualquer outro
  caminho de produção foi criado ou modificado.
- Nenhuma Edge Function foi criada, alterada ou implantada.
- Nenhum workflow foi modificado.
- Nenhum robô foi acionado.
- F1-EXEC permanece **não autorizada**.

## 11. Verificação de hashes

Executar manualmente para popular os placeholders da §1:

```
sha256sum \
  docs/implementation-reports/pcp-ingest-v1/F1-schema-preflight.md \
  docs/implementation-reports/pcp-ingest-v1/F1-migration-draft.sql  \
  docs/implementation-reports/pcp-ingest-v1/F1-test-plan.sql        \
  docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest.md
```
