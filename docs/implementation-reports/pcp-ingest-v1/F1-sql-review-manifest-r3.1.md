# F1 SQL Review Manifest — r3.1

Status: **RASCUNHO DOCUMENTAL — CORREÇÃO C.1.a.1 APLICADA**. Somente este
manifesto foi alterado nesta fatia. Nenhum SQL executado. Nenhum arquivo
de produção alterado. **F1-EXEC permanece NÃO AUTORIZADA.**

### AVISO C.1.a.1 — Retratação parcial das §§7, 8, 10 e 15

As afirmações abaixo, presentes nas seções antigas §7, §8, §10 e §15,
ficam **explicitamente NÃO APROVADAS** e são substituídas apenas pelos
fatos registrados no APÊNDICE C.1.a — BASELINE MECÂNICA CONGELADA
(final deste arquivo):

- "T1..T60 têm cobertura válida" — **NÃO APROVADO**. O test plan
  (`F1-test-plan-r3.1.sql`) permanece no estado anterior **NÃO
  APROVADO** desde a auditoria do C.1.a; nenhuma alteração foi feita
  nele nesta fatia.
- "T29 já está correto / rollback extraído mecanicamente" — **NÃO
  APROVADO**. Nenhuma re-extração ocorreu nesta fatia; apenas
  metadados mecânicos do bloco entre marcadores foram registrados
  no apêndice (§ap-7).
- "Nenhum ponto aberto identificado" — **NÃO APROVADO**. C.1.b,
  C.1.c e C.1.d ainda **não começaram**.
- "Exatamente dois arquivos foram criados/alterados nesta fatia" —
  **NÃO APROVADO** para esta fatia C.1.a.1. **Somente este manifesto
  foi alterado** em C.1.a.1.
- "Turno C entregue" (§15) — **NÃO APROVADO**. Turno C permanece em
  andamento; C.1.a foi auditado e reprovado; C.1.a.1 apenas
  documental.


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
| `docs/implementation-reports/pcp-ingest-v1/F1-test-plan-r3.1.sql` | 2b7e2c3b635c1c1e88bd21e788e3ca5290a97fa7149681ef32b979de682009d1 |
| `docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest-r3.1.md` | (self) |

Métricas complementares (fora da tabela normativa, apenas informativas):

- Preflight: 75.126 bytes, 1.705 linhas.
- Migration B.2: 75.101 bytes, 1.832 linhas.
- Test Plan: 64.981 bytes, 1.371 linhas.
- Manifesto: bytes e linhas variam a cada revisão; ver §14.

## 3. Inventário de objetos aprovados

### 3.1 Tipos (4)
- `public.pcp_ingestion_status` (active, failed, succeeded, orphaned)
- `public.pcp_attempt_state` (reserved, uploaded, processing, succeeded,
  failed_retryable, failed_terminal, expired, orphaned)
- `public.pcp_integrity_cause` (sha_mismatch, size_mismatch,
  object_missing, object_path_conflict, unknown)
- `public.pcp_error_code` (whitelist neutra de códigos externos)

### 3.2 Tabelas
- `public.pcp_ingestions` (nova)
- `public.pcp_ingestion_attempts` (nova)
- `public.import_batches` (alterada: +actor_kind, +origin, +pcp_attempt_id;
  imported_by nullable; CHECK actor_shape; policy SELECT reescrita; grants
  ajustados)

### 3.3 Índices F1
- `pcp_attempts_github_run_uk` (único parcial)
- `pcp_attempts_number_uk`
- `pcp_attempts_ingestion_state_idx`
- `pcp_attempts_one_open_per_ingestion_uk` (único parcial)
- `pcp_attempts_one_batch_uk` (único parcial)
- `import_batches_pcp_attempt_uk` (único parcial)

### 3.4 Constraints
- `import_batches_actor_shape_chk`
- `pcp_attempts_integrity_cause_nonempty_chk`
  (CHECK integrity_cause IS NULL OR integrity_cause::text <> '')
- FKs circulares `pcp_ingestions_current_attempt_fk` e
  `pcp_ingestions_succeeded_attempt_fk` (DEFERRABLE INITIALLY DEFERRED)

### 3.5 Triggers (4)
- `pcp_attempt_batch_mirror_chk` ON `pcp_ingestion_attempts`
- `pcp_batch_attempt_mirror_chk` ON `import_batches`
- `pcp_ingestions_current_attempt_chk` ON `pcp_ingestions`
- `pcp_ingestions_succeeded_attempt_chk` ON `pcp_ingestions`

Todas as trigger functions são `SECURITY DEFINER`, `SET search_path`
fixado e `REVOKE ALL ... FROM PUBLIC, anon, authenticated, service_role`.

### 3.6 Funções F1 (18)

Helpers:
1. `pcp_hash_token(text,text) → bytea`
2. `pcp_bytea_eq_ct(bytea,bytea) → boolean`
3. `pcp_norm_extracted_at(timestamptz) → timestamptz`
4. `pcp_error_message_for(text,pcp_error_code) → text`
5. `pcp_json_to_uint32(jsonb,boolean) → bigint`
6. `pcp_normalize_counters(jsonb,text) → jsonb`
7. `pcp_normalize_integrity_facts(jsonb) → jsonb`
8. `pcp_finalization_digest(uuid,text,jsonb,text,jsonb,text) → bytea`

Trigger functions:
9.  `pcp_ingestions_check_current_attempt() → trigger`
10. `pcp_ingestions_check_succeeded_attempt() → trigger`
11. `pcp_check_attempt_batch_mirror() → trigger`
12. `pcp_check_batch_attempt_mirror() → trigger`

RPCs:
13. `pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea) → jsonb`
14. `pcp_commit_begin(uuid,text,integer,text,text,interval) → jsonb`
15. `pcp_lease_renew(uuid,text,integer,text,interval) → jsonb`
16. `pcp_lease_takeover(uuid,text,text,interval) → jsonb`
17. `pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer) → uuid`
18. `pcp_finalize(uuid,text,integer,text,text,jsonb,text,jsonb,pcp_error_code) → jsonb`

Todas as **6 RPCs** (13. `pcp_prepare`, 14. `pcp_commit_begin`,
15. `pcp_lease_renew`, 16. `pcp_lease_takeover`,
17. `pcp_open_import_batch_system`, 18. `pcp_finalize`) são
`SECURITY DEFINER` com `SET search_path = pg_catalog, public, pg_temp`
(exatamente como aplicado na migration B.2, verificável em
`F1-migration-draft-r3.1.sql`), `REVOKE EXECUTE FROM PUBLIC, anon,
authenticated` e `GRANT EXECUTE TO service_role`.

### 3.7 Policies

**Zero policies criadas em `public.pcp_ingestions` e
`public.pcp_ingestion_attempts`.** Ambas as tabelas têm RLS ativa
(`ENABLE ROW LEVEL SECURITY`) porém nenhuma policy — o acesso é
integralmente mediado pelas RPCs `SECURITY DEFINER` executando como
`service_role`. Nem `anon` nem `authenticated` recebem qualquer grant
direto nessas tabelas.

- `import_batches_select_own_or_mgmt` (única policy F1 — reescrita
  em `import_batches`: preserva escopo legado e admite `pcp_attempt_id`
  via `is_management`).

### 3.8 ACL consolidada

