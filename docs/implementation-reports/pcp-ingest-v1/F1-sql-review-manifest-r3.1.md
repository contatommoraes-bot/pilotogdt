# F1 SQL Review Manifest — r3.1

Status: **RASCUNHO DOCUMENTAL — C.1.d ENTREGUE PARA AUDITORIA FINAL.**
Somente `F1-test-plan-r3.1.sql` e este manifesto foram alterados no
sub-turno C.1.d. Nenhum SQL executado. Nenhum banco acessado. Nenhuma
migration aplicada. **F1-EXEC permanece NÃO INICIADA e NÃO AUTORIZADA.**

### Estado dos sub-turnos do Turno C

- **Turno A (preflight)** — APROVADO e CONGELADO.
- **Turno B (migration)** — APROVADO e CONGELADO; migration **não aplicada**.
- **C.1.a.4** — APROVADO COM ERRATAS EDITORIAIS — BASELINE MECÂNICA CONGELADA.
  C.1.a.1, C.1.a.2 e C.1.a.3 permanecem HISTÓRICOS não normativos.
- **C.1.b** — APROVADO e CONGELADO (helpers `pg_temp`, T1–T20, T28 fixture).
- **C.1.c** — APROVADO e CONGELADO (T21–T27 e T30–T58, helpers C.1.c).
- **C.1.d** — ENTREGUE para auditoria final. Escopo exclusivo:
  reescrita real de T59 (verificação comportamental de
  `public.pcp_hash_token`), reescrita real de T60 (gate pré-rollback
  T29), movimentação mecânica do bloco de T29 para o final da suíte,
  atualização estritamente editorial do cabeçalho/rodapé do test plan
  e atualização deste manifesto.

**O Turno C AINDA AGUARDA AUDITORIA FINAL INDEPENDENTE.** A Lovable
NÃO autoaprova o C.1.d nem o Turno C. **F1-EXEC permanece NÃO
INICIADA e NÃO AUTORIZADA.**

O corpo histórico deste manifesto (antigas §3, §4, §5, §6, §7, §8 e
§15, bem como as retificações C.1.a.1..C.1.a.3) permanece abaixo como
**registro histórico não normativo**. A **única baseline normativa** é
o `APÊNDICE C.1.a — BASELINE MECÂNICA CONGELADA` (final deste arquivo),
complementado pelo `APÊNDICE C.1.d — FECHAMENTO DOCUMENTAL`.

## 1. Base normativa congelada

- `F0-4-pre-f1-architectural-decisions-r1.md` — APROVADO
- `F1-technical-plan-r2-final.md` — APROVADO (erratas E1..E6)
- `F1-schema-preflight-r3.1.md` — Turno A.4.1 APROVADO
- `F1-migration-draft-r3.1.sql` — Turno B.2 APROVADO
- Este manifesto (Turno C) — RASCUNHO DOCUMENTAL

## 2. Artefatos oficiais e hashes

Tabela normativa de duas colunas (`| Artefato | SHA-256 externo |`) cujo
formato é o esperado pelo script canônico de `normalized_self_sha256`
transcrito no §13 (regex `TARGET_RE` do preflight A.4.1). A linha do
próprio manifesto usa literalmente `(self)` no lugar do SHA-256 externo;
o valor real é publicado apenas na entrega (§14).

| Artefato | SHA-256 externo |
|---|---|
| `docs/implementation-reports/pcp-ingest-v1/F1-schema-preflight-r3.1.md` | 8323560c101de1749da00b360757f0a5df7bca0a6af0d865a66a4b98bc7af0f2 |
| `docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r3.1.sql` | 6796e0ff9649646b27303d768d5ee39385d6658e4db64143d62772ca58ee7419 |
| `docs/implementation-reports/pcp-ingest-v1/F1-test-plan-r3.1.sql` | db712902915a1985e71e9ea16747046154f832b0b6bc25e68e4ac85a10674244 |
| `docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest-r3.1.md` | (self) |

Métricas complementares (fora da tabela normativa, apenas informativas):

- Preflight: 75.126 bytes, 1.705 linhas.
- Migration B.2: 75.101 bytes, 1.832 linhas.
- Test Plan: 221.481 bytes. 5.254 linhas (após C.1.d). Localização física: T28 nas linhas 2537..2792; T30 abre em 2795; T58 encerra ROLLBACK em 4890; T59 em 4892; T60 em 4942; T29 (último teste físico) em 5084.
- Manifesto: bytes e linhas variam a cada revisão; ver §14.

## 3–8, 15 — HISTÓRICO NÃO NORMATIVO (opção B, C.1.a.2, reiterado em C.1.a.3)

Todo o conteúdo das antigas seções §3, §4, §5, §6, §7, §8 e §15
deste manifesto fica **explicitamente marcado como HISTÓRICO NÃO
NORMATIVO** e é integralmente substituído pelo **APÊNDICE C.1.a
— BASELINE MECÂNICA CONGELADA** (final deste arquivo), conforme
atualizado no sub-turno **C.1.a.3**. Onde houver conflito entre
qualquer afirmação anterior e o apêndice, prevalece o apêndice.
Este manifesto passa a possuir **uma única baseline normativa**:
o apêndice.

- **§3 (Inventário de objetos aprovados)** — HISTÓRICO NÃO
  NORMATIVO. Baseline atual: ap-1 (funções), ap-3 (colunas/
  constraints/índices).
- **§4 (Matriz de estados)** — HISTÓRICO NÃO NORMATIVO. Baseline
  atual: ap-5.
- **§5 (Matriz de replay)** — HISTÓRICO NÃO NORMATIVO. Baseline
  atual: ap-5.
- **§6 (Matriz de erros neutros)** — HISTÓRICO NÃO NORMATIVO.
  Contém códigos consolidados (`lease_holder_mismatch`,
  `snapshot_conflict`, `integrity_facts_invalid`) que **não
  existem literalmente** na migration B.2. Baseline atual: ap-4.
- **§7 (Cobertura T1..T60)** — HISTÓRICO NÃO NORMATIVO. Test plan
  permanece **NÃO APROVADO**. Nada aqui é evidência de cobertura.
- **§8 (Rollback — extração mecânica)** — HISTÓRICO NÃO
  NORMATIVO. Baseline atual: ap-7 (metadados sem duplicar o corpo).
- **§15 (Conclusão de "Turno C entregue")** — HISTÓRICO NÃO
  NORMATIVO. Turno C permanece em andamento; C.1.b/c/d não
  começaram; test plan não aprovado.

As seções §9 (Riscos residuais / pontos abertos), §10 (Zero execução),
§11 (Verificação de hashes), §13 (Script canônico) e §14 (Entrega)
permanecem operacionais e continuam válidas — não são declarações
de baseline mecânica.

## 9. Riscos residuais e pontos abertos

- T29 é um plano de execução: o F1-EXEC futuro deve rodar em
  ambiente `local`|`homolog` (harness aborta caso contrário).
- Batches humanos criados por T28 são revertidos pelo `ROLLBACK`
  externo único; nenhum resíduo permanece.
- Gate `MAINTAIN` só restaura o grant em PostgreSQL ≥ 17; em
  versões anteriores a paridade da baseline é mantida sem alterar
  ACL efetiva.

**Pontos abertos após C.1.d (atualizado):**

- Auditoria final independente do Turno C (não autoaprovada pela Lovable).
- Autorização explícita para F1-EXEC (não iniciada, não autorizada).

**Sub-turnos entregues/congelados:**

- Turno A — APROVADO e CONGELADO.
- Turno B — APROVADO e CONGELADO; migration não aplicada.
- C.1.a.4 — APROVADO COM ERRATAS EDITORIAIS — BASELINE MECÂNICA CONGELADA.
- C.1.b — APROVADO e CONGELADO.
- C.1.c — APROVADO e CONGELADO.
- C.1.d — ENTREGUE para auditoria final; test plan e manifesto
  atualizados exclusivamente conforme escopo autorizado.

## 10. Confirmação de zero execução / zero mutação

- Nenhum `CREATE`/`ALTER`/`DROP`/`INSERT`/`UPDATE`/`DELETE` foi
  executado contra PROJ-GDT ou PROJ-EXT no sub-turno C.1.d.
- Nenhum banco foi acessado.
- Nenhuma migration foi aplicada.
- Nenhum arquivo em `src/`, `supabase/migrations/`, workflows, Edge
  Functions, `tools/`, robôs ou integrações do GDT foi criado ou alterado.
- **Somente `F1-test-plan-r3.1.sql` e `F1-sql-review-manifest-r3.1.md`
  foram alterados nesta fatia C.1.d.**
- `F1-schema-preflight-r3.1.md` e `F1-migration-draft-r3.1.sql`
  permanecem byte a byte inalterados.
- F1-EXEC permanece **NÃO INICIADA e NÃO AUTORIZADA**.

## 11. Verificação de hashes (execução manual)

```
sha256sum \
  docs/implementation-reports/pcp-ingest-v1/F1-schema-preflight-r3.1.md \
  docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r3.1.sql  \
  docs/implementation-reports/pcp-ingest-v1/F1-test-plan-r3.1.sql        \
  docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest-r3.1.md
```

## 13. normalized_self_sha256 — script canônico

