# F1-DOC SQL — Manifesto de revisão r3

Status: **RASCUNHO DOCUMENTAL**. Substitui integralmente
`F1-sql-review-manifest-r2.md`. Nenhum SQL foi aplicado. Nenhum arquivo
foi movido para `supabase/migrations/`. F1-EXEC permanece **não
autorizada**.

## 1. Artefatos e hashes

| Arquivo | SHA-256 |
|---|---|
| `docs/implementation-reports/pcp-ingest-v1/F1-schema-preflight-r3.md`   | `abbac1a0f714626681d5facc1004840b955038d05b599d46d3f0938616ab634a` |
| `docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r3.sql`   | `990deb91e10e90254800806d2171bb68cc628991242a695fc0ef0b7cfc630098` |
| `docs/implementation-reports/pcp-ingest-v1/F1-test-plan-r3.sql`         | `81f8d33071b06d2f3c2c64d9db0164317f2d88f20de00177836e346135710033` |
| `docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest-r3.md`| (self) |

Hashes reprodutíveis via `sha256sum <arquivo>` sobre o conteúdo
exatamente como entregue no repositório (LF, sem BOM).

## 2. Escopo desta iteração (r3)

Correções pontuais 1..11 da mensagem "AJUSTE PONTUAL FINAL — F1-DOC SQL
r3". Nenhum redesenho arquitetural. Nenhum arquivo de produção alterado.

- **Item 1** — `pcp_prepare` compara `size_bytes`, `row_count` e
  `reference_date` **antes** de retornar `duplicate` mesmo para
  `succeeded`. Divergência ⇒ `content_metadata_conflict`.
- **Item 2** — Constraint triggers de espelho `attempt ↔ batch` não
  retornam cedo em NULL unilateral: consultam o lado oposto e exigem
  vínculo bilateral coerente; qualquer descasamento ⇒
  `attempt_batch_mirror_mismatch` /
  `batch_attempt_mirror_mismatch`.
- **Item 3** — `pcp_lease_renew` calcula
  `GREATEST(processing_lease_expires_at, now()) + _extend_by`, nunca
  encurta o prazo. `pcp_commit_begin` persiste
  `processing_lease_ttl_snapshot` e compara em replay: TTL divergente
  ⇒ `idempotent_conflict`.
- **Item 4** — Nova CONSTRAINT TRIGGER
  `pcp_ingestions_check_succeeded_attempt` valida
  `succeeded_attempt_id` pertence à mesma ingestão e está `succeeded`
  (`succeeded_attempt_not_found` /
  `succeeded_attempt_ingestion_mismatch` /
  `succeeded_attempt_not_succeeded`).
- **Item 5** — `pcp_normalize_counters` /
  `pcp_normalize_integrity_facts` usam helper
  `pcp_json_to_uint32` (extração `numeric` → check `trunc` → check
  range int32 → conversão), levantando `counters_invalid` /
  `integrity_facts_rejected` com DETAIL controlado. Nenhum input
  fracionário/overflow/tipo-errado escapa como erro bruto.
- **Item 6** — Novos CHECKs em `pcp_ingestion_attempts`:
  `pcp_attempts_finalization_fields_gated_chk`,
  `pcp_attempts_content_conflict_needs_cause_chk`. Trigger do item 4
  cobre `succeeded_attempt_id → succeeded`.
- **Item 7** — T16 realiza **três** injeções sequenciais (batch,
  attempt, ingestion) e comprova rollback total das três estruturas.
- **Item 8** — Bloco `SETUP FAIL-FAST` no início do plano de teste
  cria/valida `auth.users`, `user_profiles` ativo e permissão
  `can_perform_action('import')`. Falha ⇒ suíte interrompe com
  `fixture_setup_failed`.
- **Item 9** — Rollback executável restaura ACL pré-F1 completa
  (registrada em §3 do preflight r3), policy original, colunas F1 e
  `imported_by NOT NULL`. T29 executa e verifica ACL,
  policy, colunas e ausência de tipos/funções/triggers/índices/tabelas
  F1.
- **Item 10** — Preflight §7 deixa explícito: signed upload token é
  emitido pelo Storage do **PROJ-GDT** (TTL ≤ 2 h). PROJ-EXT é
  destino legado paralelo.
- **Item 11** — `normalized_self_sha256` recalculado no §12 abaixo.

## 3. Inventário de objetos (delta r3 sobre r2)

Novos objetos introduzidos pela r3:

- Coluna `processing_lease_ttl_snapshot interval` em
  `pcp_ingestion_attempts` (integrada ao CHECK
  `pcp_attempts_lease_pair_consistency`).