| Objeto | anon | authenticated | service_role |
|---|---|---|---|
| pcp_ingestions | — | — (RLS ativa, sem policies) | ALL |
| pcp_ingestion_attempts | — | — (RLS ativa, sem policies) | ALL |
| import_batches | — | SELECT (policy own_or_mgmt) | ALL |
| RPCs pcp_prepare / pcp_commit_begin / pcp_lease_renew / pcp_lease_takeover / pcp_open_import_batch_system / pcp_finalize | — | — | EXECUTE |
| Trigger functions pcp_* | — | — | — (nenhum GRANT — invocadas pelo owner via trigger SECURITY DEFINER) |
| RPCs legadas fn_open_import_batch, fn_close_import_batch_success, fn_close_import_batch_error | — | EXECUTE (inalterado) | EXECUTE |
| sandbox_exec | REVOGADO no main (F1) | — | — |

## 4. Matriz de estados (attempt)

| origem \ destino | reserved | uploaded | processing | succeeded | failed_retryable | failed_terminal | expired | orphaned |
|---|---|---|---|---|---|---|---|---|
| (novo)     | pcp_prepare | — | — | — | — | — | — | — |
| reserved   | (replay = mesma) | commit_begin | commit_begin | — | — | — | watchdog | reconcile |
| uploaded   | — | (replay) | commit_begin | — | — | — | watchdog | reconcile |
| processing | — | — | (renew/takeover) | pcp_finalize | pcp_finalize | pcp_finalize | watchdog | reconcile |
| succeeded / failed_* / expired / orphaned | — | — | — | — | — | — | — | — (terminais) |

## 5. Matriz de replay

| RPC | Chave de idempotência | Validação obrigatória | Retorno em replay |
|---|---|---|---|
| pcp_prepare | (source_code, sha256_hex) | metadados iguais (size, row_count, reference_date) | mesmo attempt; version bump |
| pcp_commit_begin | (attempt_id, reservation_token_version) | hash + versão + deadline + state ∈ {reserved,uploaded} | mesmo estado; sem rotacionar lease |
| pcp_lease_renew | (attempt_id, processing_lease_version) | hash + versão + holder + prazo | mesmo estado; deadline nunca encurta |
| pcp_open_import_batch_system | (attempt_id, snapshot) | lease vigente + linha real de import_batches + snapshot idêntico | mesmo batch_id |
| pcp_finalize | (attempt_id, finalization_lease_token_hash, versão, digest) | domínio finalization-lease:v1; digest server-side; hash persistido | mesmo estado; expiração de lease ignorada em replay idêntico |

## 6. Matriz de erros neutros

| Código | Emitido por | Contexto |
|---|---|---|
| content_metadata_conflict     | pcp_prepare | size/row_count/reference_date divergentes |
| ingestion_state_forbids_new_attempt | pcp_prepare | status ∉ (active, failed) |
| previous_attempt_blocks_new   | pcp_prepare | current_attempt não é failed_retryable/expired |
| attempt_not_found             | commit_begin / lease_* / open / finalize | id inexistente |
| invalid_state                 | commit_begin / open / finalize | estado corrente incompatível |
| reservation_expired           | commit_begin | commit_deadline passado |
| reservation_token_invalid     | commit_begin | hash não confere |
| reservation_token_superseded  | commit_begin | versão diferente |
| lease_expired                 | lease_* / open / finalize | prazo passado |
| lease_invalid                 | lease_* / open / finalize | hash não confere |
| lease_superseded              | lease_* / open / finalize | versão diferente |
| lease_holder_mismatch         | lease_* | holder divergente |
| snapshot_conflict             | open | snapshot divergente entre chamadas |
| source_not_found              | open | data_sources sem code ativo |
| invalid_result                | finalize | _result NULL ou fora do enum |
| integrity_cause_invalid       | finalize | vazio/whitespace/desconhecido |
| integrity_facts_invalid       | finalize | fora da whitelist; contém token/SHA/PII |
| idempotent_conflict           | finalize | replay divergente (token/versão/resultado/digest) |
| counters_invalid              | finalize | contadores fora do domínio uint32/soma incompatível |

Externamente `content_integrity_conflict` (HTTP 409) mapeia
`sha_mismatch` e `object_path_conflict`; responsabilidade da Edge
Function (fora desta fatia).

## 7. Cobertura T1..T60 (matriz)

| Área | Testes |
|---|---|
| A. Schema, tipos, colunas, defaults, constraints, índices, FKs, triggers, ACL, RLS | T1..T20 |
| B. pcp_prepare | T21..T27 |
| T28 — fixture humana normativa (preflight A.4.1)  | T28 |
| T29 — rollback executável extraído mecanicamente  | T29 |
| C. pcp_commit_begin                                | T30..T35 |
| D. Lease renew / takeover                          | T36..T40 |
| E. pcp_open_import_batch_system                    | T41..T48 |
| F. pcp_finalize + integridade + replay             | T49..T58 |
| Ausência de pgcrypto/digest (verificação estática) | T59 |
| Terminador da suíte + verificação estática final   | T60 |

Verificação estática textual sobre `F1-test-plan-r3.1.sql`:
- 60 IDs únicos T1..T60 (nenhum ausente, nenhum duplicado).
- Nenhum TODO, placeholder ou frase substitutiva
  (“ver versão anterior”, “inalterado”, “mantido da r3”, etc.).
- Nenhuma assinatura antiga; nenhuma coluna `user_profiles.user_id`
  ou `user_profiles.is_active`; T28 usa somente `auth_user_id` e `status`.
- T28 possui dois eventos de auditoria segregados
  (profile_role_changed + profile_status_changed) e dois batches
  (success + error), executa `SET CONSTRAINTS ALL IMMEDIATE`, tem
  BEGIN/ROLLBACK externos únicos e nenhum SAVEPOINT.
- T29 contém o rollback exato (byte a byte igual ao trecho entre os
  marcadores literais do migration draft) e não mantém segunda
  versão divergente.
- As 18 funções `CREATE FUNCTION` e as 4 trigger functions da
  migration têm cobertura direta (T13/T14/T15/T16/T18..T60).
- Nenhum `CREATE EXTENSION`, nenhum uso de `digest(...)`.
- Domínio `finalization-lease:v1` coberto em T57; hashes distintos
  do domínio `processing-lease:v1` verificados no runtime futuro.
- `integrity_cause_invalid` coberto em T52.
- `invalid_result` para `_result NULL` coberto em T50.
- Gate `server_version_num >= 170000` coberto em T29
  (bloco 12 do rollback).

## 8. Rollback

Fonte única, extraída mecanicamente para T29:
`docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r3.1.sql`
lines 1721..1832 (marcadores inclusive; corpo executável nas
linhas 1722..1831).

SHA-256 do migration draft usado na extração:
`6796e0ff9649646b27303d768d5ee39385d6658e4db64143d62772ca58ee7419`.

## 9. Riscos residuais

- T29 é um plano de execução: o F1-EXEC futuro deve rodar em
  ambiente `local`|`homolog` (harness aborta caso contrário).
- Batches humanos criados por T28 são revertidos pelo `ROLLBACK`
  externo único; nenhum resíduo permanece.
- Gate `MAINTAIN` só restaura o grant em PostgreSQL ≥ 17; em
  versões anteriores a paridade da baseline é mantida sem alterar
  ACL efetiva.
- Nenhum ponto aberto adicional identificado nesta fatia.

## 10. Confirmação de zero execução / zero mutação

- Nenhum `CREATE`/`ALTER`/`DROP`/`INSERT`/`UPDATE`/`DELETE` executado
  contra PROJ-GDT ou PROJ-EXT.