Script transcrito **verbatim** do preflight A.4.1
(`F1-schema-preflight-r3.1.md`, **linhas 1271..1315 do preflight,
fences inclusive**). Reproduzir localmente por heredoc/comando
efêmero em qualquer caminho volátil (ex.: `/tmp/hash.py`).
**Nenhum arquivo `tools/pcp_manifest_hash.py` é criado.**

```python
# Uso: python3 <script> <caminho-do-manifesto.md>
#
# Regras:
#   1) Localizar a linha da tabela §1 que descreve o próprio
#      manifesto — cujo path literal é
#      docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest-r3.1.md
#      e cuja segunda coluna já é o marcador literal "(self)" —
#      e substituí-la, exatamente uma vez, por "| ... | (self) |"
#      (literal, sem alteração de espaços fora dos campos).
#   2) Normalizar quebras de linha para "\n" (LF).
#   3) Remover BOM UTF-8 inicial se presente.
#   4) sha256(hexlower) do resultado.
#
# O script FALHA (exit 2) se a substituição não ocorrer exatamente
# uma vez (replacement_count != 1). Isso garante que o manifesto
# publicado contenha o marcador (self) na linha própria da §1.

import hashlib, re, sys, pathlib

TARGET_RE = re.compile(
    r'^\|\s*`docs/implementation-reports/pcp-ingest-v1/'
    r'F1-sql-review-manifest-r3\.1\.md`\s*\|\s*\(self\)\s*\|\s*$',
    re.MULTILINE,
)
REPLACEMENT = '| ... | (self) |'

def main(path: str) -> int:
    raw = pathlib.Path(path).read_bytes()
    if raw.startswith(b'\xef\xbb\xbf'):
        raw = raw[3:]
    text = raw.decode('utf-8').replace('\r\n', '\n').replace('\r', '\n')
    new_text, n = TARGET_RE.subn(REPLACEMENT, text)
    if n != 1:
        sys.stderr.write(
            f'error: expected exactly 1 self-line substitution, got {n}\n'
        )
        return 2
    digest = hashlib.sha256(new_text.encode('utf-8')).hexdigest()
    sys.stdout.write(digest + '\n')
    return 0

if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1]))
```

Regra de normalização (preflight A.4.1): a linha da tabela §2 cujo
primeiro campo é o path literal deste manifesto contém `(self)` no
segundo campo; o script substitui a linha inteira pelo literal
`| ... | (self) |`, normaliza LF/BOM e calcula `sha256(hexlower)`.
`replacement_count` DEVE ser exatamente `1`; caso contrário o script
sai com código 2 e a entrega é rejeitada.

## 14. Entrega (hashes reais)

Os valores abaixo são calculados no ato da entrega e reportados fora
do arquivo:

- `sha256(F1-sql-review-manifest-r3.1.md)`  → entrega no chat
- `normalized_self_sha256`                  → entrega no chat
- `replacement_count`                       → deve ser `1`


---

## APÊNDICE C.1.a — BASELINE MECÂNICA CONGELADA (atualizado em C.1.a.3)

Este apêndice é a **única baseline normativa** deste manifesto. Todos
os fatos abaixo foram extraídos mecanicamente de
`F1-migration-draft-r3.1.sql` (SHA-256
`6796e0ff9649646b27303d768d5ee39385d6658e4db64143d62772ca58ee7419`,
1832 linhas) e de `F1-schema-preflight-r3.1.md` (SHA-256
`8323560c101de1749da00b360757f0a5df7bca0a6af0d865a66a4b98bc7af0f2`,
1705 linhas). Nenhum SQL foi executado. Somente este manifesto foi
alterado no sub-turno C.1.a.3.

**Convenções e privilégios exatos:**
- Owner de todas as 18 funções F1 é `postgres`.
- `search_path` fixado em `pg_catalog, public, pg_temp` em todas.
- **SECURITY DEFINER** executa com privilégios do owner `postgres`.
- `service_role` recebe `EXECUTE` nos **8 helpers**.
- `service_role` recebe `EXECUTE` nas **6 RPCs**.
- `service_role` **não** recebe `EXECUTE` nas **4 trigger functions**.
- `anon` e `authenticated` **não** recebem `EXECUTE` em nenhuma função F1.
- As RPCs **não executam como `service_role`** — executam como owner
  (DEFINER); `service_role` é apenas a role chamadora com `EXECUTE`.

### ap-1. Inventário completo das 18 funções F1

#### ap-1.1 Oito helpers (SECURITY INVOKER; owner postgres; search_path=pg_catalog,public,pg_temp; REVOKE EXECUTE FROM PUBLIC,anon,authenticated; GRANT EXECUTE TO service_role)

| # | Função | Argumentos (nome ordem tipo) | Retorno | LANGUAGE | Volatility | Linhas B.2 |
|---|---|---|---|---|---|---|
| H1 | `public.pcp_hash_token` | `_domain text`, `_token text` | `bytea` | sql | IMMUTABLE STRICT | 84–98 |
| H2 | `public.pcp_bytea_eq_ct` | `_a bytea`, `_b bytea` | `boolean` | plpgsql | IMMUTABLE | 100–130 |
| H3 | `public.pcp_norm_extracted_at` | `_ts timestamptz` | **`text`** (`YYYYMMDD"T"HH24MISS"Z"` UTC) | sql | IMMUTABLE STRICT | 132–143 |
| H4 | `public.pcp_error_message_for` | `_result text`, `_code public.pcp_error_code` | `text` | sql | IMMUTABLE | 145–158 |
| H5 | `public.pcp_json_to_uint32` | `_v jsonb`, `_neg_ok boolean` | `bigint` | plpgsql | IMMUTABLE | 590–623 |
| H6 | `public.pcp_normalize_counters` | `_c jsonb`, `_result text` | `jsonb` | plpgsql | IMMUTABLE | 625–690 |
| H7 | `public.pcp_normalize_integrity_facts` | `_f jsonb` | `jsonb` | plpgsql | IMMUTABLE | 692–731 |
| H8 | `public.pcp_finalization_digest` | `_attempt_id uuid`, `_result text`, `_counters_norm jsonb`, `_integrity_cause text`, `_facts_norm jsonb`, `_error_code text` | `bytea` | sql | IMMUTABLE | 733–760 |

Retificação: **H3 retorna `text`** (não `timestamptz`).

#### ap-1.2 Quatro trigger functions (SECURITY DEFINER; owner postgres; search_path=pg_catalog,public,pg_temp; REVOKE ALL FROM PUBLIC,anon,authenticated,service_role; sem GRANT EXECUTE)

| # | Função | Retorno | LANGUAGE | Trigger declarado | Linhas B.2 |
|---|---|---|---|---|---|
| TR1 | `public.pcp_ingestions_check_current_attempt()` | `trigger` | plpgsql | `pcp_ingestions_current_attempt_chk` AFTER INSERT/UPDATE OF `current_attempt_id` ON `pcp_ingestions` DEFERRABLE INITIALLY DEFERRED | 365–396 |
| TR2 | `public.pcp_ingestions_check_succeeded_attempt()` | `trigger` | plpgsql | `pcp_ingestions_succeeded_attempt_chk` AFTER INSERT/UPDATE OF `succeeded_attempt_id` ON `pcp_ingestions` DEFERRABLE INITIALLY DEFERRED | 398–433 |
| TR3 | `public.pcp_check_attempt_batch_mirror()` | `trigger` | plpgsql | `pcp_attempt_batch_mirror_chk` AFTER INSERT/UPDATE OF `import_batch_id` ON `pcp_ingestion_attempts` DEFERRABLE INITIALLY DEFERRED | 489–536 |
| TR4 | `public.pcp_check_batch_attempt_mirror()` | `trigger` | plpgsql | `pcp_batch_attempt_mirror_chk` AFTER INSERT/UPDATE OF `pcp_attempt_id` ON `import_batches` DEFERRABLE INITIALLY DEFERRED | 538–588 |

#### ap-1.3 Seis RPCs (SECURITY DEFINER; owner postgres; search_path=pg_catalog,public,pg_temp; REVOKE EXECUTE FROM PUBLIC,anon,authenticated; GRANT EXECUTE TO service_role)

| # | RPC | Argumentos | Retorno | LANGUAGE | Linhas B.2 |
|---|---|---|---|---|---|
| R1 | `public.pcp_prepare` | `_sha256 text, _size_bytes bigint, _row_count integer, _reference_date date, _extracted_at timestamptz, _github_run_id text, _reservation_token_hash bytea` | `jsonb` | plpgsql | 765–939 |
| R2 | `public.pcp_commit_begin` | `_attempt_id uuid, _reservation_token text, _reservation_token_version integer, _new_processing_lease_token text, _holder text, _lease_ttl interval` | `jsonb` | plpgsql | 947–1058 |
| R3 | `public.pcp_lease_renew` | `_attempt_id uuid, _lease_token text, _lease_version integer, _holder text, _extend_by interval` | `jsonb` | plpgsql | 1064–1125 |
| R4 | `public.pcp_lease_takeover` | `_attempt_id uuid, _new_lease_token text, _new_holder text, _lease_ttl interval` | `jsonb` | plpgsql | 1127–1180 |
| R5 | `public.pcp_open_import_batch_system` | `_attempt_id uuid, _processing_lease_token text, _processing_lease_version integer, _processing_lease_holder text, _layout_version text, _file_name text, _file_hash text, _total_rows integer` | `uuid` | plpgsql | 1188–1414 |
| R6 | `public.pcp_finalize` | `_attempt_id uuid, _processing_lease_token text, _processing_lease_version integer, _processing_lease_holder text, _result text, _counters jsonb, _integrity_cause text, _integrity_facts jsonb, _error_code public.pcp_error_code` | `jsonb` | plpgsql | 1422–1692 |

### ap-2. Três RPCs humanas legadas — assinaturas exatas (preflight A.4.1 §A.3.4 / A.6)

Usar literalmente estas assinaturas; nomes como `_reference_period`,
`_row_count`, `_stats` ou `_error_message` **não pertencem** a estas RPCs.

```sql
fn_open_import_batch(
  _source_code text,
  _layout_version text,
  _file_name text,
  _file_hash text,
  _total_rows integer
) RETURNS uuid

