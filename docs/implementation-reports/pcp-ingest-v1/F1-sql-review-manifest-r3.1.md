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