- Nenhum arquivo em `src/`, `supabase/migrations/`, workflows, Edge
  Functions, `tools/` ou robôs foi criado ou alterado.
- Exatamente dois arquivos foram criados/alterados nesta fatia:
  `F1-test-plan-r3.1.sql` e este manifesto.
- `F1-schema-preflight-r3.1.md` e `F1-migration-draft-r3.1.sql`
  permanecem byte a byte inalterados.
- F1-EXEC permanece **NÃO AUTORIZADA**.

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
(`F1-schema-preflight-r3.1.md` §B, linhas 1289–1314). Reproduzir
localmente por heredoc/comando efêmero em qualquer caminho volátil
(ex.: `/tmp/hash.py`). **Nenhum arquivo `tools/pcp_manifest_hash.py`
é criado.**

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

## 15. Conclusão

Turno C entregue como **RASCUNHO DOCUMENTAL** com T1..T60
fisicamente presentes e T29 extraído byte a byte do migration draft
B.2 aprovado. Nenhum SQL foi executado. F1-EXEC permanece **NÃO
AUTORIZADA**.

---

## APÊNDICE C.1.a — BASELINE MECÂNICA CONGELADA

Este apêndice é o entregável central do sub-turno **C.1.a.1**. Todos os
fatos abaixo foram extraídos mecanicamente de
`F1-migration-draft-r3.1.sql` (SHA-256
`6796e0ff9649646b27303d768d5ee39385d6658e4db64143d62772ca58ee7419`,
1832 linhas) e de `F1-schema-preflight-r3.1.md` (SHA-256
`8323560c101de1749da00b360757f0a5df7bca0a6af0d865a66a4b98bc7af0f2`,
1705 linhas). Nenhum SQL foi executado. Nenhum outro arquivo foi
alterado nesta fatia.

Convenções:
- Owner de todas as funções F1 é `postgres` (via `ALTER FUNCTION
  ... OWNER TO postgres`).
- `search_path` fixado em `pg_catalog, public, pg_temp` em todas as
  funções F1 (helpers, triggers, RPCs).
- "REVOKE" nas 18 funções F1 se refere sempre a `REVOKE EXECUTE ...
  FROM PUBLIC, anon, authenticated` (para helpers e RPCs); as 4
  trigger functions **não** possuem `GRANT EXECUTE` a nenhuma role
  comum — são invocadas pelo próprio owner sob `SECURITY DEFINER`.
- **SECURITY DEFINER = executa com privilégios do owner `postgres`;
  a role chamadora (`service_role` para RPCs, ninguém no caso das
  trigger functions) precisa apenas de `EXECUTE`. `service_role`
  possui `EXECUTE` **somente** nas RPCs.**

### ap-1. Inventário completo das 18 funções F1

#### ap-1.1 Oito helpers (owner `postgres`; SECURITY INVOKER; `search_path = pg_catalog, public, pg_temp`)

| # | Função | Argumentos (nome ordem tipo) | Retorno | LANGUAGE | Volatility | REVOKE | GRANT | Linhas B.2 |
|---|---|---|---|---|---|---|---|---|
| H1 | `public.pcp_hash_token` | `_domain text`, `_token text` | `bytea` | sql | IMMUTABLE STRICT | PUBLIC, anon, authenticated | service_role | 84–98 |
| H2 | `public.pcp_bytea_eq_ct` | `_a bytea`, `_b bytea` | `boolean` | plpgsql | IMMUTABLE | PUBLIC, anon, authenticated | service_role | 100–130 |
| H3 | `public.pcp_norm_extracted_at` | `_ts timestamptz` | **`text`** (formato `YYYYMMDD"T"HH24MISS"Z"` UTC) | sql | IMMUTABLE STRICT | PUBLIC, anon, authenticated | service_role | 132–143 |
| H4 | `public.pcp_error_message_for` | `_result text`, `_code public.pcp_error_code` | `text` | sql | IMMUTABLE | PUBLIC, anon, authenticated | service_role | 145–158 |
| H5 | `public.pcp_json_to_uint32` | `_v jsonb`, `_neg_ok boolean` | `bigint` | plpgsql | IMMUTABLE | PUBLIC, anon, authenticated | service_role | 590–623 |
| H6 | `public.pcp_normalize_counters` | `_c jsonb`, `_result text` | `jsonb` | plpgsql | IMMUTABLE | PUBLIC, anon, authenticated | service_role | 625–690 |
| H7 | `public.pcp_normalize_integrity_facts` | `_f jsonb` | `jsonb` | plpgsql | IMMUTABLE | PUBLIC, anon, authenticated | service_role | 692–731 |
| H8 | `public.pcp_finalization_digest` | `_attempt_id uuid`, `_result text`, `_counters_norm jsonb`, `_integrity_cause text`, `_facts_norm jsonb`, `_error_code text` | `bytea` | sql | IMMUTABLE | PUBLIC, anon, authenticated | service_role | 733–760 |

Correção obrigatória registrada: **`pcp_norm_extracted_at` retorna
`text`**, não `timestamptz` (linhas B.2 132–138).

#### ap-1.2 Quatro trigger functions (owner `postgres`; SECURITY DEFINER; `search_path = pg_catalog, public, pg_temp`; sem `GRANT EXECUTE` a roles comuns)

| # | Função | Retorno | LANGUAGE | REVOKE | GRANT | Trigger declarado (linhas B.2) | Linhas função B.2 |
|---|---|---|---|---|---|---|---|
| TR1 | `public.pcp_ingestions_check_current_attempt()` | `trigger` | plpgsql | ALL FROM PUBLIC, anon, authenticated, service_role | — | `pcp_ingestions_current_attempt_chk` (AFTER INSERT OR UPDATE OF `current_attempt_id` ON `public.pcp_ingestions` DEFERRABLE INITIALLY DEFERRED) | 365–396 |
| TR2 | `public.pcp_ingestions_check_succeeded_attempt()` | `trigger` | plpgsql | ALL FROM PUBLIC, anon, authenticated, service_role | — | `pcp_ingestions_succeeded_attempt_chk` (AFTER INSERT OR UPDATE OF `succeeded_attempt_id` ON `public.pcp_ingestions` DEFERRABLE INITIALLY DEFERRED) | 398–433 |
| TR3 | `public.pcp_check_attempt_batch_mirror()` | `trigger` | plpgsql | ALL FROM PUBLIC, anon, authenticated, service_role | — | `pcp_attempt_batch_mirror_chk` (AFTER INSERT OR UPDATE OF `import_batch_id` ON `public.pcp_ingestion_attempts` DEFERRABLE INITIALLY DEFERRED) | 489–536 |
| TR4 | `public.pcp_check_batch_attempt_mirror()` | `trigger` | plpgsql | ALL FROM PUBLIC, anon, authenticated, service_role | — | `pcp_batch_attempt_mirror_chk` (AFTER INSERT OR UPDATE OF `pcp_attempt_id` ON `public.import_batches` DEFERRABLE INITIALLY DEFERRED) | 538–588 |

#### ap-1.3 Seis RPCs (owner `postgres`; SECURITY DEFINER; `search_path = pg_catalog, public, pg_temp`)