fn_close_import_batch_success(
  _batch_id uuid,
  _report jsonb
) RETURNS void

fn_close_import_batch_error(
  _batch_id uuid,
  _error text,
  _partial_report jsonb
) RETURNS void
```

Todas três: owner `postgres`, SECURITY DEFINER, `search_path=public`
(pré-F1; **inalteradas por F1**), GRANT EXECUTE a `authenticated` e
`service_role`.

### ap-3. Colunas físicas, constraints e índices

#### ap-3.1 `public.pcp_ingestions` (linhas B.2 163–183)

| Coluna | Tipo | Nullable | Default |
|---|---|---|---|
| `id` | uuid | NOT NULL | `gen_random_uuid()` |
| `source` | text | NOT NULL | — |
| `sha256` | text | NOT NULL | — |
| `size_bytes` | bigint | NOT NULL | — |
| `row_count` | integer | NOT NULL | — |
| `reference_date` | date | NOT NULL | — |
| `status` | `public.pcp_ingestion_status` | NOT NULL | `'active'` |
| `current_attempt_id` | uuid | NULL | — |
| `succeeded_attempt_id` | uuid | NULL | — |
| `first_attempt_at` | timestamptz | NOT NULL | `now()` |
| `succeeded_at` | timestamptz | NULL | — |
| `created_at` | timestamptz | NOT NULL | `now()` |
| `updated_at` | timestamptz | NOT NULL | `now()` |

Constraints/índices declarados:
- **PRIMARY KEY (id)** — inline, **sem nome literal no DDL**.
- **CHECK (source = 'pcp-connect')** — inline, sem nome literal no DDL.
- **CHECK (sha256 ~ '^[0-9a-f]{64}$')** — inline, sem nome literal no DDL.
- **CHECK (size_bytes > 0)** — inline, sem nome literal no DDL.
- **CHECK (row_count >= 0)** — inline, sem nome literal no DDL.
- `pcp_ingestions_source_sha_uk` — UNIQUE (source, sha256), nome literal.
- `pcp_ingestions_succeeded_shape_chk` — CHECK, nome literal.
- `pcp_ingestions_current_attempt_fk` — FK `(current_attempt_id) REFERENCES pcp_ingestion_attempts(id)` DEFERRABLE INITIALLY DEFERRED. **O DDL não declara ON DELETE**; comportamento padrão = **NO ACTION**.
- `pcp_ingestions_succeeded_attempt_fk` — FK idem para `succeeded_attempt_id`; **sem ON DELETE explícito** (default NO ACTION).

**Somente estas duas FKs circulares** (`pcp_ingestions_current_attempt_fk`
e `pcp_ingestions_succeeded_attempt_fk`) **não possuem `ON DELETE`
explícito** e, portanto, usam **NO ACTION**. As demais FKs (ver ap-3.2 e
ap-3.3) declaram `ON DELETE RESTRICT`.

#### ap-3.2 `public.pcp_ingestion_attempts` (linhas B.2 192–355)

| Coluna | Tipo | Nullable | Default |
|---|---|---|---|
| `id` | uuid | NOT NULL | `gen_random_uuid()` |
| `ingestion_id` | uuid | NOT NULL | — |
| `attempt_number` | integer | NOT NULL | — |
| `state` | `public.pcp_attempt_state` | NOT NULL | `'reserved'` |
| `github_run_id` | text | NOT NULL | — |
| `extracted_at` | timestamptz | NOT NULL | — |
| `internal_path` | text | NOT NULL | — |
| `object_created_at` | timestamptz | NULL | — |
| `reservation_token_hash` | bytea | NOT NULL | — |
| `reservation_token_version` | integer | NOT NULL | `1` |
| `reservation_created_at` | timestamptz | NOT NULL | `now()` |
| `commit_deadline` | timestamptz | NOT NULL | — |
| `last_upload_token_issued_at` | timestamptz | NOT NULL | `now()` |
| `token_may_remain_valid_until` | timestamptz | NOT NULL | — |
| `processing_lease_token_hash` | bytea | NULL | — |
| `processing_lease_version` | integer | NULL | — |
| `processing_lease_holder` | text | NULL | — |
| `processing_lease_expires_at` | timestamptz | NULL | — |
| `processing_lease_ttl_snapshot` | interval | NULL | — |
| `open_layout_version` | text | NULL | — |
| `open_file_name` | text | NULL | — |
| `open_file_hash` | text | NULL | — |
| `open_total_rows` | integer | NULL | — |
| `open_lease_holder` | text | NULL | — |
| `open_lease_version` | integer | NULL | — |
| `finalization_lease_token_hash` | bytea | NULL | — |
| `finalization_lease_version` | integer | NULL | — |
| `finalization_lease_holder` | text | NULL | — |
| `finalization_payload_digest` | bytea | NULL | — |
| `finalization_result` | text | NULL | — |
| `finalization_counters` | jsonb | NULL | — |
| `finalization_error_code` | `public.pcp_error_code` | NULL | — |
| `finalization_completed_at` | timestamptz | NULL | — |
| `integrity_cause` | `public.pcp_integrity_cause` | NULL | — |
| `integrity_facts` | jsonb | NULL | — |
| `integrity_detected_at` | timestamptz | NULL | — |
| `import_batch_id` | uuid | NULL | — |
| `started_at` | timestamptz | NULL | — |
| `finished_at` | timestamptz | NULL | — |
| `created_at` | timestamptz | NOT NULL | `now()` |
| `updated_at` | timestamptz | NOT NULL | `now()` |

**Identificadores banidos** (não existem na B.2): `upload_deadline`,
`processing_lease_deadline`.

Constraints inline **sem nome literal no DDL**:
- PRIMARY KEY (id).
- CHECK (`attempt_number >= 1`).
- **CHECK (`reservation_token_version >= 1`).**
- CHECK inline em `finalization_result IN ('succeeded','failed_retryable','failed_terminal')`.
- FK `(ingestion_id) REFERENCES pcp_ingestions(id) ON DELETE RESTRICT`.
- FK `(import_batch_id) REFERENCES import_batches(id) ON DELETE RESTRICT`.

Constraints **com nome literal no DDL** (linhas B.2 250–337):
- `pcp_attempts_lease_pair_consistency` — CHECK par processing_lease_*.
- `pcp_attempts_final_pair_consistency` — CHECK par finalization_*.
- `pcp_attempts_integrity_pair_chk` — CHECK par integrity_*.
- `pcp_attempts_integrity_cause_nonempty_chk` — CHECK `integrity_cause IS NULL OR integrity_cause::text <> ''`.
- `pcp_attempts_integrity_terminal_chk` — CHECK integridade só em `failed_terminal`.
- `pcp_attempts_error_code_shape_chk` — CHECK shape `finalization_error_code` por resultado.
- `pcp_attempts_open_snapshot_chk` — CHECK snapshot open_* completo quando `import_batch_id NOT NULL`.
- `pcp_attempts_finalization_fields_gated_chk` — CHECK gate por `finalization_completed_at`.
- `pcp_attempts_content_conflict_needs_cause_chk` — CHECK `content_integrity_conflict` exige `integrity_cause` + `integrity_facts`.

CONSTRAINT TRIGGERs deferíveis (TR1..TR4 em ap-1.2):
`pcp_ingestions_current_attempt_chk`, `pcp_ingestions_succeeded_attempt_chk`,
`pcp_attempt_batch_mirror_chk`, `pcp_batch_attempt_mirror_chk`.

Índices (linhas B.2 340–355):
- `pcp_attempts_github_run_uk` — **UNIQUE, NÃO parcial** (`ingestion_id, github_run_id`). Retificação obrigatória.
- `pcp_attempts_number_uk` — UNIQUE não parcial (`ingestion_id, attempt_number`).
- `pcp_attempts_ingestion_state_idx` — não-único, não parcial (`ingestion_id, state`).
- `pcp_attempts_one_open_per_ingestion_uk` — UNIQUE **parcial** (`ingestion_id`) WHERE `state IN ('reserved','uploaded','processing')`.
- `pcp_attempts_one_batch_uk` — UNIQUE **parcial** (`import_batch_id`) WHERE `import_batch_id IS NOT NULL`.

#### ap-3.3 Alterações F1 em `public.import_batches` (linhas B.2 437–483)

- `imported_by` → NULLABLE (`DROP NOT NULL`).
- `actor_kind text NOT NULL DEFAULT 'user'`, CHECK inline `actor_kind IN ('user','system')` (sem nome literal).
- `origin text NULL`.
- `pcp_attempt_id uuid NULL` — FK `REFERENCES pcp_ingestion_attempts(id) ON DELETE RESTRICT`.
- `import_batches_actor_shape_chk` — CHECK nome literal.
- `import_batches_pcp_attempt_uk` — UNIQUE **parcial** (`pcp_attempt_id`) WHERE `pcp_attempt_id IS NOT NULL`.
- Policy reescrita: `import_batches_select_own_or_mgmt` (SELECT, `authenticated`, USING `public.is_management(auth.uid()) OR (actor_kind='user' AND imported_by = auth.uid())`).
- ACL: `REVOKE ALL FROM PUBLIC, anon, authenticated`; `GRANT SELECT TO authenticated`; `GRANT ALL TO service_role`; bloco DO condicional revogando de `sandbox_exec` quando a role existe.

### ap-4. Matriz literal de `RAISE EXCEPTION` — contagem e detalhamento

**Contagem física (`grep -c "RAISE EXCEPTION" F1-migration-draft-r3.1.sql`):**
- 110 ocorrências textuais totais.
- 1 ocorrência em **comentário** no cabeçalho (linha 45).
- 108 `RAISE EXCEPTION` **executáveis dentro das 13 funções F1**.
- 1 `RAISE EXCEPTION` **executável no rollback** (linha 1780).
- **109** `RAISE EXCEPTION` executáveis no arquivo (108 funções + 1 rollback).

**Distribuição por função (soma=108):**

| Função | Qtde |
|---|---|
| TR1 | 2 |
| TR2 | 3 |
| TR3 | 3 |
| TR4 | 3 |
| H5 | 5 |
| H6 | 6 |
| H7 | 4 |
| R1 | 8 |
| R2 | 11 |
| R3 | 7 |
| R4 | 4 |
| R5 | 26 |
| R6 | **26** |
| **Total funções** | **108** |

**Rollback (separado, não contado nas funções):**
- Linha 1780 — mensagem literal:
  `'rollback_aborted:import_batches_still_has_null_imported_by count=%'`
  · SQLSTATE `P0001` · condição: contagem de `import_batches` com
  `imported_by IS NULL` diferente de zero após limpeza sistêmica.

Observações de códigos que **NÃO EXISTEM** como mensagens literais na B.2
(retirados de qualquer catálogo principal), com correções factuais
C.1.a.3:

- `lease_holder_mismatch` — divergência de holder em R3 é `lease_invalid`
  **sem DETAIL** (as duas ocorrências de `lease_invalid` em R3 **não
  carregam DETAIL**); em R2 aparece como `idempotent_conflict`
  DETAIL=`holder_mismatch`.
- `snapshot_conflict` — divergência de snapshot em R5 é
  `batch_replay_incompatible` DETAIL ∈ `{batch_missing, batch_snapshot,
  data_source}`. `open_snapshot` **existe somente em R5** (linha 1286).
  **Não existe `open_snapshot` em R2**; R2 linha 1005 usa
  DETAIL=`lease_ttl_mismatch`.
- `integrity_facts_invalid` — rejeição de facts é `integrity_facts_rejected` (H7) com DETAIL categorizado.

#### ap-4.1 TR1 — `pcp_ingestions_check_current_attempt` (365–396)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição física |
|---|---|---|---|---|
| 378 | `current_attempt_not_found` | P0001 | (nenhum) | `v_ing IS NULL` após `SELECT ingestion_id INTO v_ing FROM pcp_ingestion_attempts WHERE id = NEW.current_attempt_id` |
| 381 | `current_attempt_ingestion_mismatch` | P0001 | (nenhum) | `v_ing <> NEW.id` |

#### ap-4.2 TR2 — `pcp_ingestions_check_succeeded_attempt` (398–433)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição física |
|---|---|---|---|---|
| 411 | `succeeded_attempt_not_found` | P0001 | (nenhum) | `v_ing IS NULL` após `SELECT ingestion_id, state INTO v_ing, v_state FROM pcp_ingestion_attempts WHERE id = NEW.succeeded_attempt_id` |
| 414 | `succeeded_attempt_ingestion_mismatch` | P0001 | (nenhum) | `v_ing <> NEW.id` |
| 417 | `succeeded_attempt_not_succeeded` | P0001 | (nenhum) | `v_state <> 'succeeded'` |

#### ap-4.3 TR3 — `pcp_check_attempt_batch_mirror` (489–536)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 505 | `attempt_batch_mirror_mismatch` | P0001 | `attempt_null_but_batch_still_points` | Attempt zerou `import_batch_id` mas batch ainda aponta de volta |
| 514 | `attempt_batch_mirror_mismatch` | P0001 | `batch_pointed_does_not_point_back` | Batch alvo existe mas não aponta de volta para a attempt |
| 519 | `attempt_batch_mirror_mismatch` | P0001 | `another_batch_still_points` | Outro batch remanescente ainda aponta para a attempt |

#### ap-4.4 TR4 — `pcp_check_batch_attempt_mirror` (538–588)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 554 | `batch_attempt_mirror_mismatch` | P0001 | `batch_null_but_attempt_still_points` | Batch zerou `pcp_attempt_id` mas attempt ainda aponta de volta |
| 563 | `batch_attempt_mirror_mismatch` | P0001 | `attempt_pointed_does_not_point_back` | Attempt alvo existe mas não aponta de volta para o batch |
| 568 | `batch_attempt_mirror_mismatch` | P0001 | `another_attempt_still_points` | Outra attempt remanescente ainda aponta para o batch |

#### ap-4.5 H5 — `pcp_json_to_uint32` (590–623) — helper interno; capturado por H6/H7

| Linha | Mensagem | DETAIL | Condição |
|---|---|---|---|
| 601 | `non_numeric` | (nenhum) | `_v IS NULL OR jsonb_typeof(_v) <> 'number'` |
| 606 | `non_numeric` | (nenhum) | `EXCEPTION` no cast `(_v#>>'{}')::numeric` |
| 609 | `fractional` | (nenhum) | `nv <> trunc(nv)` |
| 612 | `negative` | (nenhum) | `nv < 0 AND NOT _neg_ok` |
| 615 | `exceeds_int32` | (nenhum) | `nv > int_max OR nv < int_min` |

#### ap-4.6 H6 — `pcp_normalize_counters` (625–690)

| Linha | Mensagem | SQLSTATE | DETAIL (literal ou dinâmico) | Condição |
|---|---|---|---|---|
| 643 | `counters_invalid` | P0001 | `not_object` (literal) | `jsonb_typeof(_c) <> 'object'` |
| 648 | `counters_invalid` | P0001 | `unknown_key` (literal) | Chave fora de `allowed` |
| 654 | `counters_invalid` | P0001 | dinâmico `DETAIL = SQLERRM` (captura de `pcp_json_to_uint32`) | Cast numérico da chave falhou |
| 667 | `counters_invalid` | P0001 | dinâmico `'missing_' \|\| key_req` | Chave requerida ausente em `_result='succeeded'` |
| 673 | `counters_invalid` | P0001 | `sum_mismatch_total` (literal) | Soma dos contadores ≠ `totalRows` |
| 679 | `counters_invalid` | P0001 | `sum_exceeds_total` (literal) | Soma > `totalRows` |

#### ap-4.7 H7 — `pcp_normalize_integrity_facts` (692–731)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 701 | `integrity_facts_rejected` | P0001 | `not_object` (literal) | `jsonb_typeof(_f) <> 'object'` |
| 708 | `integrity_facts_rejected` | P0001 | `non_boolean` (literal) | Chave booleana com tipo errado |
| 716 | `integrity_facts_rejected` | P0001 | dinâmico `DETAIL = SQLERRM` | Chave numérica reemite erro de H5 |
| 721 | `integrity_facts_rejected` | P0001 | `unknown_key` (literal) | Chave fora da whitelist |

#### ap-4.8 R1 — `pcp_prepare` (765–939)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 792 | `sha256_invalid` | P0001 | (nenhum) | `_sha256` não bate `^[0-9a-f]{64}$` |
| 796 | `size_bytes_invalid` | P0001 | (nenhum) | `_size_bytes IS NULL OR <= 0` |
| 799 | `row_count_invalid` | P0001 | (nenhum) | `_row_count IS NULL OR < 0` |
| 805 | `prepare_arg_invalid` | P0001 | (nenhum) | Demais args obrigatórios NULL/vazios |
| 824 | `content_metadata_conflict` | P0001 | (nenhum) | Ingestão existente com `size_bytes` / `row_count` / `reference_date` divergente |
| 844 | `previous_attempt_blocks_new` | P0001 | (nenhum) | Existe tentativa para o mesmo `github_run_id`, mas `v_att.state <> 'reserved'`. Quando `state='reserved'`, `pcp_prepare` substitui `reservation_token_hash`, incrementa `reservation_token_version` e retorna replay; **não compara o token anterior**. |
| 867 | `ingestion_state_forbids_new_attempt` | P0001 | (nenhum) | `status ∉ ('active','failed')` |
| 876 | `previous_attempt_blocks_new` | P0001 | (nenhum) | `current_attempt` em estado não retomável |

#### ap-4.9 R2 — `pcp_commit_begin` (947–1058)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 972 | `commit_begin_arg_invalid` | P0001 | (nenhum) | Argumento obrigatório ausente/negativo |
| 978 | `attempt_not_found` | P0001 | (nenhum) | `NOT FOUND` |
| 987 | `lease_expired` | P0001 | (nenhum) | Replay com `processing_lease_expires_at < now()` |
| 992 | `idempotent_conflict` | P0001 | (nenhum) | Reservation token/versão divergem (primeira guarda de replay) |
| 997 | `idempotent_conflict` | P0001 | `lease_token` | Hash do novo processing-lease do replay difere |
| 1001 | `idempotent_conflict` | P0001 | `holder_mismatch` | Holder difere no replay |
| 1005 | `idempotent_conflict` | P0001 | `lease_ttl_mismatch` | `processing_lease_ttl_snapshot` difere no replay |
| 1017 | `invalid_state` | P0001 | `format('expected=reserved actual=%s', v_att.state)` | `v_att.state <> 'reserved'`. O ramo `state='uploaded'` já foi processado e retornado anteriormente pelo replay idempotente (§ap-4.9, guardas 987..1005). |
| 1021 | `reservation_expired` | P0001 | (nenhum) | `commit_deadline < now()` |
| 1024 | `reservation_token_superseded` | P0001 | (nenhum) | Versão diverge |
| 1027 | `reservation_token_invalid` | P0001 | (nenhum) | Hash não bate |

**`open_snapshot` NÃO existe em R2**; snapshot open é validado apenas em R5.

#### ap-4.10 R3 — `pcp_lease_renew` (1064–1125)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 1082 | `lease_renew_arg_invalid` | P0001 | (nenhum) | Arg NULL/vazio/inválido |
| 1087 | `attempt_not_found` | P0001 | (nenhum) | `NOT FOUND` |
| 1090 | `invalid_state` | P0001 | (nenhum) | `state NOT IN ('uploaded','processing')` |
| 1094 | `lease_expired` | P0001 | (nenhum) | `processing_lease_expires_at < now()` |
| 1097 | `lease_superseded` | P0001 | (nenhum) | Versão diverge |
| 1100 | `lease_invalid` | P0001 | (nenhum) | Hash não bate |
| 1104 | `lease_invalid` | P0001 | (nenhum) | Holder difere |

#### ap-4.11 R4 — `pcp_lease_takeover` (1127–1180)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 1143 | `lease_takeover_arg_invalid` | P0001 | (nenhum) | Arg NULL/vazio/negativo |
| 1148 | `attempt_not_found` | P0001 | (nenhum) | `NOT FOUND` |
| 1151 | `invalid_state` | P0001 | (nenhum) | `state NOT IN ('uploaded','processing')` |
| 1155 | `lease_not_expired` | P0001 | (nenhum) | `processing_lease_expires_at >= now()` |

#### ap-4.12 R5 — `pcp_open_import_batch_system` (1188–1414) — 26 RAISE

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 1220 | `open_batch_arg_invalid` | P0001 | (nenhum) | Argumentos de identidade NULL/vazios |
| 1224 | `open_batch_arg_invalid` | P0001 | `file_hash_shape` | `_file_hash` não bate padrão |
| 1231 | `attempt_not_found` | P0001 | (nenhum) | `NOT FOUND` |
| 1240 | `invalid_state` | P0001 | `ingestion_missing` | `SELECT` da ingestion não encontrou linha |
| 1253 | `invalid_state` | P0001 | `format('replay_expected=processing actual=%s', v_att.state)` | Replay com estado alterado |
| 1265 | `lease_superseded` | P0001 | (nenhum) | Replay: versão de lease difere |
| 1293 | `invalid_state` | P0001 | `ingestion_current_attempt_moved` | Replay: `current_attempt_id` deslocou |
| 1297 | `invalid_state` | P0001 | `format('ingestion_status=%s', v_ing.status)` | Replay: `pcp_ingestions.status` divergente |
| 1305 | `batch_replay_incompatible` | P0001 | `batch_missing` | `import_batches` sem linha esperada |
| 1317 | `batch_replay_incompatible` | P0001 | `batch_snapshot` | Linha real do batch diverge do snapshot persistido |
| 1325 | `source_not_found` | P0001 | (nenhum) | Ausência de `data_sources` com `code='connect' AND active=true` |
| 1328 | `batch_replay_incompatible` | P0001 | `data_source` | `batch.data_source_id` divergente do source ativo |
| 1341 | `invalid_state` | P0001 | `ingestion_current_attempt_moved` | Abertura nova: `current_attempt_id` da ingestão diverge |
| 1345 | `invalid_state` | P0001 | `format('ingestion_status=%s', v_ing.status)` | Abertura nova: `pcp_ingestions.status <> 'active'` |
| 1350 | `invalid_state` | P0001 | `format('expected=uploaded actual=%s', v_att.state)` | Abertura nova exige `state='uploaded'` |
| 1355 | `lease_expired` | P0001 | (nenhum) | Abertura nova: lease expirado |
| 1358 | `lease_superseded` | P0001 | (nenhum) | Abertura nova: versão difere |
| 1361 | `lease_invalid` | P0001 | `token` | Abertura nova: hash não bate |
| 1365 | `lease_invalid` | P0001 | `holder` | Abertura nova: holder difere |
| 1370 | `open_batch_content_mismatch` | P0001 | `file_hash` | `file_hash` normalizado difere de `pcp_ingestions.sha256` |
| 1374 | `open_batch_content_mismatch` | P0001 | `total_rows` | `_total_rows` difere de `pcp_ingestions.row_count` |
| 1381 | `source_not_found` | P0001 | (nenhum) | `data_sources` sem `code='connect' AND active=true` (fluxo de abertura nova) |
| 1268 | `lease_invalid` | P0001 | `token` | Replay: hash não bate |
| 1272 | `lease_invalid` | P0001 | `holder` | Replay: holder difere |
| 1260 | `lease_expired` | P0001 | (nenhum) | Replay: lease expirado |
| 1286 | `idempotent_conflict` | P0001 | `open_snapshot` | Snapshot open persistido diverge |

Total R5: **26** (soma bate com R5=26 no cabeçalho).

**Retificações C.1.a.3:** as linhas **1370** e **1374** são
`open_batch_content_mismatch` com DETAIL `file_hash` e `total_rows`
respectivamente — **não** são divergência de snapshot open persistido
(essa é a 1286). A linha **1325** é `source_not_found` sem DETAIL
(replay). A linha **1328** é `batch_replay_incompatible` DETAIL
`data_source` (replay). A linha **1240** é `invalid_state` DETAIL
`ingestion_missing`.

#### ap-4.13 R6 — `pcp_finalize` (1422–1692) — **26 RAISE**

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 1456 | `finalize_arg_invalid` | P0001 | (nenhum) | Args de identidade/lease NULL/vazios |
| 1468 | `invalid_result` | P0001 | (nenhum) | `_result IS NULL` ou fora do enum |
| 1472 | `error_code_not_allowed` | P0001 | (nenhum) | `_result='succeeded'` com `_error_code NOT NULL` |
| 1475 | `error_code_required` | P0001 | (nenhum) | `_result='failed_*'` sem `_error_code` |
| 1480 | `error_code_not_allowed` | P0001 | `retryable` | `failed_retryable` com code fora do subset transient |
| 1486 | `error_code_not_allowed` | P0001 | `terminal` | `failed_terminal` com code fora do subset terminal |
| 1499 | `integrity_cause_invalid` | P0001 | `empty` | `_integrity_cause` presente mas vazio/whitespace |
| 1504 | `integrity_cause_invalid` | P0001 | `unknown` | Valor não pertence a `pcp_integrity_cause` |
| 1512 | `integrity_pair_invalid` | P0001 | (nenhum) | `integrity_cause`/`integrity_facts` inconsistentes |
| 1515 | `integrity_requires_terminal` | P0001 | (nenhum) | Integridade fornecida com `_result <> failed_terminal` |
| 1519 | `integrity_requires_content_conflict` | P0001 | (nenhum) | Integridade fornecida com `error_code <> content_integrity_conflict` |
| 1523 | `content_conflict_requires_cause` | P0001 | (nenhum) | `content_integrity_conflict` sem `integrity_cause`/`integrity_facts` |
| 1538 | `attempt_not_found` | P0001 | (nenhum) | `NOT FOUND` |
| 1554 | `idempotent_conflict` | P0001 | `no_prior_finalization` | Replay em estado terminal sem finalização anterior persistida |
| 1562 | `idempotent_conflict` | P0001 | (nenhum) | Replay: metadados/digest divergem |
| 1572 | `invalid_state` | P0001 | (nenhum) | State fora do domínio permitido |
| 1576 | `lease_expired` | P0001 | (nenhum) | `processing_lease_expires_at < now()` (**não existe expiração de `finalization-lease:v1`**) |
| 1579 | `lease_superseded` | P0001 | (nenhum) | Versão de lease difere |
| 1582 | `lease_invalid` | P0001 | `token` | Hash não bate |
| 1586 | `lease_invalid` | P0001 | `holder` | Holder difere |
| 1592 | `invalid_state` | P0001 | `success_requires_processing` | Sucesso em `state='uploaded'` |
| 1596 | `invalid_state` | P0001 | `batch_present_in_uploaded` | Batch presente em `state='uploaded'` |
| 1602 | `invalid_state` | P0001 | `processing_without_batch` | `state='processing'` finalizando sem batch |
| 1610 | `counters_invalid` | P0001 | `total_rows_ne_ingestion_row_count` | `totalRows` diverge de `pcp_ingestions.row_count` |
| 1618 | `counters_invalid` | P0001 | `total_rows_ne_batch_total_rows` | `totalRows` diverge de `import_batches.total_rows` |
| 1644 | `batch_update_row_count_mismatch` | P0001 | (nenhum) | `ROW_COUNT` do `UPDATE import_batches` diverge do esperado |

Total R6: **26** (soma bate com R6=26 no cabeçalho).

**Retificações C.1.a.3:** linha **1610** é `counters_invalid` DETAIL
literal `total_rows_ne_ingestion_row_count` — **não** é "delegado H6".
Linha **1618** é `counters_invalid` DETAIL literal
`total_rows_ne_batch_total_rows` — os dois DETAILs
(`total_rows_ne_ingestion_row_count` e `total_rows_ne_batch_total_rows`)
**não são agrupados** e correspondem, respectivamente, a 1610 e 1618.

### ap-5. Matriz real de estados (attempt) — implementação física B.2

| Transição | Origem física | Destino | Notas |
|---|---|---|---|
| `(novo) → reserved` | `pcp_prepare` (R1) | `reserved` | Insere ingestão se ausente; cria attempt #1 |
| `reserved → reserved` (replay R1) | `pcp_prepare` replay | `reserved` | **Substitui `reservation_token_hash`; incrementa `reservation_token_version`; renova `commit_deadline`, `last_upload_token_issued_at`, `token_may_remain_valid_until`** |
| `reserved → uploaded` | `pcp_commit_begin` (R2) primeira chamada | `uploaded` | Atribui `processing_lease_*` e `processing_lease_ttl_snapshot` |
| `uploaded → uploaded` (replay R2) | `pcp_commit_begin` replay válido | `uploaded` | **Replay de commit_begin existe SOMENTE quando `state='uploaded'`**; snapshot TTL/holder/hash validados; **não há replay reserved→reserved via commit_begin** |
| `uploaded → processing` | `pcp_open_import_batch_system` (R5) primeira chamada | `processing` | Cria `import_batches`; grava snapshot open_* |
| `processing → processing` (replay R5) | `pcp_open_import_batch_system` replay válido | `processing` | Reutiliza `import_batch_id` |
| `uploaded/processing → uploaded/processing` | R3 renew / R4 takeover | mantém estado | Renew nunca encurta prazo; takeover exige `lease_expired` |
| `uploaded → failed_retryable / failed_terminal` | R6 sem batch | terminal | Exige `_result` de falha; batch não pode existir |
| `processing → succeeded / failed_*` | R6 com batch | terminal | Sucesso exige batch; falha terminal pode carregar integridade |
| `succeeded → succeeded` | R6 replay idempotente | `succeeded` | Digest deve bater |
| `failed_retryable → failed_retryable` | R6 replay | mantém terminal | Digest deve bater |
| `failed_terminal → failed_terminal` | R6 replay | mantém terminal | Digest deve bater |
| `expired / orphaned` (replay) | R6 idempotência | mantém terminal | Aceito **somente** se campos anteriores forem compatíveis |

**Retificações obrigatórias:** `pcp_commit_begin` (R2) **NÃO** transiciona
para `processing`. R2 leva `reserved → uploaded` ou mantém `uploaded` em
replay. Transição para `processing` ocorre **exclusivamente em R5**.
**Não existe replay `reserved → reserved` via commit_begin**; o replay de
R2 ocorre apenas com `state='uploaded'`.

### ap-6. T28 normativo — corpo físico embutido

- **Origem única:** `F1-schema-preflight-r3.1.md`, seção `### A.4`,
  linhas **957..1241** inclusivas (fences ```` ``` ```` inclusive).
- **Localização física após a gravação deste manifesto:** linhas
  716..1000 inclusivas.
- SHA-256 do slice de origem (preflight 957..1241, LF, sem BOM):
  **`538ff68dd20b32f9c93ff0495e124ba65eb2c0ba808961fb7ddc7e19eac78dbf`**.
- SHA-256 do slice embutido (manifesto 716..1000):
  **`538ff68dd20b32f9c93ff0495e124ba65eb2c0ba808961fb7ddc7e19eac78dbf`**.
- Método: `diff <(sed -n '716,1000p' manifest) <(sed -n '957,1241p' preflight)`
  — resultado: **sem saída, match byte a byte**.

<!-- BEGIN T28 EMBEDDED FROM PREFLIGHT A.4 (lines 957..1241) -->
```
 1) BEGIN;
 2) -- Selecionar identidade postgres (owner + rolbypassrls=true).
    --   `RESET ROLE` desfaz um eventual SET ROLE, mas **não é**
    --   por si só prova de identidade; a asserção a seguir é
    --   quem valida.
    RESET ROLE;
    SET LOCAL search_path = public, pg_catalog;

 3) -- Fail-fast de identidade do harness: exige postgres.
    --   Caso o harness oficial venha a utilizar outra role com
    --   privilégios equivalentes (owner de public.* e
    --   rolbypassrls=true), esta asserção deverá ser atualizada
    --   para a role real registrada pelo plano local — nada é
    --   assumido implicitamente.
    DO $ident$
    BEGIN
      IF current_user  IS DISTINCT FROM 'postgres'
         OR session_user IS DISTINCT FROM 'postgres'
      THEN
        RAISE EXCEPTION
          'fixture_setup_failed: T28 requires postgres harness, '
          'current_user=%, session_user=%',
          current_user, session_user;
      END IF;
    END $ident$;

 4) -- Fail-fast externo à fixture (ainda como postgres):
    --   confirma que existe exatamente uma fonte ativa 'connect'.
    DO $fail$ DECLARE n int; BEGIN
      SELECT count(*) INTO n
        FROM public.data_sources
       WHERE code = 'connect' AND active = true;
      IF n <> 1 THEN
        RAISE EXCEPTION 'fixture_setup_failed: expected exactly '
                        '1 active data_sources.code=connect, got %', n;
      END IF;
    END $fail$;

 5) -- Guardrail estrutural pós-migration: as três colunas F1
    --   devem existir. Qualquer ausência é falha explícita da
    --   suíte (NÃO é feature-guard/skip).
    DO $cols$
    DECLARE n int;
    BEGIN
      SELECT count(*) INTO n
        FROM information_schema.columns
       WHERE table_schema = 'public'
         AND table_name   = 'import_batches'
         AND column_name IN ('actor_kind', 'origin', 'pcp_attempt_id');
      IF n <> 3 THEN
        RAISE EXCEPTION
          'fixture_setup_failed: T28 é pós-migration; esperava as '
          '3 colunas F1 (actor_kind, origin, pcp_attempt_id) em '
          'public.import_batches, encontrou %', n;
      END IF;
    END $cols$;

 6) -- Cria linha sintética em auth.users. O trigger
    -- on_auth_user_created dispara handle_new_auth_user() e
    -- insere automaticamente user_profiles(role=supervisor,
    -- status=pending).
    -- id é obtido via gen_random_uuid() e guardado em GUC LOCAL.
    -- O e-mail é derivado do próprio UUID (sem hífens) para
    -- garantir unicidade por execução — evita colisão com
    -- execução concorrente e dependência de estado residual.
    -- Toda a limpeza permanece no ROLLBACK externo único.
    DO $mkusr$
    DECLARE
      v_uid   uuid := gen_random_uuid();
      v_email text := format('pcp-manual-t28-%s@example.invalid',
                             replace(v_uid::text, '-', ''));
    BEGIN
      INSERT INTO auth.users (id, email, is_sso_user, is_anonymous,
                              aud, role, raw_app_meta_data,
                              raw_user_meta_data)
      VALUES (v_uid,
              v_email,
              false, false, 'authenticated', 'authenticated',
              '{}'::jsonb,
              jsonb_build_object('full_name','PCP T28 Fixture'));
      PERFORM set_config('pcp.t28.uid', v_uid::text, true);
    END $mkusr$;


 7) -- Fail-fast: o trigger criou EXATAMENTE uma linha em
    -- user_profiles para o auth_user_id sintético; guarda o
    -- profile_id em GUC LOCAL para a auditoria pós-UPDATE.
    DO $chk$
    DECLARE
      n     int;
      v_uid uuid := current_setting('pcp.t28.uid')::uuid;
      v_pid uuid;
    BEGIN
      SELECT count(*) INTO n
        FROM public.user_profiles
       WHERE auth_user_id = v_uid;
      IF n <> 1 THEN
        RAISE EXCEPTION 'fixture_setup_failed: expected exactly 1 '
                        'user_profiles row for %, got %', v_uid, n;
      END IF;
      SELECT id INTO v_pid
        FROM public.user_profiles
       WHERE auth_user_id = v_uid;
      IF NOT FOUND OR v_pid IS NULL THEN
        RAISE EXCEPTION 'fixture_setup_failed: profile_id ausente '
                        'para v_uid=%', v_uid;
      END IF;
      PERFORM set_config('pcp.t28.profile_id', v_pid::text, true);
    END $chk$;

 8) -- CONFIGURAR o sub ANTES do UPDATE, para que
    -- fn_audit_user_profile_changes registre
    -- actor_user_id/actor_profile_id coerentes.
    SELECT set_config('request.jwt.claim.sub',
                      current_setting('pcp.t28.uid'), true);

 9) -- Ainda como postgres (bypassa RLS): promove o perfil
    -- para role=gerencia, status=active. Dispara
    -- trg_user_profiles_updated_at (BEFORE UPDATE) e
    -- trg_audit_user_profile (AFTER UPDATE) — auditoria
    -- gravará DUAS linhas em user_audit_log com
    -- actor_user_id = auth.uid() = v_uid.
    UPDATE public.user_profiles
       SET role = 'gerencia', status = 'active'
     WHERE auth_user_id = current_setting('pcp.t28.uid')::uuid;

