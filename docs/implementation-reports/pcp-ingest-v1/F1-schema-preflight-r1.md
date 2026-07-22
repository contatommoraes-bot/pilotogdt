# F1 — Schema Preflight r1 (E6 + K)

Status: **RASCUNHO DOCUMENTAL**. Inspeção read-only complementar à r0,
executada em 2026-07-22 contra o projeto GDT. Nenhum DDL/DML, nenhuma
alteração de arquivos de produção, nenhuma autorização F1-EXEC.

Este documento **substitui integralmente** `F1-schema-preflight.md`
mantendo os fatos previamente registrados e acrescentando os pontos K1-K5
exigidos pelo pedido de correção r1.

---

## 1. `public.import_batches` — colunas (inalterado)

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

## 2. Constraints (inalterado)

- `import_batches_pkey` — PRIMARY KEY (id).
- `import_batches_data_source_id_fkey` — FK (data_source_id) →
  `data_sources(id)` ON DELETE RESTRICT.
- `import_batches_status_check` — CHECK
  `status = ANY (ARRAY['running','success','error'])`.
- **Não existe** FK de `imported_by` para `auth.users` nem para
  `user_profiles`. O acoplamento é apenas lógico (`auth.uid()` nas RPCs
  e na policy SELECT).

## 3. RLS e policies (inalterado)

- RLS habilitada, owner `postgres`.
- Única policy: `import_batches_select_own_or_mgmt` (SELECT,
  `authenticated`, `USING is_management(auth.uid()) OR imported_by =
  auth.uid()`).
- Sem policies INSERT/UPDATE/DELETE — mutação exclusivamente por
  `SECURITY DEFINER`.

## 4. Privilégios efetivos (K2 — novo)

`pg_class.relacl` observado para `public.import_batches`:

```
{ postgres=arwdDxtm/postgres,
  anon=arwdDxtm/postgres,
  authenticated=arwdDxtm/postgres,
  service_role=arwdDxtm/postgres,
  sandbox_exec=ar/postgres }
```

- `arwdDxtm` = SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES,
  TRIGGER, MAINTAIN (Postgres 16 short-form).
- `sandbox_exec` recebe apenas SELECT + INSERT (`ar`).
- Observação factual: `anon` e `authenticated` aparecem com privilégios
  amplos no ACL herdado do owner. A mutação real está bloqueada pela
  RLS (única policy é SELECT). A F1 **não** amplia esses privilégios;
  as novas tabelas `pcp_*` **não** herdarão esse ACL — serão criadas com
  `REVOKE ALL FROM PUBLIC, anon, authenticated` explícito e sem
  policies para essas roles.

`information_schema.table_privileges` retornou vazio: significa apenas
que não há grants explícitos além dos herdados do owner — não invalida
o ACL acima.

## 5. Dependências de `imported_by` (K1 — novo)

Consulta de `pg_depend` + `pg_rewrite` cruzando `attrelid/attnum` de
`import_batches.imported_by`:

- Nenhuma view em `public` (nem em qualquer schema visível) referencia
  a coluna.
- Nenhuma matview.
- Nenhuma rule ativa.
- Triggers da tabela: apenas o trigger `updated_at` genérico
  (`update_updated_at_column`), que não lê `imported_by`.

**Conclusão K5:** tornar `imported_by` nullable **não quebra nenhum
objeto dependente** no schema `public`. O único acoplamento remanescente
é lógico, dentro das três RPCs listadas em §7 e da policy SELECT
listada em §3 — todos previamente auditados.

## 6. Distribuição de `status` (inalterado)

Snapshot: apenas `success` presente. Nenhum `running` órfão. Não há
coluna `actor_kind` para tabular hoje.

## 7. RPCs legadas — owner e search_path (K3 — novo)

| RPC | owner | prosecdef | proconfig |
|---|---|---|---|
| `fn_open_import_batch(text,text,text,text,integer)` | postgres | SECURITY DEFINER | `search_path=public` |
| `fn_close_import_batch_success(uuid,jsonb)` | postgres | SECURITY DEFINER | `search_path=public` |
| `fn_close_import_batch_error(uuid,text,jsonb)` | postgres | SECURITY DEFINER | `search_path=public` |
| `is_management(uuid)` | postgres | SECURITY DEFINER | `search_path=public` |
| `can_perform_action(uuid,text)` | postgres | SECURITY DEFINER | `search_path=pg_catalog, public` |
| `is_active_profile(uuid)` | postgres | SECURITY DEFINER | `search_path=public` |

Todas SECURITY DEFINER, owner `postgres`. O `search_path` das cinco
funções que fixam apenas `public` **não inclui `pg_catalog`**; isso é
um risco padrão de shadowing, mas está **fora do escopo desta fatia**
(as RPCs legadas permanecem intocadas por decisão explícita do plano
r2). A F1 fixa `search_path = pg_catalog, public, pg_temp` em **todas**
as novas funções `pcp_*`, conforme o item I da correção.

## 8. `data_sources` ativo para Connect (K4 — novo)

```
code   | name    | active
-------+---------+--------
connect| Connect | true
```

O código `connect` é o único valor com `active=true` cujo nome contém
"Connect". `pcp_open_import_batch_system` filtrará por `code='connect'
AND active=true`.

## 9. Confirmação K5

Todas as condições necessárias para a migração F1 estão presentes:

1. Nenhum objeto dependente de `imported_by` além do lógico.
2. As três RPCs legadas continuam usando `auth.uid()` obrigatório e
   permanecem intocadas.
3. O ACL amplo herdado por `anon/authenticated` sobre `import_batches`
   é preexistente e permanece coberto pela RLS existente — a F1 não o
   modifica e não replica esse padrão nas novas tabelas.
4. Não há dependência impeditiva para o `ALTER COLUMN imported_by DROP
   NOT NULL`.

Autoria de sistema modelada via `actor_kind='system'` +
`origin='pcp-connect'` + `imported_by NULL` + `pcp_attempt_id NOT
NULL`, sem qualquer UUID fictício em `auth.users`.

## 10. Tabelas PCP existentes (inalterado)

Nenhuma tabela `pcp_*` presente em `public`. Toda a modelagem F1 é
greenfield.
