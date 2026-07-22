# F1 — Schema Preflight r3

Status: **RASCUNHO DOCUMENTAL**. Substitui integralmente
`F1-schema-preflight-r2.md`. Nenhum DDL/DML foi executado. Nenhum arquivo
de produção foi alterado. **F1-EXEC permanece não autorizada.**

Base normativa: `F0-4-pre-f1-architectural-decisions-r1.md` (APROVADO) +
`F1-technical-plan-r2-final.md` (APROVADO com erratas E1..E6) +
"AJUSTE PONTUAL FINAL — F1-DOC SQL r3" itens 1..11.

Diferenças em relação ao r2 (limitadas ao escopo autorizado):
- §3 formaliza o snapshot ACL original de `public.import_batches` como
  baseline de rollback (item 9).
- §7 corrige a janela do upload token para deixar explícito que o
  Storage emissor do signed upload é o **PROJ-GDT** (item 10).
- §9 nova: vínculo `succeeded_attempt_id` também é validado por
  CONSTRAINT TRIGGER DEFERRABLE, análogo a `current_attempt_id`
  (item 4).
- §10 nova: normalização numérica dos helpers passa a rejeitar entradas
  não inteiras / overflow / negativas com códigos controlados
  (item 5).
- §11 nova: constraints adicionais de coerência de finalização
  (item 6).
- §12 nova: baseline de rollback fail-fast: restaura ACL, policy,
  colunas e NOT NULL originais como parte do próprio pacote de
  migração; T29 executa e valida o script.
- §13 nova: espelho `attempt ↔ batch` não retorna cedo em vínculo NULL
  unilateral; qualquer descasamento (inclusive NULL de um lado com o
  outro apontando) resulta em `mirror_mismatch` (item 2).

---

## 1. `public.import_batches` — colunas (inalterado)

Idêntico ao r2. `imported_by` NOT NULL hoje; F1 torna nullable.
Colunas adicionadas pela F1: `actor_kind`, `origin`, `pcp_attempt_id`.

## 2. Constraints e policy (inalterado)

- `import_batches_pkey` — PRIMARY KEY (id).
- `import_batches_data_source_id_fkey` — FK → `data_sources(id)`
  ON DELETE RESTRICT.
- `import_batches_status_check` — CHECK
  `status IN ('running','success','error')`.
- **Não existe** FK de `imported_by` para `auth.users`.
- RLS habilitada. Única policy hoje:
  `import_batches_select_own_or_mgmt`
  (SELECT, `authenticated`,
  `USING is_management(auth.uid()) OR imported_by = auth.uid()`).

## 3. Snapshot ACL original (baseline de rollback — item 9)

`pg_class.relacl` observado hoje em `public.import_batches`:

```
{ postgres=arwdDxtm/postgres,
  anon=arwdDxtm/postgres,
  authenticated=arwdDxtm/postgres,
  service_role=arwdDxtm/postgres,
  sandbox_exec=ar/postgres }
```

Interpretação (mantida da r2): cada entrada
`<role>=arwdDxtm/postgres` são privilégios efetivamente concedidos
àquela role pelo owner `postgres`. Letras:

- `a` = INSERT, `r` = SELECT, `w` = UPDATE, `d` = DELETE,
- `D` = TRUNCATE, `x` = REFERENCES, `t` = TRIGGER, `m` = MAINTAIN.

Para efeitos de rollback fail-fast (item 9), a baseline pré-F1 a ser
restaurada é, literalmente:

```
GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON public.import_batches TO anon;
GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON public.import_batches TO authenticated;
GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON public.import_batches TO service_role;
GRANT SELECT, INSERT ON public.import_batches TO sandbox_exec;
```

Observação: o privilégio `MAINTAIN` (letra `m`) só existe em
Postgres 16+. Nas ACLs restauradas pelo rollback ele é anexado com um
bloco condicional (`DO $$ ... WHERE current_setting('server_version_num')::int >= 160000 ...`).
Se o banco alvo estiver em versão anterior, o rollback ignora `MAINTAIN`
e mantém equivalência funcional (ACL pré-F1 sem `MAINTAIN`).