10) -- Confirma auth.uid() e valida os DOIS eventos de auditoria
    -- separadamente (role + status), cada um checando ator, ator-
    -- profile e alvo iguais aos da fixture.
    DO $a1$
    DECLARE
      v_uid uuid := current_setting('pcp.t28.uid')::uuid;
      v_pid uuid := current_setting('pcp.t28.profile_id')::uuid;
    BEGIN
      IF (SELECT auth.uid()) IS DISTINCT FROM v_uid THEN
        RAISE EXCEPTION 'fixture_setup_failed: auth.uid() != v_uid';
      END IF;

      IF NOT EXISTS (
        SELECT 1 FROM public.user_audit_log
         WHERE action                 = 'profile_role_changed'
           AND actor_user_id          = v_uid
           AND actor_profile_id       = v_pid
           AND target_user_profile_id = v_pid)
      THEN
        RAISE EXCEPTION
          'fixture_setup_failed: missing audit row '
          'profile_role_changed for v_uid=%, profile=%', v_uid, v_pid;
      END IF;

      IF NOT EXISTS (
        SELECT 1 FROM public.user_audit_log
         WHERE action                 = 'profile_status_changed'
           AND actor_user_id          = v_uid
           AND actor_profile_id       = v_pid
           AND target_user_profile_id = v_pid)
      THEN
        RAISE EXCEPTION
          'fixture_setup_failed: missing audit row '
          'profile_status_changed for v_uid=%, profile=%', v_uid, v_pid;
      END IF;
    END $a1$;

