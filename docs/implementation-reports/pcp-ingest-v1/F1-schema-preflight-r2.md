# F1 — Schema Preflight r2 (correção de interpretação de ACL)

Status: **RASCUNHO DOCUMENTAL**. Substitui integralmente
`F1-schema-preflight-r1.md`. Nenhum DDL/DML foi executado. Nenhum arquivo
de produção foi alterado. **F1-EXEC permanece não autorizada.**

Base normativa: `F0-4-pre-f1-architectural-decisions-r1.md` (APROVADO) +
`F1-technical-plan-r2-final.md` (APROVADO com erratas E1..E6) + a mensagem
"CORREÇÃO FINAL F1-DOC SQL — PACOTE r2".

---

## 1. `public.import_batches` — colunas (inalterado, replicado para autossuficiência)

| coluna | tipo | nulo | default |
|---|---|---|---|
| id | uuid | NO | gen_random_uuid() |
| data_source_id | uuid | NO | — |
| layout_version | text | YES | — |
| file_name | text | YES | — |
| file_hash | text | YES | — |
| imported_by | uuid | **NO** | — |
| started_at | timestamptz | NO | now() |
| finished_at | timestamptz | YES | — |
| status | text | NO | 'running' |
| total_rows | integer | NO | 0 |
| imported_rows | integer | NO | 0 |
| duplicates_ignored | integer | NO | 0 |
| invalid_cod_discarded | integer | NO | 0 |
| invalid_rows_discarded | integer | NO | 0 |
| technicians_created | integer | NO | 0 |
| warnings | jsonb | NO | '[]'::jsonb |
| error_message | text | YES | — |
| duration_ms | integer | YES | — |
| created_at | timestamptz | NO | now() |
| updated_at | timestamptz | NO | now() |

Não existem colunas `actor_kind`, `origin` ou `pcp_attempt_id`. A F1
adicionará essas três colunas e tornará `imported_by` nullable.

## 2. Constraints e policy (inalterado)

- `import_batches_pkey` — PRIMARY KEY (id).
- `import_batches_data_source_id_fkey` — FK → `data_sources(id)` ON DELETE RESTRICT.
- `import_batches_status_check` — CHECK `status IN ('running','success','error')`.
- **Não existe** FK de `imported_by` para `auth.users` nem para `user_profiles`.
- RLS habilitada. Única policy: `import_batches_select_own_or_mgmt`
  (SELECT, `authenticated`, `USING is_management(auth.uid()) OR imported_by = auth.uid()`).

## 3. Privilégios efetivos — INTERPRETAÇÃO CORRIGIDA (item 8 da r2)

O snapshot observado de `pg_class.relacl` em `public.import_batches`
continua sendo:

```
{ postgres=arwdDxtm/postgres,
  anon=arwdDxtm/postgres,
  authenticated=arwdDxtm/postgres,
  service_role=arwdDxtm/postgres,
  sandbox_exec=ar/postgres }
```

**Correção r2:** cada entrada `<role>=arwdDxtm/postgres` de `relacl`
representa **privilégios EFETIVAMENTE CONCEDIDOS àquela role pelo owner
`postgres`** — não são "privilégios herdados do owner". A r1 descreveu
o padrão como "herança"; isso está errado. `anon` e `authenticated`
possuem hoje, no snapshot, os privilégios reais:

- `a` = INSERT
- `r` = SELECT
- `w` = UPDATE
- `d` = DELETE
- `D` = TRUNCATE
- `x` = REFERENCES
- `t` = TRIGGER
- `m` = MAINTAIN (Postgres 16)

O único freio ativo hoje contra escrita direta por `anon`/`authenticated`
via PostgREST é a RLS **sem policies de INSERT/UPDATE/DELETE**. A ACL
por si só permitiria escrita se qualquer policy permissiva fosse
adicionada por engano.

**Consequência para a F1:** a migração r2 fixa uma ACL mínima explícita
sobre `import_batches`:

```
REVOKE ALL ON public.import_batches FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.import_batches TO authenticated;
GRANT ALL    ON public.import_batches TO service_role;
```

A policy SELECT `import_batches_select_own_or_mgmt` é preservada e
continua sendo o único caminho de leitura para `authenticated`. As três
RPCs manuais (`fn_open_import_batch`, `fn_close_import_batch_success`,
`fn_close_import_batch_error`) permanecem integralmente intocadas: elas
continuam realizando as mutações via SECURITY DEFINER e não dependem
dos privilégios diretos de `authenticated` sobre a tabela.

`sandbox_exec` mantém `ar` (SELECT + INSERT) — o role é do ambiente
Supabase e não é objeto desta fatia. A F1 não altera privilégios de
`sandbox_exec`.

`information_schema.table_privileges` retornar vazio para `anon`
/`authenticated` é uma limitação de visibilidade do próprio catálogo
(filtro por role atual); o dado autoritativo é o `pg_class.relacl`.

## 4. Dependências de `imported_by` (inalterado)

Consulta de `pg_depend` + `pg_rewrite` cruzando `attrelid/attnum` de
`import_batches.imported_by`:

