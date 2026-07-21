# F0 — Estado atual de `import_batches` (read-only)

Inspeção somente leitura via catálogo do Postgres. Nenhuma alteração
executada, nenhuma correção sugerida aqui — este relatório apenas
documenta o estado atual como insumo para F1/F2.

## 1. Colunas

| # | Coluna | Tipo | Nullable | Default |
|---|---|---|---|---|
| 1 | `id` | `uuid` | NO | `gen_random_uuid()` |
| 2 | `data_source_id` | `uuid` | NO | — |
| 3 | `layout_version` | `text` | YES | — |
| 4 | `file_name` | `text` | YES | — |
| 5 | `file_hash` | `text` | YES | — |
| 6 | `imported_by` | `uuid` | NO | — |
| 7 | `started_at` | `timestamptz` | NO | `now()` |
| 8 | `finished_at` | `timestamptz` | YES | — |
| 9 | `status` | `text` | NO | `'running'` |
| 10 | `total_rows` | `int` | NO | `0` |
| 11 | `imported_rows` | `int` | NO | `0` |
| 12 | `duplicates_ignored` | `int` | NO | `0` |
| 13 | `invalid_cod_discarded` | `int` | NO | `0` |
| 14 | `invalid_rows_discarded` | `int` | NO | `0` |
| 15 | `technicians_created` | `int` | NO | `0` |
| 16 | `warnings` | `jsonb` | NO | `'[]'::jsonb` |
| 17 | `error_message` | `text` | YES | — |
| 18 | `duration_ms` | `int` | YES | — |
| 19 | `created_at` | `timestamptz` | NO | `now()` |
| 20 | `updated_at` | `timestamptz` | NO | `now()` |

Não existe coluna `actor_type`, `source`, `is_system` ou similar.
Autoria é 100% baseada em `imported_by uuid NOT NULL` que na convenção
atual referencia `auth.users`.

## 2. Constraints

| Nome | Tipo | Definição |
|---|---|---|
| `import_batches_pkey` | PK | `PRIMARY KEY (id)` |
| `import_batches_data_source_id_fkey` | FK | `FOREIGN KEY (data_source_id) REFERENCES data_sources(id) ON DELETE RESTRICT` |
| `import_batches_status_check` | CHECK | `status = ANY (ARRAY['running','success','error'])` |

Não há constraint de `actor_type`.

## 3. Índices

| Nome | Definição |
|---|---|
| `import_batches_pkey` | `UNIQUE (id)` |
| `idx_import_batches_data_source_id` | `(data_source_id)` |
| `idx_import_batches_imported_by` | `(imported_by)` |
| `idx_import_batches_started_at` | `(started_at DESC)` |

## 4. RLS e políticas

RLS: **ativo** (a tabela só é atingida via SECURITY DEFINER; a única
política existente comprova RLS habilitado).

| polname | comando | roles | using |
|---|---|---|---|
| `import_batches_select_own_or_mgmt` | `SELECT` | `authenticated` | `is_management(auth.uid()) OR (imported_by = auth.uid())` |

**Não existem políticas `INSERT`, `UPDATE` ou `DELETE`.** Toda mutação é
feita pelas RPCs SECURITY DEFINER.

## 5. Grants

`information_schema.role_table_grants` para `public.import_batches`:
**nenhuma linha**. Nem `authenticated`, nem `anon`, nem `service_role`
têm privilégios diretos de tabela — o único acesso é via as RPCs
SECURITY DEFINER (que rodam como `postgres`).

## 6. Funções de abertura e fechamento

Todas em `public`, `LANGUAGE plpgsql`, `SECURITY DEFINER`, com
`SET search_path TO 'public'`, `OWNER postgres`.

### 6.1 `fn_open_import_batch(_source_code text, _layout_version text, _file_name text, _file_hash text, _total_rows int) RETURNS uuid`