11) -- Somente agora troca para authenticated para exercitar RPCs.
    SET LOCAL ROLE authenticated;

12) -- Reconfirma auth.uid() sob authenticated.
    DO $a2$
    DECLARE v_uid uuid := current_setting('pcp.t28.uid')::uuid;
    BEGIN
      IF (SELECT auth.uid()) IS DISTINCT FROM v_uid THEN
        RAISE EXCEPTION 'fixture_setup_failed: auth.uid() '
                        'diverged under authenticated';
      END IF;
    END $a2$;

13) -- Batch A: abre pelo fluxo humano legado (fonte real 'connect')
    --          e fecha com success.
    -- Batch B: abre outro batch e fecha com error.
    -- SEM SAVEPOINTs. As duas linhas permanecem até o ROLLBACK final.
    DO $rpc$
    DECLARE v_batch_a uuid; v_batch_b uuid;
    BEGIN
      v_batch_a := public.fn_open_import_batch(
        'connect', 'r3.1', 'fixture-t28-a.xlsx',
        repeat('a', 64), 0);
      PERFORM set_config('pcp.t28.batch_a', v_batch_a::text, true);
      PERFORM public.fn_close_import_batch_success(
        v_batch_a, '{"imported":0,"totalRows":0}'::jsonb);

      v_batch_b := public.fn_open_import_batch(
        'connect', 'r3.1', 'fixture-t28-b.xlsx',
        repeat('b', 64), 0);
      PERFORM set_config('pcp.t28.batch_b', v_batch_b::text, true);
      PERFORM public.fn_close_import_batch_error(
        v_batch_b, 'erro-fixture', '{"imported":0}'::jsonb);
    END $rpc$;