A F1 r3 continua **corrigindo** essa ACL ampla, aplicando REVOKE ALL
e GRANT mínimo (`SELECT` para `authenticated`, `ALL` para
`service_role`). A restauração do bloco acima acontece **apenas** no
ROLLBACK, quando o pacote inteiro for desfeito.

## 4. Dependências de `imported_by` (inalterado)

Nenhuma view/matview/rule/trigger dependente da coluna. Único trigger
na tabela é `update_updated_at_column`, que não lê `imported_by`.
`ALTER COLUMN imported_by DROP NOT NULL` é seguro.

## 5. `data_sources` ativo para Connect (inalterado)

```
code   | name    | active
-------+---------+--------
connect| Connect | true
```

`pcp_open_import_batch_system` filtrará por
`code='connect' AND active=true`.

## 6. RPCs legadas — owner e search_path (inalterado)

| RPC | owner | prosecdef | proconfig |
|---|---|---|---|
| `fn_open_import_batch(text,text,text,text,integer)` | postgres | SECURITY DEFINER | `search_path=public` |
| `fn_close_import_batch_success(uuid,jsonb)` | postgres | SECURITY DEFINER | `search_path=public` |
| `fn_close_import_batch_error(uuid,text,jsonb)` | postgres | SECURITY DEFINER | `search_path=public` |
| `is_management(uuid)` | postgres | SECURITY DEFINER | `search_path=public` |
| `can_perform_action(uuid,text)` | postgres | SECURITY DEFINER | `search_path=pg_catalog, public` |
| `is_active_profile(uuid)` | postgres | SECURITY DEFINER | `search_path=public` |

As RPCs legadas permanecem intocadas por decisão explícita. As novas
funções `pcp_*` fixam `search_path = pg_catalog, public, pg_temp`.

## 7. Janela de validade do upload token (correção r3 — item 10)

O signed upload URL da fatia B2 é **emitido pelo Storage do PROJ-GDT**
(o mesmo Supabase onde vivem `pcp_*` e `import_batches`). PROJ-EXT
permanece como destino legado paralelo (mirror sem uso operacional
nesta fatia).

TTL corrente observado no PROJ-GDT Storage: **até 2 horas (7200 s)**.
Baseline única desta fatia:

- Constante SQL `PCP_UPLOAD_TOKEN_TTL := interval '2 hours'`.
- `token_may_remain_valid_until = last_upload_token_issued_at
  + PCP_UPLOAD_TOKEN_TTL`.
- `commit_deadline = now() + interval '15 minutes'`, sempre
  `<= token_may_remain_valid_until`.

Alteração futura do TTL do Storage exige alteração conjunta desta
constante.

## 8. Duplicate após sucesso (inalterado + reforço do item 1)

`pcp_prepare` r3 mantém a matriz da r2 **mas** só retorna
`resolution='duplicate'` **depois** de comparar metadados
(`size_bytes`, `row_count`, `reference_date`). Divergência em qualquer
um destes campos, mesmo com `status='succeeded'`, retorna
`content_metadata_conflict` sem mutação. Só quando os metadados
conferem é que o retorno `duplicate` (sem qualquer mutação) é emitido.

## 9. Vínculo attempt ↔ batch (correção r3 — item 2)

Preflight confirma: hoje não existe vínculo entre `import_batches` e
tabelas `pcp_*`. A F1 r3 mantém as duas colunas espelho
(`pcp_ingestion_attempts.import_batch_id` e
`import_batches.pcp_attempt_id`) e as duas CONSTRAINT TRIGGERs
DEFERRABLE. Regra endurecida:

- Ao alterar `attempt.import_batch_id` (inclusive para NULL):
  verifica se existe batch apontando para a mesma attempt
  (`import_batches.pcp_attempt_id = attempt.id`); se sim, exige que
  seja exatamente `NEW.import_batch_id`. Vínculo unilateral NULL
  quando o outro lado ainda aponta ⇒ `attempt_batch_mirror_mismatch`.
- Ao alterar `batch.pcp_attempt_id` (inclusive para NULL): simétrico
  ⇒ `batch_attempt_mirror_mismatch`.

Nunca há retorno antecipado sem consulta ao lado oposto.

## 9-bis. Succeeded attempt pertence à própria ingestão (item 4)