Regras atuais:
- Rejeita se `auth.uid()` é nulo.
- Rejeita se `is_active_profile(auth.uid())` é false.
- Rejeita se `can_perform_action('import', auth.uid())` é false.
- Busca `data_source_id` por `code = _source_code AND active = true`.
- Rejeita se a fonte não existe ou está inativa.
- Insere com `imported_by = auth.uid()`, `status = 'running'`.
- Retorna `id`.

### 6.2 `fn_close_import_batch_success(_batch_id uuid, _report jsonb) RETURNS void`

- Rejeita se `auth.uid()` é nulo.
- Rejeita se `can_perform_action('import', auth.uid())` é false.
- `UPDATE ... WHERE id = _batch_id AND imported_by = auth.uid() AND status = 'running'`.
- Se `ROW_COUNT = 0`, lança exceção: "Lote não encontrado, já finalizado
  ou pertence a outro usuário."

### 6.3 `fn_close_import_batch_error(_batch_id uuid, _error text, _partial_report jsonb) RETURNS void`

Igual à 6.2 mas grava `status='error'` e `error_message`.

### 6.4 `can_perform_action(_action text, _uid uuid) RETURNS boolean`
SECURITY DEFINER, `OWNER postgres`. Usada dentro das RPCs para validar
permissão do usuário chamador.

## 7. Autoria — o que existe hoje

- Uma **única forma de autoria**: `imported_by uuid NOT NULL`, populado
  com `auth.uid()` na RPC de abertura.
- **Não há `actor_type`, `source_kind`, `is_system`, `run_id`**.
- **Não é possível** hoje registrar um lote sem `auth.uid()` sem violar
  `NOT NULL` — logo, uma execução em nome de "sistema" através das RPCs
  atuais é **incompatível com o schema**.

## 8. `actor_type='system'` — possibilidade atual

**Não é possível hoje.** Para introduzir um lote de origem
"connect_pcp_automation":

- ou o schema ganha `actor_type text NOT NULL DEFAULT 'user'` +
  `CHECK (actor_type IN ('user','system'))` + tornar `imported_by`
  nullable **quando** `actor_type='system'` (via CHECK condicional);
- ou a tabela ganha uma nova coluna `source_run_id text` distinguindo a
  origem operacional; o `imported_by` continua NOT NULL mas passa a
  aceitar um id de identidade de serviço (não `auth.uid()`), o que
  contraria a decisão do projeto de não usar usuário fictício.

**Nenhuma das duas opções é executada em F0.** F1/F2 (não autorizadas)
proporão a alteração formal, com CHECK, RLS e wrappers.

## 9. Fluxo atual de escrita

1. Cliente autenticado → server function `importAttendances`
   (`requireSupabaseAuth`).
2. Server function chama `openBatch` → RPC `fn_open_import_batch` →
   valida perfil + `can_perform_action('import')` → INSERT em
   `import_batches` com `imported_by = auth.uid()`.
3. `runImportPipeline` faz INSERT/UPSERT direto em `technicians` e
   `raw_attendances` como o próprio usuário (usa o `SupabaseClient` do
   contexto — RLS aplica-se; **não** passa por SECURITY DEFINER para
   estas tabelas).
4. `closeBatchSuccess` / `closeBatchError` chama a RPC de fechamento.

## 10. Notas para F1/F2 (não autorizadas)

Para permitir uma execução automatizada via Edge Function preservando a
auditoria existente, F1/F2 precisarão:

- Introduzir a diferença "user vs system" na tabela (via nova coluna ou
  via nova tabela irmã de auditoria) — decisão pendente.
- Introduzir funções `_core` privadas compartilhadas + wrappers
  `_user` (o atual) e `_system` (novo, restrito a `service_role`).
- Ampliar a política de SELECT para incluir `admin`, `gerencia`,
  `coordenacao`, `supervisao` (hoje só `is_management` + próprio dono).
- Ampliar o CHECK de `status` (se aplicável — hoje `running/success/error`
  cobre o caso).

Nenhuma dessas alterações é objeto de F0.