14) -- Força resolução de qualquer CONSTRAINT TRIGGER DEFERRABLE.
    SET CONSTRAINTS ALL IMMEDIATE;

15) -- Asserções finais fail-fast (ainda como authenticated).
    -- Cada SELECT INTO usa FOUND obrigatoriamente e IS DISTINCT
    -- FROM em todas as comparações (todas as colunas comparadas
    -- podem ser NULL após a F1). Nenhum feature-guard: as três
    -- colunas F1 já foram validadas no passo 5.
    DO $asrt$
    DECLARE
      v_uid          uuid := current_setting('pcp.t28.uid')::uuid;
      v_ba           uuid := current_setting('pcp.t28.batch_a')::uuid;
      v_bb           uuid := current_setting('pcp.t28.batch_b')::uuid;
      v_status       text;
      v_imported_by  uuid;
      v_actor_kind   text;
      v_origin       text;
      v_attempt_id   uuid;
      v_error        text;
      v_count        int;
    BEGIN
      -- BATCH A
      SELECT count(*) INTO v_count
        FROM public.import_batches WHERE id = v_ba;
      IF v_count <> 1 THEN
        RAISE EXCEPTION
          't28_assert_failed: batch A count=% (expected 1)', v_count;
      END IF;

      SELECT status, imported_by, actor_kind, origin, pcp_attempt_id
        INTO v_status, v_imported_by, v_actor_kind, v_origin, v_attempt_id
        FROM public.import_batches
       WHERE id = v_ba;
      IF NOT FOUND THEN
        RAISE EXCEPTION 't28_assert_failed: batch A not found';
      END IF;
      IF v_status       IS DISTINCT FROM 'success'
         OR v_imported_by IS DISTINCT FROM v_uid
         OR v_actor_kind  IS DISTINCT FROM 'user'
         OR v_origin      IS NOT NULL
         OR v_attempt_id  IS NOT NULL
      THEN
        RAISE EXCEPTION
          't28_assert_failed: batch A wrong state '
          '(status=%, imported_by=%, actor_kind=%, origin=%, attempt=%)',
          v_status, v_imported_by, v_actor_kind, v_origin, v_attempt_id;
      END IF;

      -- BATCH B
      SELECT count(*) INTO v_count
        FROM public.import_batches WHERE id = v_bb;
      IF v_count <> 1 THEN
        RAISE EXCEPTION
          't28_assert_failed: batch B count=% (expected 1)', v_count;
      END IF;

      SELECT status, imported_by, actor_kind, origin, pcp_attempt_id,
             error_message
        INTO v_status, v_imported_by, v_actor_kind, v_origin,
             v_attempt_id, v_error
        FROM public.import_batches
       WHERE id = v_bb;
      IF NOT FOUND THEN
        RAISE EXCEPTION 't28_assert_failed: batch B not found';
      END IF;
      IF v_status       IS DISTINCT FROM 'error'
         OR v_imported_by IS DISTINCT FROM v_uid
         OR v_actor_kind  IS DISTINCT FROM 'user'
         OR v_origin      IS NOT NULL
         OR v_attempt_id  IS NOT NULL
         OR v_error       IS DISTINCT FROM 'erro-fixture'
      THEN
        RAISE EXCEPTION
          't28_assert_failed: batch B wrong state '
          '(status=%, imported_by=%, actor_kind=%, origin=%, '
          'attempt=%, error=%)',
          v_status, v_imported_by, v_actor_kind, v_origin,
          v_attempt_id, v_error;
      END IF;
    END $asrt$;