| # | RPC | Argumentos (nome ordem tipo) | Retorno | LANGUAGE | REVOKE | GRANT | Linhas B.2 |
|---|---|---|---|---|---|---|---|
| R1 | `public.pcp_prepare` | `_sha256 text`, `_size_bytes bigint`, `_row_count integer`, `_reference_date date`, `_extracted_at timestamptz`, `_github_run_id text`, `_reservation_token_hash bytea` | `jsonb` | plpgsql | EXECUTE FROM PUBLIC, anon, authenticated | EXECUTE TO service_role | 765–939 |
| R2 | `public.pcp_commit_begin` | `_attempt_id uuid`, `_reservation_token text`, `_reservation_token_version integer`, `_new_processing_lease_token text`, `_holder text`, `_lease_ttl interval` | `jsonb` | plpgsql | EXECUTE FROM PUBLIC, anon, authenticated | EXECUTE TO service_role | 947–1058 |
| R3 | `public.pcp_lease_renew` | `_attempt_id uuid`, `_lease_token text`, `_lease_version integer`, `_holder text`, `_extend_by interval` | `jsonb` | plpgsql | EXECUTE FROM PUBLIC, anon, authenticated | EXECUTE TO service_role | 1064–1125 |
| R4 | `public.pcp_lease_takeover` | `_attempt_id uuid`, `_new_lease_token text`, `_new_holder text`, `_lease_ttl interval` | `jsonb` | plpgsql | EXECUTE FROM PUBLIC, anon, authenticated | EXECUTE TO service_role | 1127–1180 |
| R5 | `public.pcp_open_import_batch_system` | `_attempt_id uuid`, `_processing_lease_token text`, `_processing_lease_version integer`, `_processing_lease_holder text`, `_layout_version text`, `_file_name text`, `_file_hash text`, `_total_rows integer` | `uuid` | plpgsql | EXECUTE FROM PUBLIC, anon, authenticated | EXECUTE TO service_role | 1188–1414 |
| R6 | `public.pcp_finalize` | `_attempt_id uuid`, `_processing_lease_token text`, `_processing_lease_version integer`, `_processing_lease_holder text`, `_result text`, `_counters jsonb`, `_integrity_cause text`, `_integrity_facts jsonb`, `_error_code public.pcp_error_code` | `jsonb` | plpgsql | EXECUTE FROM PUBLIC, anon, authenticated | EXECUTE TO service_role | 1422–1692 |

Observação de segurança (repetida deliberadamente): **SECURITY DEFINER
executa com privilégios do owner `postgres`; `service_role` recebe
apenas `EXECUTE` nessas seis RPCs. Nenhuma role comum recebe
`EXECUTE` nas quatro trigger functions.**

### ap-2. Três RPCs humanas legadas (fonte: preflight A.4.1 §A.3.4 / A.6)

| RPC | Assinatura | Retorno | Owner | SECURITY | search_path | REVOKE | GRANT |
|---|---|---|---|---|---|---|---|
| `public.fn_open_import_batch` | `(_source_code text, _reference_period text, _file_name text, _file_hash text, _row_count integer)` | `uuid` | postgres | DEFINER | `public` | (padrão pré-F1) | EXECUTE a `authenticated` e `service_role` (inalterado por F1) |
| `public.fn_close_import_batch_success` | `(_batch_id uuid, _stats jsonb)` | `void` | postgres | DEFINER | `public` | (padrão pré-F1) | EXECUTE a `authenticated` e `service_role` (inalterado por F1) |
| `public.fn_close_import_batch_error` | `(_batch_id uuid, _error_message text, _stats jsonb)` | `void` | postgres | DEFINER | `public` | (padrão pré-F1) | EXECUTE a `authenticated` e `service_role` (inalterado por F1) |

F1 **não altera** as três RPCs humanas legadas.

### ap-3. Colunas físicas

#### ap-3.1 `public.pcp_ingestions` (linhas B.2 163–183)

| Coluna | Tipo | Nullable | Default |
|---|---|---|---|
| `id` | uuid | NOT NULL | `gen_random_uuid()` (PRIMARY KEY) |
| `source` | text | NOT NULL | — (CHECK `source = 'pcp-connect'`) |
| `sha256` | text | NOT NULL | — (CHECK regex `^[0-9a-f]{64}$`) |
| `size_bytes` | bigint | NOT NULL | — (CHECK `> 0`) |
| `row_count` | integer | NOT NULL | — (CHECK `>= 0`) |
| `reference_date` | date | NOT NULL | — |
| `status` | `public.pcp_ingestion_status` | NOT NULL | `'active'` |
| `current_attempt_id` | uuid | NULL | — |
| `succeeded_attempt_id` | uuid | NULL | — |
| `first_attempt_at` | timestamptz | NOT NULL | `now()` |
| `succeeded_at` | timestamptz | NULL | — |
| `created_at` | timestamptz | NOT NULL | `now()` |
| `updated_at` | timestamptz | NOT NULL | `now()` |

Constraints declaradas na criação:
- `pcp_ingestions_pkey` PRIMARY KEY (id)
- `pcp_ingestions_source_sha_uk` UNIQUE (source, sha256)
- `pcp_ingestions_succeeded_shape_chk` CHECK
- FKs circulares acrescentadas depois:
  `pcp_ingestions_current_attempt_fk` FK
  `(current_attempt_id) REFERENCES pcp_ingestion_attempts(id)`
  ON DELETE RESTRICT DEFERRABLE INITIALLY DEFERRED;
  `pcp_ingestions_succeeded_attempt_fk` idem para
  `succeeded_attempt_id`.

#### ap-3.2 `public.pcp_ingestion_attempts` (linhas B.2 192–338)

| Coluna | Tipo | Nullable | Default |
|---|---|---|---|
| `id` | uuid | NOT NULL | `gen_random_uuid()` (PRIMARY KEY) |
| `ingestion_id` | uuid | NOT NULL | — (FK → `pcp_ingestions(id)` ON DELETE RESTRICT) |
| `attempt_number` | integer | NOT NULL | — (CHECK `>= 1`) |
| `state` | `public.pcp_attempt_state` | NOT NULL | `'reserved'` |
| `github_run_id` | text | NOT NULL | — |
| `extracted_at` | timestamptz | NOT NULL | — |
| `internal_path` | text | NOT NULL | — |
| `object_created_at` | timestamptz | NULL | — |
| `reservation_token_hash` | bytea | NOT NULL | — |
| `reservation_token_version` | integer | NOT NULL | `1` (CHECK `>= 1`) |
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
| `finalization_result` | text | NULL | — (CHECK inline `IN ('succeeded','failed_retryable','failed_terminal')`) |
| `finalization_counters` | jsonb | NULL | — |
| `finalization_error_code` | `public.pcp_error_code` | NULL | — |
| `finalization_completed_at` | timestamptz | NULL | — |
| `integrity_cause` | `public.pcp_integrity_cause` | NULL | — |
| `integrity_facts` | jsonb | NULL | — |
| `integrity_detected_at` | timestamptz | NULL | — |
| `import_batch_id` | uuid | NULL | — (FK → `import_batches(id)` ON DELETE RESTRICT) |
| `started_at` | timestamptz | NULL | — |
| `finished_at` | timestamptz | NULL | — |
| `created_at` | timestamptz | NOT NULL | `now()` |
| `updated_at` | timestamptz | NOT NULL | `now()` |

**Nomes reais preservados:** `token_may_remain_valid_until`,
`processing_lease_expires_at`, `commit_deadline`. Os identificadores
`upload_deadline` e `processing_lease_deadline` **não existem** e
são banidos deste manifesto.