- Nenhuma view em qualquer schema visível referencia a coluna.
- Nenhuma matview.
- Nenhuma rule ativa.
- Único trigger na tabela: `updated_at` genérico
  (`update_updated_at_column`), que não lê `imported_by`.

Tornar `imported_by` nullable **não quebra nenhum objeto dependente**.
O único acoplamento remanescente é lógico, dentro das três RPCs legadas
e da policy SELECT — todos previamente auditados.

## 5. `data_sources` ativo para Connect (inalterado)

```
code   | name    | active
-------+---------+--------
connect| Connect | true
```

`pcp_open_import_batch_system` filtrará por `code='connect' AND active=true`.

## 6. RPCs legadas — owner e search_path (inalterado)

| RPC | owner | prosecdef | proconfig |
|---|---|---|---|
| `fn_open_import_batch(text,text,text,text,integer)` | postgres | SECURITY DEFINER | `search_path=public` |
| `fn_close_import_batch_success(uuid,jsonb)` | postgres | SECURITY DEFINER | `search_path=public` |
| `fn_close_import_batch_error(uuid,text,jsonb)` | postgres | SECURITY DEFINER | `search_path=public` |
| `is_management(uuid)` | postgres | SECURITY DEFINER | `search_path=public` |
| `can_perform_action(uuid,text)` | postgres | SECURITY DEFINER | `search_path=pg_catalog, public` |
| `is_active_profile(uuid)` | postgres | SECURITY DEFINER | `search_path=public` |

As RPCs legadas permanecem intocadas por decisão explícita do plano r2.
A F1 fixa `search_path = pg_catalog, public, pg_temp` em **todas** as
novas funções `pcp_*`.

## 7. Janela de validade do upload token (item 2 da r2)

O upload token emitido por `storage.sign_upload_url` do PROJ-EXT possui,
na configuração corrente, TTL de **até 2 horas** (7200 s). A r1 registrava
`token_may_remain_valid_until = now() + 30 minutes`, valor **inferior**
ao TTL real e portanto incorreto: o token poderia continuar válido no
Storage mesmo após a coluna indicar que já expirara.

A F1 r2 adota a baseline única e documentada:

- Constante SQL `PCP_UPLOAD_TOKEN_TTL := interval '2 hours'`.
- `token_may_remain_valid_until = last_upload_token_issued_at + PCP_UPLOAD_TOKEN_TTL`.
- `commit_deadline` (janela para o cliente executar upload + `commit_begin`)
  permanece em `now() + interval '15 minutes'`, sempre `<= token_may_remain_valid_until`.

A constante é única, declarada em bloco próprio na migration
(`§0. Convenções`), e nunca inferior ao TTL real emitido pelo Storage.
Alteração futura do TTL exige alteração conjunta desta constante.

## 8. Duplicate após sucesso (item 1 da r2)

Snapshot atual não possui nenhuma ingestão `succeeded` (não há tabelas
`pcp_*` ainda). O comportamento auditado apenas define a matriz esperada
para a nova RPC `pcp_prepare` em r2:

- `pcp_ingestions.status = 'succeeded'` → `pcp_prepare` retorna
  `resolution='duplicate'` sem qualquer mutação (nem tentativa nova, nem
  rotação de reservation token, nem alteração de `current_attempt_id`,
  nem criação de lote). O retorno inclui `ingestion_id` e o
  `succeeded_attempt_id` (attempt que efetivou o sucesso). Vale para
  `github_run_id` igual **ou diferente** do sucesso anterior.

## 9. Vínculo attempt ↔ batch (item 5 da r2)

Preflight confirma: hoje **não existe** vínculo entre `import_batches` e
qualquer tabela `pcp_*`. A F1 r2 introduz duas colunas espelho
(`pcp_ingestion_attempts.import_batch_id` e
`import_batches.pcp_attempt_id`), duas UNIQUE parciais e — em cima
delas — **duas CONSTRAINT TRIGGERs DEFERRABLE** que exigem, ao fim de
cada transação:

```
attempt.import_batch_id = batch.id
E batch.pcp_attempt_id = attempt.id
```

As duas UNIQUE parciais garantem cardinalidade 1:1; as duas constraint
triggers garantem coerência de identidade em ambos os sentidos. Não se
depende apenas das UNIQUE.

## 10. Confirmação

Todas as condições necessárias para a migração F1 r2 estão presentes:

1. Nenhum objeto dependente de `imported_by` além do lógico.
2. As três RPCs legadas continuam usando `auth.uid()` obrigatório e
   permanecem intocadas.
3. A ACL amplíssima concedida hoje a `anon/authenticated` sobre
   `import_batches` será **corrigida** pela F1 r2 via REVOKE + GRANT
   mínimo — o único cliente autorizado a mutar continua sendo
   `service_role` (via RPCs SECURITY DEFINER).
4. Não há dependência impeditiva para o `ALTER COLUMN imported_by DROP
   NOT NULL`.
5. `data_sources` ativo com `code='connect'` existe.
6. Nenhuma tabela `pcp_*` existe hoje — modelagem é greenfield.

Autoria de sistema modelada via `actor_kind='system'` +
`origin='pcp-connect'` + `imported_by NULL` + `pcp_attempt_id NOT NULL`,
sem qualquer UUID fictício em `auth.users`.