16) RESET ROLE;

17) ROLLBACK;   -- único; descarta auth.users, user_profiles,
                -- audit rows, os dois import_batches e o GUC local.
```
<!-- END T28 EMBEDDED -->

### ap-7. Rollback — metadados mecânicos (sem duplicar o corpo)

- Migration draft: `docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r3.1.sql`
  · SHA-256 `6796e0ff9649646b27303d768d5ee39385d6658e4db64143d62772ca58ee7419`.
- Marcador inicial literal: `-- >>> BEGIN F1 ROLLBACK EXECUTABLE <<<` — encontrado **1×** na linha **1721**.
- Marcador final literal: `-- >>> END F1 ROLLBACK EXECUTABLE <<<` — encontrado **1×** na linha **1832**.
- Regra: marcadores **não** integram o corpo. Corpo executável = `(1721, 1832)` = linhas **1722..1831**.
- Quantidade exata de linhas internas: **110**.
- Quantidade exata de bytes (LF, sem BOM): **5.047**.
- SHA-256 do corpo interno: **`bf03791f8adb8ee7932f3517c0b7f29d142d8248fbc76442df86b0e323242505`**.
- Comando reprodutível:
  ```
  sed -n '1722,1831p' F1-migration-draft-r3.1.sql | wc -cl
  sed -n '1722,1831p' F1-migration-draft-r3.1.sql | sha256sum
  ```
- Este manifesto **não** contém uma segunda cópia do corpo do rollback.
- **Fonte canônica única do corpo do rollback**: as linhas 1722..1831
  de `F1-migration-draft-r3.1.sql`. No test plan aprovado do C.1.d, o
  bloco T29 incorpora mecanicamente esse corpo, permanece byte a byte
  idêntico à fonte e está aprovado e congelado como parte do artefato
  `F1-test-plan-r3.1.sql`. Essa incorporação não transforma o test
  plan em uma segunda fonte canônica da migration. A qualificação
  "única cópia executável do repositório" fica **retirada**.

### ap-8. Script canônico `normalized_self_sha256` — localização recomputada

- Preflight: fences ```` ```python ```` ... ```` ``` ```` em
  **linhas 1271..1315** de `F1-schema-preflight-r3.1.md`.
- Manifesto (§13, após as edições C.1.d): fences em
  **linhas 155..199** deste arquivo.
- SHA-256 do slice do preflight (1271..1315, LF, sem BOM):
  **`70e55c3b401f76dce8a3d5954469b780c54dcdc4997924559abba492bedd2c2a`**.
- SHA-256 do slice do manifesto (155..199):
  **`70e55c3b401f76dce8a3d5954469b780c54dcdc4997924559abba492bedd2c2a`**.
- Método: `diff <(sed -n '155,199p' manifest) <(sed -n '1271,1315p' preflight)`
  — resultado: **sem saída, match byte a byte**.
- **VALIDAÇÃO INTERMEDIÁRIA — NÃO É HASH FINAL DO TURNO C.**

### ap-9. Estado da entrega (atualizado em C.1.d)

- **Alterados no C.1.d:** `F1-test-plan-r3.1.sql` e
  `F1-sql-review-manifest-r3.1.md`.
- Test plan (`F1-test-plan-r3.1.sql`) — versão C.1.d entregue para
  auditoria final. SHA-256, bytes e linhas registrados na entrega
  (§14) e no `APÊNDICE C.1.d — FECHAMENTO DOCUMENTAL`.
- Sub-turnos C.1.a, C.1.b, C.1.c — APROVADOS e CONGELADOS.
- Turno C ainda aguarda auditoria final independente.
- Zero consulta, execução ou mutação de banco no C.1.d.
- **F1-EXEC permanece NÃO INICIADA e NÃO AUTORIZADA.**

---

## APÊNDICE C.1.d — FECHAMENTO DOCUMENTAL

Este apêndice registra exclusivamente o escopo do sub-turno C.1.d:
reescrita real de T59 e T60, movimentação mecânica de T29 para o
final da suíte e atualização estritamente editorial do
cabeçalho/rodapé do test plan. Nenhum teste congelado (T1–T28,
T30–T58) foi alterado. Nenhum SQL foi executado. Nenhum banco foi
acessado.

### apd-1. Métricas finais do `F1-test-plan-r3.1.sql`

- SHA-256: **`db712902915a1985e71e9ea16747046154f832b0b6bc25e68e4ac85a10674244`**
- Bytes: **221481** (LF, sem BOM).
- Linhas: **5254**.
- Localização física dos testes-alvo do C.1.d:
  * T28 heading em 2537; T28 ROLLBACK único em 2792.
  * T29 heading em 5084 (**último teste físico da suíte**).
  * T30 heading em 2795.
  * T58 ROLLBACK em 4890.
  * T59 heading em 4892 (novo, C.1.d).
  * T60 heading em 4942 (novo, C.1.d).
- Ordem física: T1..T28 → T30..T60 → T29 → rodapé.
- 60 headings únicos T1..T60 (nenhum ausente, nenhum duplicado).
- 60 `BEGIN;` externos, 59 `ROLLBACK;` externos, 1 `COMMIT;` externo
  (exclusivo do T29). Contagens confirmadas por leitura textual local.
- Zero `assert_true(true)`. Zero `pg_get_functiondef`.
- Zero `upload_deadline`, zero `processing_lease_deadline`.
- Zero subprogramas FUNCTION/PROCEDURE dentro de DO.
- Nenhum `DO ... BEGIN DECLARE ... BEGIN` inválido.

### apd-2. Preservação byte a byte do bloco T29

- **Definição normativa do bloco completo de T29:** conjunto de
  linhas iniciando na linha `-- T29: ROLLBACK EXECUTÁVEL — CORPO
  EXTRAÍDO MECANICAMENTE` (inclusive) e terminando na próxima
  linha `-- =====================================================================`
  (inclusive) — 167 linhas ao todo.
- Localização atual (após movimentação C.1.d): linhas **5084..5250**
  do `F1-test-plan-r3.1.sql`.
- SHA-256 do bloco completo (167 linhas):
  **`eb9168b3ae9336951d9278cf69330d5626fceb783f61edc07c078351c53910ff`**.
- Corpo interno do rollback executável (do `BEGIN;` ao `COMMIT;`
  inclusive): **110 linhas**, **5.047 bytes** em LF sem BOM.
- SHA-256 do corpo interno:
  **`bf03791f8adb8ee7932f3517c0b7f29d142d8248fbc76442df86b0e323242505`**.
- Método reprodutível (leitura local):
  ```
  sed -n '5084,5250p' F1-test-plan-r3.1.sql | sha256sum
  # deve retornar eb9168b3ae9336951d9278cf69330d5626fceb783f61edc07c078351c53910ff
  ```

### apd-3. Auditoria estática — migration congelada

Auditoria estritamente textual sobre `F1-migration-draft-r3.1.sql`
(SHA-256 `6796e0ff9649646b27303d768d5ee39385d6658e4db64143d62772ca58ee7419`).
Nenhum SQL foi executado. Contagens obtidas por leitura textual local:

- `CREATE EXTENSION` (case-insensitive): **0 ocorrências**.
- Chamadas à função `digest(` (pgcrypto): **0 ocorrências**.
- Chamadas a `pg_catalog.sha256(`: **3 ocorrências**.

Este resultado é a contraparte estática da verificação dinâmica de
T59, e sustenta a afirmação normativa de que a primitiva de hash da
F1 é exclusivamente `pg_catalog.sha256` (sem pgcrypto, sem extensão
adicional).

### apd-4. Escopo do T59 (verificação real da primitiva de hash)

T59 executa dentro de `BEGIN; ... ROLLBACK;` externo próprio, no
ambiente `local`|`homolog` do harness, e valida `public.pcp_hash_token`
em cinco frentes:

- **A. Fórmula exata:** `pcp_hash_token(dom, tok)` = `sha256(convert_to(dom || '|' || tok, 'UTF8'))`.
- **B. Tamanho:** cada hash tem exatamente 32 bytes.
- **C. Separação de domínios:** o mesmo token bruto gera hashes
  distintos para `reservation:v1`, `processing-lease:v1` e
  `finalization-lease:v1`.
- **D. Determinismo:** chamadas idênticas produzem o mesmo `bytea`.
- **E. STRICT:** `NULL` em qualquer argumento produz `NULL`.

Nenhuma auditoria é feita via `pg_get_functiondef`. Nenhuma cópia
do texto-fonte da migration é comparada dentro do SQL.

### apd-5. Escopo do T60 (gate final pré-rollback T29)

T60 executa dentro de `BEGIN; ... ROLLBACK;` externo próprio e
valida a integridade mínima do ambiente antes do rollback executável
de T29:

- **Seis RPCs F1:** existência via `to_regprocedure` das assinaturas
  exatas `pcp_prepare`, `pcp_commit_begin`, `pcp_lease_renew`,
  `pcp_lease_takeover`, `pcp_open_import_batch_system`, `pcp_finalize`.
  Para cada RPC: `owner=postgres`, `prosecdef=true` (SECURITY
  DEFINER), `EXECUTE` presente em `service_role` e ausente em `anon`
  e `authenticated` (verificação via `has_function_privilege`).
- **Fonte Connect:** exatamente uma linha em `public.data_sources`
  com `code='connect' AND active=true`.
- **Estrutura mínima:** presença de `public.pcp_ingestions`,
  `public.pcp_ingestion_attempts`, dos quatro ENUMs F1
  (`pcp_ingestion_status`, `pcp_attempt_state`, `pcp_integrity_cause`,
  `pcp_error_code`), das quatro triggers F1 essenciais
  (`pcp_batch_attempt_mirror_chk`, `pcp_attempt_batch_mirror_chk`,
  `pcp_ingestions_current_attempt_chk`,
  `pcp_ingestions_succeeded_attempt_chk`), das três colunas F1 em
  `import_batches` (`actor_kind`, `origin`, `pcp_attempt_id`) e da
  CHECK `import_batches_actor_shape_chk`.
- **Falha explícita:** qualquer ausência ou divergência levanta
  exceção com mensagem clara (`t60_*`).

### apd-6. Cobertura consolidada (matriz atualizada)

| Faixa      | Estado                                             |
|------------|----------------------------------------------------|
| T1–T20     | APROVADOS (C.1.b) — inalterados no C.1.d           |
| T21–T27    | APROVADOS (C.1.c) — inalterados no C.1.d           |
| T28        | APROVADO (C.1.a) — fixture normativa incorporada   |
| T29        | APROVADO (C.1.a) — corpo do rollback congelado; **movido para o final da suíte no C.1.d** |
| T30–T58    | APROVADOS (C.1.c) — inalterados no C.1.d           |
| T59        | ENTREGUE em C.1.d — verificação real de `pcp_hash_token` |
| T60        | ENTREGUE em C.1.d — gate final pré-rollback T29    |

Nenhuma cobertura é apenas declaratória. Total de 60 headings únicos
T1..T60 no arquivo físico. T29 é o último teste físico da suíte.

### apd-7. Confirmação de zero execução (C.1.d)

- Nenhum SQL executado.
- Nenhuma migration aplicada.
- Nenhum banco acessado.
- Nenhuma alteração no Supabase.
- Nenhuma alteração em robôs ou workflows.
- Somente `F1-test-plan-r3.1.sql` e `F1-sql-review-manifest-r3.1.md`
  foram alterados no C.1.d.
- **F1-EXEC NÃO INICIADA e NÃO AUTORIZADA.**