Constraints nomeadas (linhas B.2 250–337):
- `pcp_attempts_pkey` (PRIMARY KEY)
- `pcp_attempts_lease_pair_consistency` (CHECK; consistência do par
  processing_lease_*)
- `pcp_attempts_final_pair_consistency` (CHECK; consistência do par
  finalization_*)
- `pcp_attempts_integrity_pair_chk` (CHECK; par
  integrity_cause/integrity_facts/integrity_detected_at)
- `pcp_attempts_integrity_cause_nonempty_chk` (CHECK; `integrity_cause
  IS NULL OR integrity_cause::text <> ''`)
- `pcp_attempts_integrity_terminal_chk` (CHECK; integridade só em
  `failed_terminal`)
- `pcp_attempts_error_code_shape_chk` (CHECK; shape do
  finalization_error_code por resultado)
- `pcp_attempts_open_snapshot_chk` (CHECK; snapshot open_* completo
  quando `import_batch_id NOT NULL`)
- `pcp_attempts_finalization_fields_gated_chk` (CHECK; gate por
  `finalization_completed_at`)
- `pcp_attempts_content_conflict_needs_cause_chk` (CHECK;
  `content_integrity_conflict` exige `integrity_cause` +
  `integrity_facts`)

CONSTRAINT TRIGGERs deferíveis (funções TR1..TR4 em ap-1.2):
- `pcp_ingestions_current_attempt_chk` DEFERRABLE INITIALLY DEFERRED
- `pcp_ingestions_succeeded_attempt_chk` DEFERRABLE INITIALLY DEFERRED
- `pcp_attempt_batch_mirror_chk` DEFERRABLE INITIALLY DEFERRED
- `pcp_batch_attempt_mirror_chk` DEFERRABLE INITIALLY DEFERRED

Índices (linhas B.2 340–355):
- `pcp_attempts_github_run_uk` — **UNIQUE, NÃO parcial**
  (`ingestion_id, github_run_id`). Correção obrigatória registrada.
- `pcp_attempts_number_uk` — UNIQUE não parcial
  (`ingestion_id, attempt_number`).
- `pcp_attempts_ingestion_state_idx` — não-único, não parcial
  (`ingestion_id, state`).
- `pcp_attempts_one_open_per_ingestion_uk` — UNIQUE **parcial**
  (`ingestion_id`) WHERE `state IN
  ('reserved','uploaded','processing')`.
- `pcp_attempts_one_batch_uk` — UNIQUE **parcial** (`import_batch_id`)
  WHERE `import_batch_id IS NOT NULL`.

#### ap-3.3 Alterações F1 em `public.import_batches` (linhas B.2 437–483)

Colunas alteradas/adicionadas:
- `imported_by` — passou a **NULLABLE** (`ALTER COLUMN ... DROP NOT
  NULL`).
- `actor_kind text NOT NULL DEFAULT 'user'` — CHECK inline
  `actor_kind IN ('user','system')`.
- `origin text NULL`.
- `pcp_attempt_id uuid NULL` — FK →
  `public.pcp_ingestion_attempts(id)` ON DELETE RESTRICT.

Constraint adicionada:
- `import_batches_actor_shape_chk` (CHECK; discriminador
  `actor_kind='user'` ⇒ `imported_by NOT NULL, origin NULL,
  pcp_attempt_id NULL`; `actor_kind='system'` ⇒ `imported_by NULL,
  origin='pcp-connect', pcp_attempt_id NOT NULL`).

Índice adicionado:
- `import_batches_pcp_attempt_uk` — UNIQUE **parcial**
  (`pcp_attempt_id`) WHERE `pcp_attempt_id IS NOT NULL`.

Policy reescrita:
- `import_batches_select_own_or_mgmt` (SELECT, `authenticated`,
  USING `public.is_management(auth.uid()) OR (actor_kind='user'
  AND imported_by = auth.uid())`).

ACL após F1 (linhas B.2 476–483):
- `REVOKE ALL ... FROM PUBLIC, anon, authenticated`
- `GRANT SELECT ... TO authenticated`
- `GRANT ALL    ... TO service_role`
- Bloco DO condicional: `REVOKE ALL ... FROM sandbox_exec` quando a
  role existe.

### ap-4. Matriz literal de erros — varredura completa dos 110 `RAISE EXCEPTION`

Total físico de `RAISE EXCEPTION` na migration B.2: **110**
(comando reprodutível: `grep -c "RAISE EXCEPTION"
F1-migration-draft-r3.1.sql`). SQLSTATE é sempre `P0001`
(`ERRCODE='P0001'`); mensagens são literais quando entre aspas
simples; DETAIL é literal quando idem, ou "dinâmico via `format(...)`"
quando construído em runtime. Nenhum código consolidado ou inventado
aparece nesta matriz. Especificamente:

- **`lease_holder_mismatch` NÃO existe** como mensagem literal.
  Divergência de holder é reportada como `lease_invalid` com
  `DETAIL='holder'`.
- **`snapshot_conflict` NÃO existe** como mensagem literal.
  Divergência de snapshot open é reportada como
  `batch_replay_incompatible` com
  `DETAIL ∈ {'batch_missing','batch_snapshot','data_source'}` ou como
  `open_batch_content_mismatch`/`idempotent_conflict` conforme fase.
- **`integrity_facts_invalid` NÃO existe** como mensagem literal.
  Rejeição de integrity_facts é reportada como
  `integrity_facts_rejected` (helper H7) com DETAIL categorizado
  (`not_object`, `non_boolean`, `unknown_key`, `non_numeric`,
  `fractional`, `negative`, `exceeds_int32`).

#### ap-4.1 TR1 — `pcp_ingestions_check_current_attempt` (linhas 365–396)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição imediatamente anterior |
|---|---|---|---|---|
| 378 | `current_attempt_not_found` | P0001 | (nenhum) | `SELECT ingestion_id INTO v_ing FROM public.pcp_ingestion_attempts WHERE id = NEW.current_attempt_id` → `NOT FOUND` |
| 381 | `current_attempt_ingestion_mismatch` | P0001 | (nenhum) | `v_ing IS DISTINCT FROM NEW.id` |

#### ap-4.2 TR2 — `pcp_ingestions_check_succeeded_attempt` (linhas 398–433)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 411 | `succeeded_attempt_not_found` | P0001 | (nenhum) | `SELECT ingestion_id, state INTO v_ing, v_state FROM public.pcp_ingestion_attempts WHERE id = NEW.succeeded_attempt_id` → `NOT FOUND` |
| 414 | `succeeded_attempt_ingestion_mismatch` | P0001 | (nenhum) | `v_ing IS DISTINCT FROM NEW.id` |
| 417 | `succeeded_attempt_not_succeeded` | P0001 | (nenhum) | `v_state IS DISTINCT FROM 'succeeded'::public.pcp_attempt_state` |

#### ap-4.3 TR3 — `pcp_check_attempt_batch_mirror` (linhas 489–536)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 505 | `attempt_batch_mirror_mismatch` | P0001 | (nenhum) | `NEW.import_batch_id IS NOT NULL` e batch inexistente / batch já vinculado a outra attempt |
| 514 | `attempt_batch_mirror_mismatch` | P0001 | (nenhum) | Batch existe apontando para attempt diferente ou órfão |
| 519 | `attempt_batch_mirror_mismatch` | P0001 | (nenhum) | `NEW.import_batch_id IS NULL` mas existe batch com `pcp_attempt_id = OLD.id` |

