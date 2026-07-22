# F1 — Schema Preflight (E6)

Status: **RASCUNHO DOCUMENTAL**. Inspeção read-only concluída em cumprimento
à errata E6 de `F1-technical-plan-r2-final.md`. Nenhum DDL/DML executado.
Nenhum arquivo de produção alterado. F1-EXEC não autorizada.

Fonte: consultas a `information_schema`, `pg_catalog`, `pg_policy`,
`pg_proc` no projeto GDT em 2026-07-22. Não houve escrita.

---

## 1. `public.import_batches` — colunas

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

Não existem colunas `actor_type` nem `origin`. Qualquer classificação de
autoria de sistema exigirá **ALTER** documentado (fatia F1) e não pode
ser inferida das colunas atuais.

## 2. Constraints

- `import_batches_pkey` — PRIMARY KEY (id)
- `import_batches_data_source_id_fkey` — FOREIGN KEY (data_source_id)
  REFERENCES data_sources(id) ON DELETE RESTRICT
- `import_batches_status_check` — CHECK
  `status = ANY (ARRAY['running','success','error'])`

**Não existe** FK de `imported_by` para `auth.users` nem para
`public.user_profiles`. O valor é livre no nível de constraint, mas a
lógica das RPCs atuais **força** `imported_by = auth.uid()`.

## 3. RLS e policies

- RLS habilitada (`relrowsecurity = true`), owner `postgres`.
- Policies:
  - `import_batches_select_own_or_mgmt` (SELECT, role `authenticated`):
    `USING (is_management(auth.uid()) OR imported_by = auth.uid())`.
- Não há policy INSERT/UPDATE/DELETE — todo write passa por SECURITY
  DEFINER (`fn_open_import_batch`, `fn_close_import_batch_success`,
  `fn_close_import_batch_error`).

## 4. Grants observados

Não há grants explícitos para `anon` / `authenticated` sobre a tabela
(escrita bloqueada; SELECT via policy exige role `authenticated`).
Owner `postgres`; `service_role` mantém acesso implícito.

## 5. Valores atuais de `status`

Distribuição observada: apenas `success` presente. Não há linhas com
`running` órfão no momento da inspeção. Não existe coluna `actor_type`
para tabular.

## 6. RPCs de abertura/fechamento (estado atual)

| RPC | args | SECURITY DEFINER | notas |
|---|---|---|---|
| `fn_open_import_batch(_source_code text, _layout_version text, _file_name text, _file_hash text, _total_rows integer)` | 5 | sim | exige `auth.uid()` + `is_active_profile` + `can_perform_action('import')`; grava `imported_by = auth.uid()`, `status='running'`. |
| `fn_close_import_batch_success(_batch_id uuid, _report jsonb)` | 2 | sim | exige `auth.uid() = imported_by` e `status='running'`. |
| `fn_close_import_batch_error(_batch_id uuid, _error text, _partial_report jsonb)` | 3 | sim | mesma regra de titularidade e estado. |

Consequência crítica para F1: **nenhuma das RPCs atuais aceita autoria de
sistema**. Um caminho automatizado PCP não pode reutilizá-las sem
falsificar `auth.uid()` (o que é impossível fora do contexto do usuário
final autenticado).

## 7. `imported_by` — relação real

- Sem FK declarada.
- Uso funcional: comparado a `auth.uid()` em todas as RPCs e na policy.
- `auth.users` contém 11 linhas no snapshot. Nenhum "usuário de sistema"
  dedicado ao pipeline PCP.

## 8. Uso de `auth.uid()`

- Presente em todas as 3 RPCs de `import_batches` e na policy SELECT.
- Presente também em `is_management`, `can_perform_action`,
  `is_active_profile` (já auditadas em fatias anteriores).

## 9. Decisão de autoria de sistema para F1 (proposta documental)

Baseado nos fatos acima, a F1 adotará (sujeito a revisão):

1. **Não** criar usuário fictício em `auth.users`.
2. **ALTER TABLE import_batches** para:
   - `ALTER COLUMN imported_by DROP NOT NULL`;
   - adicionar `actor_kind text NOT NULL DEFAULT 'user'`
     com `CHECK (actor_kind IN ('user','system'))`;
   - adicionar `origin text NULL` (fixado `'pcp-connect'` quando
     `actor_kind='system'`);
   - adicionar `pcp_attempt_id uuid NULL` com FK para
     `pcp_ingestion_attempts(id)` (nullable), permitindo rastrear o lote
     ao attempt que o abriu.
3. Introduzir novas RPCs **exclusivas** para o fluxo PCP:
   - `pcp_open_import_batch_system(_attempt_id uuid, ...)`
   - `pcp_close_import_batch_system_success(_attempt_id uuid, _report jsonb)`
   - `pcp_close_import_batch_system_error(_attempt_id uuid, _error text, _partial jsonb)`
   Todas SECURITY DEFINER, `EXECUTE` apenas para `service_role`,
   invocadas somente pela Edge Function (fora do escopo desta fatia) ou
   pela RPC `pcp_finalize` (item E1/E3).
4. Ajustar a policy SELECT existente para permitir leitura de lotes
   `actor_kind='system'` a papéis de management, mantendo o comportamento
   atual para lotes de usuários.
5. As RPCs atuais (`fn_open_import_batch`, `fn_close_import_batch_*`)
   permanecem **intocadas** — o fluxo do importador manual Connect não é
   afetado.

Se, na revisão SQL, alguma dependência oculta impedir a nulabilidade de
`imported_by` (ex.: view/relatório), o plano deverá ser interrompido e o
bloqueio registrado; nenhum UUID inventado será usado como fallback.

## 10. Tabelas PCP existentes

Nenhuma tabela `pcp_%` presente em `public`. Toda a modelagem prevista
em `F1-technical-plan-r2-final.md` é greenfield.