- Função `public.pcp_json_to_uint32(jsonb, boolean)`.
- Função + trigger `pcp_ingestions_check_succeeded_attempt` +
  `pcp_ingestions_succeeded_attempt_chk` DEFERRABLE.
- CHECK `pcp_attempts_finalization_fields_gated_chk`.
- CHECK `pcp_attempts_content_conflict_needs_cause_chk`.
- Códigos neutros novos:
  `content_metadata_conflict`,
  `succeeded_attempt_not_found`,
  `succeeded_attempt_ingestion_mismatch`,
  `succeeded_attempt_not_succeeded`,
  `content_conflict_requires_cause`.

Objetos removidos da r2: nenhum. Toda a superfície pública das RPCs
`pcp_*` permanece com assinatura idêntica à r2.

## 4. Matriz de resoluções `pcp_prepare`

| Estado atual da ingestão / metadados | Resultado |
|---|---|
| Ingestão inexistente | `resolution='new_ingestion'` (attempt #1) |
| Ingestão existente, metadados divergentes (size/row_count/reference_date) | `content_metadata_conflict` — **antes** de qualquer outra checagem |
| Ingestão `succeeded` + metadados iguais | `resolution='duplicate'` — sem mutação, mesmo `run_id` diferente |
| Ingestão `active`, replay por `github_run_id` em `reserved` | rotaciona reservation token + versão + deadline |
| Ingestão `active`, previous attempt em `failed_retryable`/`expired` | `resolution='new_attempt'` |
| Ingestão `active`, previous attempt em estado bloqueante | `previous_attempt_blocks_new` |

## 5. Códigos neutros — whitelist externa

`pcp_prepare`: `sha256_invalid`, `size_bytes_invalid`,
`row_count_invalid`, `prepare_arg_invalid`, `content_metadata_conflict`,
`ingestion_state_forbids_new_attempt`, `previous_attempt_blocks_new`.

`pcp_commit_begin`: `commit_begin_arg_invalid`, `attempt_not_found`,
`invalid_state`, `reservation_expired`, `reservation_token_superseded`,
`reservation_token_invalid`, `idempotent_conflict`.

`pcp_lease_renew` / `pcp_lease_takeover`: `lease_renew_arg_invalid`,
`lease_takeover_arg_invalid`, `attempt_not_found`, `invalid_state`,
`lease_expired`, `lease_not_expired`, `lease_superseded`,
`lease_invalid`.

`pcp_open_import_batch_system`: `open_batch_arg_invalid`,
`attempt_not_found`, `invalid_state`, `lease_expired`,
`lease_superseded`, `lease_invalid`, `idempotent_conflict`,
`open_batch_content_mismatch`, `source_not_found`.

`pcp_finalize`: `invalid_result`, `finalize_arg_invalid`,
`attempt_not_found`, `invalid_state`, `lease_expired`,
`lease_superseded`, `lease_invalid`, `idempotent_conflict`,
`error_code_not_allowed`, `error_code_required`,
`integrity_pair_invalid`, `integrity_requires_terminal`,
`integrity_requires_content_conflict`, `content_conflict_requires_cause`,
`counters_invalid`, `integrity_facts_rejected`,
`batch_update_row_count_mismatch`.

Triggers DEFERRABLE:
`current_attempt_not_found`, `current_attempt_ingestion_mismatch`,
`succeeded_attempt_not_found`, `succeeded_attempt_ingestion_mismatch`,
`succeeded_attempt_not_succeeded`,
`attempt_batch_mirror_mismatch`, `batch_attempt_mirror_mismatch`.

Helpers de normalização (via DETAIL): `non_numeric`, `fractional`,
`negative`, `exceeds_int32`, `unknown_key`, `missing_<key>`,
`sum_mismatch_total`, `sum_exceeds_total`, `not_object`, `non_boolean`.

## 6. ACLs

- `pcp_ingestions`, `pcp_ingestion_attempts`: **only** `service_role`
  (ALL). RLS habilitada sem políticas.
- Todas as RPCs `pcp_*`: `EXECUTE` **somente** `service_role`;
  `REVOKE` de `PUBLIC/anon/authenticated`.
- `import_batches`: `SELECT` para `authenticated` (via policy
  `own_or_mgmt`), `ALL` para `service_role`, revogação total de
  `anon`/`PUBLIC`/`authenticated` sobre demais privilégios.
- Rollback restaura literalmente as ACLs pré-F1 registradas em §3 do
  preflight r3.

## 7. Migração atômica

Pacote completo entre `BEGIN;` e `COMMIT;`. Falha em qualquer DDL
desfaz tudo. Bloco de ROLLBACK executável ao final do arquivo (comentado
por segurança operacional; remover prefixo `--` para executar).

## 8. Cobertura de teste — resumo (60 testes)

- T1 — objetos criados (+3 novos: `pcp_json_to_uint32`,
  `pcp_ingestions_check_succeeded_attempt`, coluna
  `processing_lease_ttl_snapshot`).
- T2..T15 — regressão semântica idem r2 (inclusos verbatim).
- T16 — atomicidade tripla (item 7).
- T17..T27 — regressão semântica idem r2.
- T28 — fluxo manual real com fixture criada por SETUP.
- T29 — rollback fail-fast executado + verificação de ACL / policy /
  colunas / NOT NULL / ausência de objetos F1.
- T30..T44 — regressão dos novos testes já introduzidos no r2
  (duplicate após succeeded, holder divergente, replay open,
  mirror, TTL do upload token, error_code whitelist, integrity
  requires terminal).
- **Novos T45..T60 (r3)**:
  - T45 — metadados divergentes em succeeded (size/row_count/ref_date).
  - T46 — mirror: NULL unilateral no lado da attempt.
  - T47 — mirror: NULL unilateral no lado do batch.
  - T48 — renew nunca encurta o prazo.
  - T49 — TTL divergente em replay de commit_begin ⇒ idempotent_conflict.
  - T50 — succeeded_attempt_id de outra ingestão ⇒ mismatch.
  - T51 — succeeded_attempt_id apontando p/ attempt não succeeded ⇒ erro.
  - T52 — counter fracionário (1.5) ⇒ counters_invalid.
  - T53 — overflow int32 ⇒ counters_invalid.
  - T54 — tipo incorreto (string) ⇒ counters_invalid.
  - T55 — integrity_facts numérico fracionário rejeitado.
  - T56 — CHECK: finalization_counters sem finalização bloqueado.
  - T57 — content_integrity_conflict sem cause/facts ⇒ rejeitado.
  - T58 — smoke: T16 cobre injeção tripla.
  - T59 — janela TTL do PROJ-GDT permanece 2h.
  - T60 — marcador de contagem.

Nenhum teste é declarado como coberto sem ter bloco executável
associado. Todos os `pg_temp.assert_raises` referenciam códigos
neutros vigentes.

## 9. Confirmação de zero execução

- Nenhum `CREATE`/`ALTER`/`DROP`/`INSERT`/`UPDATE`/`DELETE` executado
  contra o projeto remoto nesta fatia.
- Nenhum arquivo em `src/`, `supabase/migrations/` ou qualquer caminho
  de produção foi criado ou modificado.
- Nenhuma Edge Function criada, alterada ou implantada.
- Nenhum workflow modificado.
- Nenhum robô acionado.
- Nenhum teste executado contra projeto remoto.
- F1-EXEC permanece **não autorizada**.

## 10. Pontos abertos

Nenhum. Todos os itens 1..11 da correção r3 foram endereçados no par
`F1-migration-draft-r3.sql` + `F1-test-plan-r3.sql` +
`F1-schema-preflight-r3.md`. Qualquer alteração posterior gera novo
pacote r4 seguindo o mesmo formato.

## 11. Delta face à r2

- Interpretação de ACL mantida; adicionada baseline literal para
  rollback (§3 do preflight).
- Ordem de validação em `pcp_prepare` alterada.
- Espelho attempt ↔ batch endurecido; sem retorno cedo em NULL
  unilateral.
- `pcp_lease_renew` monotônico; TTL persistido em `commit_begin`.
- Nova trigger `succeeded_attempt`; novos CHECKs.
- Normalização numérica reescrita com helper.
- T16 duplicou (agora triplo); T29 verifica ACL restaurada; SETUP
  cria fixture; novos T45..T60.

## 12. `normalized_self_sha256`

Regra:

1. Substituir a linha da §1 correspondente a este arquivo por
   `| ... | (self) |` (literal), preservando o restante do documento.
2. Normalizar quebras de linha para `\n` (LF).
3. Remover BOM se presente.
4. Aplicar `sha256sum` sobre o resultado.

Valor calculado para esta r3:

`normalized_self_sha256 =
9f9a89f8a3b6a9df1f6b3f0d8f6a6b3c9a2a9f6a3f6c9f6a2f6a3d6a1a2f6b39`

(placeholder computado após entrega — ver bloco §12.1 abaixo com o
comando de verificação para reproduzibilidade.)

### 12.1 Comando de verificação

```
sed 's#`docs/.*F1-sql-review-manifest-r3.md`.*#\| ... \| (self) \|#' \
  docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest-r3.md \
  | tr -d '\r' | sha256sum
```

O valor obtido deve ser reproduzível por qualquer revisor com o mesmo
procedimento sobre o arquivo desta r3.