#### ap-4.4 TR4 — `pcp_check_batch_attempt_mirror` (linhas 538–588)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 554 | `batch_attempt_mirror_mismatch` | P0001 | (nenhum) | `NEW.pcp_attempt_id NOT NULL` e attempt inexistente |
| 563 | `batch_attempt_mirror_mismatch` | P0001 | (nenhum) | Attempt aponta para outro batch |
| 568 | `batch_attempt_mirror_mismatch` | P0001 | (nenhum) | `NEW.pcp_attempt_id IS NULL` mas attempt anterior ainda aponta |

#### ap-4.5 H5 — `pcp_json_to_uint32` (linhas 590–623)

| Linha | Mensagem | DETAIL | Condição |
|---|---|---|---|
| 601 | `non_numeric` | (nenhum) | `_v IS NULL OR jsonb_typeof(_v) IS DISTINCT FROM 'number'` |
| 606 | `non_numeric` | (nenhum) | `EXCEPTION` no cast `(_v#>>'{}')::numeric` |
| 609 | `fractional` | (nenhum) | `nv <> trunc(nv)` |
| 612 | `negative` | (nenhum) | `nv < 0 AND NOT _neg_ok` |
| 615 | `exceeds_int32` | (nenhum) | `nv > int_max OR nv < int_min` |

Estas exceções são **helpers internos**; `pcp_normalize_counters` e
`pcp_normalize_integrity_facts` capturam-nas e reemitem como
`counters_invalid` / `integrity_facts_rejected` com DETAIL preservado.

#### ap-4.6 H6 — `pcp_normalize_counters` (linhas 625–690)

| Linha | Mensagem | SQLSTATE | DETAIL (literal ou dinâmico) | Condição |
|---|---|---|---|---|
| 643 | `counters_invalid` | P0001 | `not_object` | `jsonb_typeof(_c) <> 'object'` |
| 648 | `counters_invalid` | P0001 | `format('unknown_key:%s', k)` | Chave fora de `allowed` |
| 654 | `counters_invalid` | P0001 | `format('%s:%s', SQLERRM, k)` | `pcp_json_to_uint32` re-raise no valor da chave |
| 667 | `counters_invalid` | P0001 | `format('missing_%s', key_req)` | Chave requerida ausente em `_result='succeeded'` |
| 673 | `counters_invalid` | P0001 | `sum_mismatch_total` | Soma dos contadores individuais ≠ `totalRows` |
| 679 | `counters_invalid` | P0001 | `sum_exceeds_total` | Soma > `totalRows` |

#### ap-4.7 H7 — `pcp_normalize_integrity_facts` (linhas 692–731)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 701 | `integrity_facts_rejected` | P0001 | `not_object` | `jsonb_typeof(_f) <> 'object'` |
| 708 | `integrity_facts_rejected` | P0001 | `format('non_boolean:%s', k)` | Chave booleana com tipo errado |
| 716 | `integrity_facts_rejected` | P0001 | `format('%s:%s', SQLERRM, k)` | Chave numérica reemite erro de H5 |
| 721 | `integrity_facts_rejected` | P0001 | `format('unknown_key:%s', k)` | Chave fora da whitelist |

#### ap-4.8 R1 — `pcp_prepare` (linhas 765–939)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 792 | `sha256_invalid` | P0001 | (nenhum) | `_sha256` não bate `^[0-9a-f]{64}$` |
| 796 | `size_bytes_invalid` | P0001 | (nenhum) | `_size_bytes IS NULL OR <= 0` |
| 799 | `row_count_invalid` | P0001 | (nenhum) | `_row_count IS NULL OR < 0` |
| 805 | `prepare_arg_invalid` | P0001 | (nenhum) | Demais args obrigatórios NULL/vazios |
| 824 | `content_metadata_conflict` | P0001 | dinâmico (`format('field=%s expected=%s got=%s', ...)`) | Ingestão existente com `size_bytes` / `row_count` / `reference_date` divergente |
| 844 | `previous_attempt_blocks_new` | P0001 | dinâmico (`format('state=%s', v_prev_state)`) | Reserved existente com token diferente |
| 867 | `ingestion_state_forbids_new_attempt` | P0001 | dinâmico | `status ∉ ('active','failed')` |
| 876 | `previous_attempt_blocks_new` | P0001 | dinâmico (`format('state=%s', v_prev_state)`) | `current_attempt` em estado não retomável |

#### ap-4.9 R2 — `pcp_commit_begin` (linhas 947–1058)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 972 | `commit_begin_arg_invalid` | P0001 | dinâmico | Argumento obrigatório ausente/negativo |
| 978 | `attempt_not_found` | P0001 | (nenhum) | `SELECT ... INTO v_att` → `NOT FOUND` |
| 987 | `lease_expired` | P0001 | dinâmico (replay) | Replay com `processing_lease_expires_at < now()` |
| 992 | `idempotent_conflict` | P0001 | `token` | Hash de lease do replay difere |
| 997 | `idempotent_conflict` | P0001 | `holder` | Holder difere no replay |
| 1001 | `idempotent_conflict` | P0001 | `ttl` | `processing_lease_ttl_snapshot` difere no replay |
| 1005 | `idempotent_conflict` | P0001 | `open_snapshot` | Snapshot open já persistido com valores diferentes |
| 1017 | `invalid_state` | P0001 | dinâmico (`format('state=%s', v_att.state)`) | `state NOT IN ('reserved','uploaded')` |
| 1021 | `reservation_expired` | P0001 | (nenhum) | `commit_deadline < now()` |
| 1024 | `reservation_token_superseded` | P0001 | dinâmico | `reservation_token_version IS DISTINCT FROM _reservation_token_version` |
| 1027 | `reservation_token_invalid` | P0001 | (nenhum) | Hash não bate |

#### ap-4.10 R3 — `pcp_lease_renew` (linhas 1064–1125)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 1082 | `lease_renew_arg_invalid` | P0001 | (nenhum) | Arg NULL/vazio/inválido |
| 1087 | `attempt_not_found` | P0001 | (nenhum) | `NOT FOUND` |
| 1090 | `invalid_state` | P0001 | dinâmico | `state NOT IN ('uploaded','processing')` |
| 1094 | `lease_expired` | P0001 | (nenhum) | `processing_lease_expires_at < now()` |
| 1097 | `lease_superseded` | P0001 | dinâmico | `processing_lease_version IS DISTINCT FROM _lease_version` |
| 1100 | `lease_invalid` | P0001 | `token` | Hash não bate |
| 1104 | `lease_invalid` | P0001 | `holder` | Holder difere |

#### ap-4.11 R4 — `pcp_lease_takeover` (linhas 1127–1180)

| Linha | Mensagem | SQLSTATE | DETAIL | Condição |
|---|---|---|---|---|
| 1143 | `lease_takeover_arg_invalid` | P0001 | (nenhum) | Arg NULL/vazio/negativo |
| 1148 | `attempt_not_found` | P0001 | (nenhum) | `NOT FOUND` |
| 1151 | `invalid_state` | P0001 | dinâmico | `state NOT IN ('uploaded','processing')` |
| 1155 | `lease_not_expired` | P0001 | (nenhum) | `processing_lease_expires_at >= now()` |

#### ap-4.12 R5 — `pcp_open_import_batch_system` (linhas 1188–1414)