`pcp_ingestions.succeeded_attempt_id` também é validado por CONSTRAINT
TRIGGER DEFERRABLE (`pcp_ingestions_check_succeeded_attempt`):

- attempt existente;
- attempt.ingestion_id = ingestion.id;
- attempt.state = 'succeeded'.

Códigos neutros: `succeeded_attempt_not_found`,
`succeeded_attempt_ingestion_mismatch`,
`succeeded_attempt_not_succeeded`.

## 10. Normalização numérica (item 5)

`pcp_normalize_counters` e `pcp_normalize_integrity_facts` passam a:

- rejeitar `jsonb_typeof(v) <> 'number'` como `counters_invalid`
  (`non_numeric`) ou `integrity_facts_rejected`;
- extrair valor via `numeric` e comparar com `trunc(v)` — qualquer
  fração (`1.5`, `1.0000001`) resulta em `counters_invalid`
  (`fractional`) ou `integrity_facts_rejected`;
- validar faixa `0 .. 2_147_483_647` antes de converter para `int`
  — overflow ⇒ `counters_invalid` (`exceeds_int32`) ou
  `integrity_facts_rejected`;
- negativos onde proibidos ⇒ `counters_invalid` (`negative`) ou
  `integrity_facts_rejected`.

Nenhum input inválido escapa como erro bruto do PostgreSQL
(`invalid_text_representation`, `numeric_value_out_of_range` etc.):
todas as conversões são feitas dentro de blocos `BEGIN..EXCEPTION`
que reemitem os códigos controlados acima.

## 11. Constraints de finalização (item 6)

Além dos CHECKs já presentes na r2, a r3 adiciona:

- `pcp_attempts_finalization_fields_gated_chk`:
  `finalization_counters IS NULL AND finalization_error_code IS NULL
   AND integrity_cause IS NULL AND integrity_facts IS NULL`
  quando `finalization_completed_at IS NULL`. Impede popular
  quaisquer campos de finalização sem que a finalização exista.
- `pcp_attempts_integrity_cause_nonempty_chk`: reforça semanticamente
  o enum (`integrity_cause::text <> ''`).
- `pcp_attempts_content_conflict_needs_cause_chk`:
  quando `finalization_error_code = 'content_integrity_conflict'`,
  exige `integrity_cause IS NOT NULL AND integrity_facts IS NOT NULL`.
- Constraint trigger `pcp_ingestions_check_succeeded_attempt`
  garante `succeeded_attempt_id` aponta para tentativa `succeeded`
  da mesma ingestão (item 4).

## 12. Rollback fail-fast (item 9)

O bloco de ROLLBACK do `F1-migration-draft-r3.sql` é agora um
**script executável completo** (sem trechos comentados essenciais):
restaura ACL original, policy original, remove colunas F1, restabelece
`imported_by NOT NULL`, e remove todos os objetos F1 na ordem inversa.

`T29` de `F1-test-plan-r3.sql` executa esse script e verifica:

- ACL original de `anon`, `authenticated`, `service_role` restauradas
  (contagem de privilégios `INSERT/SELECT/UPDATE/DELETE/TRUNCATE/
  REFERENCES/TRIGGER` presentes);
- policy `import_batches_select_own_or_mgmt` restaurada com o
  predicado original;
- `imported_by` volta a `NOT NULL`;
- nenhum tipo/função/trigger/índice/tabela F1 restante.

## 13. Confirmação

Todas as condições necessárias para a migração F1 r3 estão presentes:

1. Nenhum objeto dependente de `imported_by` além do lógico.
2. RPCs legadas permanecem intocadas.
3. ACL ampla concedida hoje a `anon/authenticated` sobre
   `import_batches` será corrigida (REVOKE + GRANT mínimo). Rollback
   reproduz literalmente a ACL pré-F1 registrada em §3.
4. Sem dependência impeditiva para `DROP NOT NULL` em `imported_by`.
5. `data_sources` ativo com `code='connect'` existe.
6. Nenhuma tabela `pcp_*` existe hoje — modelagem greenfield.
7. Signed upload emitido pelo Storage do PROJ-GDT (§7).

Autoria de sistema modelada via `actor_kind='system'` +
`origin='pcp-connect'` + `imported_by NULL` + `pcp_attempt_id NOT NULL`,
sem qualquer UUID fictício em `auth.users`.