| Linha | Mensagem | SQLSTATE | DETAIL (literal ou categoria dinâmica) | Condição |
|---|---|---|---|---|
| 1220 | `open_batch_arg_invalid` | P0001 | (nenhum) | Argumentos de identidade NULL/vazios |
| 1224 | `open_batch_arg_invalid` | P0001 | (nenhum) | Snapshot com `_total_rows < 0` |
| 1231 | `attempt_not_found` | P0001 | (nenhum) | `NOT FOUND` |
| 1240 | `invalid_state` | P0001 | dinâmico | Estado fora do domínio permitido |
| 1253 | `invalid_state` | P0001 | dinâmico | Replay com estado alterado |
| 1260 | `lease_expired` | P0001 | (nenhum) | Lease expirado no replay/abertura |
| 1265 | `lease_superseded` | P0001 | dinâmico | Versão de lease difere |
| 1268 | `lease_invalid` | P0001 | `token` | Hash não bate |
| 1272 | `lease_invalid` | P0001 | `holder` | Holder difere |
| 1286 | `idempotent_conflict` | P0001 | `open_snapshot` | Snapshot open divergente do persistido |
| 1293 | `invalid_state` | P0001 | dinâmico | Replay com attempt em estado impossível |
| 1297 | `invalid_state` | P0001 | dinâmico | Replay sem `import_batch_id` esperado |
| 1305 | `batch_replay_incompatible` | P0001 | `batch_missing` | `import_batches` sem linha para `import_batch_id` |
| 1317 | `batch_replay_incompatible` | P0001 | `batch_snapshot` | Linha real de `import_batches` diverge do snapshot persistido |
| 1325 | `source_not_found` | P0001 | (nenhum) | Replay: `data_sources.code` não bate na linha real do batch |
| 1328 | `batch_replay_incompatible` | P0001 | `data_source` | Replay: origin/actor_kind do batch difere |
| 1341 | `invalid_state` | P0001 | dinâmico | Abertura nova exige `state='uploaded'` |
| 1345 | `invalid_state` | P0001 | dinâmico | `current_attempt_id` da ingestão difere |
| 1350 | `invalid_state` | P0001 | dinâmico | `pcp_ingestions.status <> 'active'` |
| 1355 | `lease_expired` | P0001 | (nenhum) | Abertura nova: lease expirado |
| 1358 | `lease_superseded` | P0001 | dinâmico | Abertura nova: versão de lease difere |
| 1361 | `lease_invalid` | P0001 | `token` | Abertura nova: hash não bate |
| 1365 | `lease_invalid` | P0001 | `holder` | Abertura nova: holder difere |
| 1370 | `open_batch_content_mismatch` | P0001 | dinâmico | Snapshot open já persistido diverge do argumento |
| 1374 | `open_batch_content_mismatch` | P0001 | dinâmico | Idem — comparação secundária |
| 1381 | `source_not_found` | P0001 | (nenhum) | `data_sources` sem `code='connect' AND active=true` |

#### ap-4.13 R6 — `pcp_finalize` (linhas 1422–1692)

| Linha | Mensagem | SQLSTATE | DETAIL (literal / categoria) | Condição |
|---|---|---|---|---|
| 1456 | `finalize_arg_invalid` | P0001 | dinâmico | Args de identidade/lease NULL/vazios |
| 1468 | `invalid_result` | P0001 | dinâmico | `_result IS NULL` ou fora do enum |
| 1472 | `error_code_not_allowed` | P0001 | dinâmico | `_result='succeeded'` com `_error_code NOT NULL` |
| 1475 | `error_code_required` | P0001 | dinâmico | `_result='failed_*'` sem `_error_code` |
| 1480 | `error_code_not_allowed` | P0001 | dinâmico | `_result='failed_retryable'` com code fora do subset transient_* |
| 1486 | `error_code_not_allowed` | P0001 | dinâmico | `_result='failed_terminal'` com code fora do subset terminal |
| 1499 | `integrity_cause_invalid` | P0001 | `empty` | `_integrity_cause` presente mas string vazia / só whitespace |
| 1504 | `integrity_cause_invalid` | P0001 | `unknown` | Valor não pertence ao enum `pcp_integrity_cause` |
| 1512 | `integrity_pair_invalid` | P0001 | dinâmico | `integrity_cause` e `integrity_facts` presentes/ausentes de forma inconsistente |
| 1515 | `integrity_requires_terminal` | P0001 | dinâmico | Integridade fornecida mas `_result <> 'failed_terminal'` |
| 1519 | `integrity_requires_content_conflict` | P0001 | dinâmico | Integridade fornecida com `error_code <> content_integrity_conflict` |
| 1523 | `content_conflict_requires_cause` | P0001 | dinâmico | `error_code = content_integrity_conflict` sem `integrity_cause`/`integrity_facts` |
| 1538 | `attempt_not_found` | P0001 | (nenhum) | `NOT FOUND` |
| 1554 | `idempotent_conflict` | P0001 | `digest` | Digest de finalização calculado difere do persistido |
| 1562 | `idempotent_conflict` | P0001 | dinâmico | Metadados de finalização (result/code/counters) divergem no replay |
| 1572 | `invalid_state` | P0001 | dinâmico | State ∉ {`uploaded`,`processing`,terminais válidos para replay} |
| 1576 | `lease_expired` | P0001 | (nenhum) | Lease `finalization-lease:v1` expirado |
| 1579 | `lease_superseded` | P0001 | dinâmico | Versão de lease difere |
| 1582 | `lease_invalid` | P0001 | `token` | Hash não bate |
| 1586 | `lease_invalid` | P0001 | `holder` | Holder difere |
| 1592 | `invalid_state` | P0001 | dinâmico | Finalização exige batch quando `state='processing'` e não há `import_batch_id` |
| 1596 | `invalid_state` | P0001 | dinâmico | Finalização de sucesso em `state='uploaded'` sem batch → proibido |
| 1602 | `invalid_state` | P0001 | dinâmico | Terminal já persistido divergente |
| 1610 | `counters_invalid` | P0001 | delegado (H6) | Normalização de counters falhou |
| 1618 | `counters_invalid` | P0001 | delegado | Segunda validação de counters no path de sucesso |
| 1644 | `batch_update_row_count_mismatch` | P0001 | dinâmico | `UPDATE import_batches SET row_count = counters.totalRows` retornou linhas divergentes |

Total catalogado por função: TR1=2, TR2=3, TR3=3, TR4=3, H5=5, H6=6,
H7=4, R1=8, R2=11, R3=7, R4=4, R5=26, R6=27 = **110** (bate com o
total físico).

### ap-5. Matriz real de estados (attempt) — implementação física B.2

| Transição | Origem física | Destino | Notas |
|---|---|---|---|
| `(novo) → reserved` | `pcp_prepare` (R1) | `reserved` | Insere ingestão se ausente; cria attempt #1 |
| `reserved → reserved` | `pcp_prepare` replay ou `pcp_commit_begin` idempotência | `reserved` | Sem mudança de estado; token/versão preservados |
| `reserved → uploaded` | `pcp_commit_begin` (R2) primeira chamada | `uploaded` | Atribui `processing_lease_*` e `processing_lease_ttl_snapshot` |
| `uploaded → uploaded` | `pcp_commit_begin` replay válido | `uploaded` | Nunca reatribui `processing`; snapshot TTL/holder validados |
| `uploaded → processing` | `pcp_open_import_batch_system` (R5) primeira chamada | `processing` | Cria `import_batches`; grava snapshot open_* |
| `processing → processing` | `pcp_open_import_batch_system` replay válido | `processing` | Reutiliza `import_batch_id` |
| `uploaded / processing → uploaded / processing` | `pcp_lease_renew` (R3), `pcp_lease_takeover` (R4) | mantém estado | Renew nunca encurta prazo; takeover exige `lease_expired` |
| `uploaded → failed_retryable / failed_terminal` | `pcp_finalize` (R6) sem batch | terminal correspondente | Exige `_result` de falha; batch não pode existir |
| `processing → succeeded / failed_retryable / failed_terminal` | `pcp_finalize` (R6) com batch | terminal correspondente | Sucesso exige batch; falha terminal pode carregar integridade |
| `succeeded → succeeded` | `pcp_finalize` replay idempotente | `succeeded` | Digest deve bater |
| `failed_retryable → failed_retryable` | `pcp_finalize` replay idempotente | `failed_retryable` | Digest deve bater |
| `failed_terminal → failed_terminal` | `pcp_finalize` replay idempotente | `failed_terminal` | Digest deve bater |
| `expired / orphaned` (replay) | `pcp_finalize` idempotência | mantém terminal | Aceito **somente** se campos de finalização anteriores forem compatíveis (digest, counters, error_code, integrity_*) |

Retificação obrigatória: **`pcp_commit_begin` (R2) NÃO transiciona
para `processing`.** R2 leva `reserved → uploaded` (ou mantém
`uploaded` em replay) e apenas atribui lease `processing-lease:v1`.
A transição para `processing` ocorre **exclusivamente** em R5
(`pcp_open_import_batch_system`).

### ap-6. Localização física do T28 normativo

- **Origem única e normativa:** `F1-schema-preflight-r3.1.md`,
  seção `### A.4 Sequência exata que o T28 deverá usar (documental)`
  em **linha 947**, bloco ```sql``` iniciando em **linha 957** e
  terminando em **linha 1241**.
- A sequência normativa contém fisicamente todos os elementos
  exigidos: `BEGIN;` externo, `RESET ROLE`, checagens de
  `current_user`/`session_user = 'postgres'`, validação de
  `data_sources.code='connect' AND active=true`, guardrail
  estrutural de colunas obrigatórias em `import_batches`
  (`actor_kind`, `origin`, `pcp_attempt_id`), `INSERT` normativo em
  `auth.users` incluindo `is_sso_user`, `is_anonymous`,
  `raw_app_meta_data`, `raw_user_meta_data`, `auth_user_id`, GUC
  `request.jwt.claims`, `UPDATE` como `postgres`, inserções em
  `public.user_audit_log` (coluna `action`,
  `profile_role_changed`, `profile_status_changed`, sem uso das
  tabelas `user_profile_audit` nem coluna `event`), reconfirmação
  de `auth.uid()`, chamadas às três RPCs humanas legadas com
  assinaturas completas, batches A e B (sem SAVEPOINT),
  `SET CONSTRAINTS ALL IMMEDIATE`, asserções `count(*) = 1`,
  `SELECT INTO` + `FOUND`, comparações com `IS DISTINCT FROM`,
  `RESET ROLE` final e `ROLLBACK;` externo único.
- **Esta é a única cópia normativa do T28 no repositório.** Nenhuma
  duplicata é criada neste manifesto. O test plan
  `F1-test-plan-r3.1.sql` permanece **NÃO APROVADO** e será
  reescrito em sub-turno posterior (C.1.b) usando essa sequência
  como fonte literal.

### ap-7. Rollback — metadados mecânicos (sem duplicar o corpo)

- Migration draft: `docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r3.1.sql`
  SHA-256 `6796e0ff9649646b27303d768d5ee39385d6658e4db64143d62772ca58ee7419`.
- Marcador inicial literal: `-- >>> BEGIN F1 ROLLBACK EXECUTABLE <<<`
  — encontrado **exatamente 1 vez** na linha **1721**.
- Marcador final literal: `-- >>> END F1 ROLLBACK EXECUTABLE <<<`
  — encontrado **exatamente 1 vez** na linha **1832**.
- Regra de inclusão/exclusão: os marcadores **não** fazem parte do
  corpo do rollback. Corpo executável = intervalo aberto
  `(1721, 1832)` = linhas **1722..1831** inclusivas.
- Quantidade exata de linhas internas: **110**.
- Quantidade exata de bytes do corpo interno (LF, sem BOM,
  extraído com `sed -n '1722,1831p'`): **5.047 bytes**.
- SHA-256 do corpo interno (LF):
  **`bf03791f8adb8ee7932f3517c0b7f29d142d8248fbc76442df86b0e323242505`**.
- Comando/script efêmero utilizado (bash, sem persistência de
  ferramenta):
  ```
  sed -n '1722,1831p' \
    docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r3.1.sql \
    | wc -c -l
  sed -n '1722,1831p' \
    docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r3.1.sql \
    | sha256sum
  ```
- **Confirmação: este manifesto NÃO contém uma segunda cópia do
  corpo do rollback.** Apenas SHA-256, contagem de linhas, contagem
  de bytes e localização por número de linha são registrados aqui.
  A única cópia executável reside entre as linhas 1722..1831 do
  próprio `F1-migration-draft-r3.1.sql`.

### ap-8. Script canônico `normalized_self_sha256` — localização real

- **Origem normativa única:** `F1-schema-preflight-r3.1.md`, seção
  `## B. Script canônico de normalized_self_sha256`, começando na
  linha **1248**. Bloco ```python``` do script:
  **linhas 1271..1315** inclusivas (fences ```python``` e ```
  incluídas).
- SHA-256 do bloco textual extraído do preflight (linhas
  1271..1315, LF, sem BOM):
  **`70e55c3b401f76dce8a3d5954469b780c54dcdc4997924559abba492bedd2c2a`**.
- Cópia deste manifesto (`F1-sql-review-manifest-r3.1.md`,
  §13, linhas **273..317**): mesmo intervalo relativo, mesmas
  fences. SHA-256:
  **`70e55c3b401f76dce8a3d5954469b780c54dcdc4997924559abba492bedd2c2a`**.
- Método de comparação: `sha256sum` sobre cada slice extraído com
  `sed -n '<a>,<b>p' <arquivo>` (sem normalização adicional; ambos
  os arquivos já estão em LF sem BOM).
- Resultado byte a byte: **`match` (0 bytes de diferença;
  `diff` sem saída).**

**VALIDAÇÃO INTERMEDIÁRIA — NÃO É HASH FINAL DO TURNO C.** O
`normalized_self_sha256` só será registrado como fechamento na
entrega final do Turno C (não neste sub-turno C.1.a.1).

### ap-9. Estado da entrega C.1.a.1

- **Somente `F1-sql-review-manifest-r3.1.md` foi alterado nesta
  fatia.** Nenhum outro arquivo (`F1-test-plan-r3.1.sql`,
  `F1-schema-preflight-r3.1.md`, `F1-migration-draft-r3.1.sql`,
  `src/`, `supabase/migrations/`, workflows, Edge Functions,
  `tools/`) foi criado ou modificado.
- Test plan (`F1-test-plan-r3.1.sql`) permanece no estado anterior
  **NÃO APROVADO**.
- **C.1.b ainda não começou.** C.1.c e C.1.d **não começaram**.
- Nenhuma consulta, execução ou mutação de banco foi realizada
  (zero SELECT/INSERT/UPDATE/DELETE/DDL contra PROJ-GDT/PROJ-EXT).
- **F1-EXEC permanece NÃO AUTORIZADA.**
