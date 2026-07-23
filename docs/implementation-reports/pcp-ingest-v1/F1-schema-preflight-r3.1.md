# F1 — Schema Preflight r3.1

Status: **RASCUNHO DOCUMENTAL — TURNO A.1**. Substitui integralmente
`F1-schema-preflight-r3.md` e a versão anterior deste r3.1. O arquivo
é autossuficiente: qualquer seção estrutural ainda válida da r3 foi
incorporada fisicamente aqui, com as afirmações obsoletas corrigidas.
Nenhum DDL/DML foi executado. Nenhum arquivo de produção foi alterado.
**F1-EXEC permanece NÃO AUTORIZADA. O Turno B NÃO foi iniciado.**

Base normativa: `F0-4-pre-f1-architectural-decisions-r1.md` (APROVADO) +
`F1-technical-plan-r2-final.md` (APROVADO com erratas E1..E6) +
"AJUSTE PONTUAL FINAL — F1-DOC SQL r3" itens 1..11 +
"CORREÇÃO CIRÚRGICA — F1-DOC SQL r3.1" (sete blocos) +
"CORREÇÃO CIRÚRGICA — TURNO A.1" (seis blocos).

Data/hora da introspecção Turno A.1: **2026-07-23 12:59:58 UTC**
(carimbo obtido com `SELECT now() AT TIME ZONE 'UTC'` no PROJ-GDT
`fipyeknmajdkihuowrpk`, tomado como marco inicial desta iteração;
todas as consultas do Turno A.1 ocorreram no intervalo
2026-07-23 12:59:58..13:00:20 UTC).

Diferenças em relação à versão anterior do Turno A (todas restritas a
este documento):

- Passa a ser **autossuficiente** — as seções 1..13 da r3 estão
  copiadas e corrigidas abaixo. Não há mais "conforme r3".
- Corrige a assinatura de `can_perform_action`
  (é `(_action text, _uid uuid DEFAULT auth.uid())`; **não existe**
  a variante `(uuid, text)` da r3).
- Corrige a afirmação da r3 §12 de "rollback já executável": no r3
  o rollback ainda estava misturado ao corpo do draft, sem marcadores
  inequívocos; o rollback executável único vive **exclusivamente**
  no `F1-migration-draft-r3.1.sql` (Turno B), entre marcadores
  `-- >>> BEGIN F1 ROLLBACK EXECUTABLE <<<` /
  `-- >>> END F1 ROLLBACK EXECUTABLE <<<`, e é o mesmo bloco usado
  pelo T29.
- Remove toda referência a `user_profiles.user_id` e
  `user_profiles.is_active`. A coluna real de vínculo é
  `auth_user_id` e o filtro real é `status = 'active'`.
- Introspecção estendida: `auth.uid()`, `auth.users`, triggers reais
  de `auth.users` e `public.user_profiles`, corpos completos de
  `handle_new_auth_user`, `fn_audit_user_profile_changes`,
  `gdt_set_updated_at`, `fn_open_import_batch`,
  `fn_close_import_batch_success`, `fn_close_import_batch_error`.
- Corrige o texto do T28: o T28 valida o fluxo humano legado
  (`fn_open_import_batch` + `fn_close_import_batch_*`); ele **não
  invoca** `pcp_open_import_batch_system`.
- Corrige a regra do self-hash: o manifesto r3.1 **não** grava o
  próprio SHA-256 externo; a linha própria da §1 do manifesto usa o
  marcador literal `(self)`.
- Adiciona o inventário completo das consultas efetivamente
  executadas, inclusive a consulta a
  `information_schema.table_privileges` (que retornou vazio) e a
  justificativa de uso de `pg_class.relacl` como fonte alternativa.

---

## A. Introspecção read-only (Turno A + Turno A.1)

### A.1 Escopo, alvo e regras

- Project ref alvo: `fipyeknmajdkihuowrpk` (PROJ-GDT).
- Janela desta introspecção: **2026-07-23 12:59:58..13:00:20 UTC**.
- Ferramenta única: `supabase--read_query` (somente `SELECT` em
  catálogos / `information_schema` / `pg_get_*`).
- Nenhuma linha de negócio foi lida: nenhuma query tocou
  `auth.users` (registros), `public.user_profiles` (registros),
  `public.import_batches`, `public.data_sources` ou qualquer tabela
  de dados. Apenas metadados de catálogo e definições SQL.
- Nenhuma função de negócio foi invocada. `pg_get_functiondef`
  retorna a definição SQL sem executar a função.
- Zero mutação: nenhum `INSERT/UPDATE/DELETE/MERGE/TRUNCATE/CREATE/
  ALTER/DROP/GRANT/REVOKE` foi emitido nesta iteração.
- As consultas de funções são ancoradas em `n.nspname`
  (`public` ou `auth`) e as leituras textuais via `pg_get_functiondef`
  consomem os **OIDs exatos** identificados na consulta de assinatura
  imediatamente anterior (ver §A.2 e §A.3.6 para os OIDs registrados).

### A.2 Consultas efetivamente executadas

Ordem cronológica. Todas via `supabase--read_query`, sem paginação
adicional (nenhum resultado atingiu 1000 linhas).

**Q0 — Carimbo temporal (UTC):**

```sql
SELECT now() AT TIME ZONE 'UTC' AS utc_now;
```

Resultado: `2026-07-23 12:59:58.227496`.

**Q1 — Funções de autorização e RPCs legadas (assinatura, retorno,
security, volatilidade, search_path, owner, OID):**

```sql
SELECT p.oid, n.nspname, p.proname,
       pg_get_function_identity_arguments(p.oid) AS args,
       pg_get_function_result(p.oid)             AS result,
       p.prosecdef, p.provolatile, p.proconfig,
       r.rolname AS owner
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  JOIN pg_roles r     ON r.oid = p.proowner
 WHERE (n.nspname='auth'   AND p.proname='uid')
    OR (n.nspname='public' AND p.proname IN (
         'can_perform_action','is_management','is_active_profile',
         'user_has_extra_permission',
         'fn_open_import_batch',
         'fn_close_import_batch_success',
         'fn_close_import_batch_error'))
 ORDER BY n.nspname, p.proname;
```

**Q2 — Colunas de `auth.users`:**

```sql
SELECT column_name, data_type, udt_name, is_nullable, column_default
  FROM information_schema.columns
 WHERE table_schema='auth' AND table_name='users'
 ORDER BY ordinal_position;
```

**Q3 — Constraints de `auth.users`:**

```sql
SELECT conname, contype, pg_get_constraintdef(oid) AS def
  FROM pg_constraint
 WHERE conrelid = 'auth.users'::regclass
 ORDER BY conname;
```

**Q4 — Índices de `auth.users`:**

```sql
SELECT indexname, indexdef
  FROM pg_indexes
 WHERE schemaname='auth' AND tablename='users'
 ORDER BY indexname;
```

**Q5 — Triggers não internos de `auth.users` e
`public.user_profiles` (com função disparada):**

```sql
SELECT t.tgname, t.tgenabled, t.tgisinternal,
       n.nspname AS fn_schema, p.proname AS fn_name,
       pg_get_triggerdef(t.oid) AS def
  FROM pg_trigger t
  JOIN pg_proc p      ON p.oid = t.tgfoid
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE t.tgrelid IN ('auth.users'::regclass,
                     'public.user_profiles'::regclass)
   AND NOT t.tgisinternal
 ORDER BY t.tgrelid::regclass::text, t.tgname;
```

**Q6 — `information_schema.table_privileges` para as tabelas F1
relevantes:**

```sql
SELECT table_schema, table_name, privilege_type, grantee
  FROM information_schema.table_privileges
 WHERE table_schema='public'
   AND table_name IN ('import_batches','user_profiles','data_sources',
                      'user_extra_permissions',
                      'user_technician_assignments')
 ORDER BY table_name, grantee, privilege_type;
```

Resultado: **conjunto vazio** (0 linhas). Motivo estrutural: as ACLs
observadas em `pg_class.relacl` (§A.3.4) são concedidas pelo owner
`postgres` diretamente às roles `anon`, `authenticated`,
`service_role` e `sandbox_exec`. `information_schema.table_privileges`
só materializa privilégios cujo `grantee` seja visível ao papel de
consulta segundo as regras do padrão SQL — no PROJ-GDT, com o papel
usado pela ferramenta, essa view retorna vazio para tabelas cuja ACL
está integralmente atribuída a roles do Supabase. Por isso a fonte
estrutural adotada é `pg_class.relacl` (bytea de aclitem canônico),
que é imune a esse filtro. Nenhum privilégio foi inferido; apenas
lido.

**Q7 — Definições textuais completas de `auth.uid`, triggers de
`auth.users` / `public.user_profiles` e RPCs legadas (usando os OIDs
retornados por Q1 e por uma consulta auxiliar de OID para
`handle_new_auth_user`, `fn_audit_user_profile_changes` e
`gdt_set_updated_at`):**

```sql
SELECT p.oid, n.nspname, p.proname, pg_get_functiondef(p.oid) AS def
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE (n.nspname='auth'   AND p.proname='uid')
    OR (n.nspname='public' AND p.proname IN (
         'handle_new_auth_user',
         'fn_audit_user_profile_changes',
         'gdt_set_updated_at',
         'fn_open_import_batch',
         'fn_close_import_batch_success',
         'fn_close_import_batch_error'))
 ORDER BY n.nspname, p.proname;
```

**Q8 — Colunas reais de `public.user_profiles`:**

```sql
SELECT column_name, data_type, udt_name,
       is_nullable, column_default
  FROM information_schema.columns
 WHERE table_schema='public' AND table_name='user_profiles'
 ORDER BY ordinal_position;
```

**Q9 — Constraints de `public.user_profiles`:**

```sql
SELECT conname, pg_get_constraintdef(oid)
  FROM pg_constraint
 WHERE conrelid = 'public.user_profiles'::regclass;
```

**Q10 — Enums `app_role` e `user_status`:**

```sql
SELECT t.typname, e.enumlabel
  FROM pg_type t
  JOIN pg_enum e ON e.enumtypid = t.oid
 WHERE t.typname IN ('app_role','user_status')
 ORDER BY t.typname, e.enumsortorder;
```

**Q11 — Owner, RLS habilitada e ACL efetiva (`relacl`) das tabelas
relevantes:**

```sql
SELECT n.nspname, c.relname, c.relkind, c.relrowsecurity,
       r.rolname AS owner, c.relacl::text
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_roles r     ON r.oid = c.relowner
 WHERE n.nspname='public'
   AND c.relname IN ('user_profiles','import_batches','data_sources',
                     'user_extra_permissions',
                     'user_technician_assignments');
```

**Q12 — Policies vigentes:**

```sql
SELECT schemaname, tablename, policyname, roles, cmd, qual, with_check
  FROM pg_policies
 WHERE schemaname='public'
   AND tablename IN ('user_profiles','import_batches','data_sources');
```

Nenhuma outra query foi emitida no Turno A ou no Turno A.1.

### A.3 Resultado estrutural observado

#### A.3.1 `auth.uid()`

| Campo | Valor observado |
|---|---|
| OID | `16542` |
| Schema | `auth` |
| Nome | `uid` |
| Argumentos | *(nenhum)* |
| Retorno | `uuid` |
| Owner | `supabase_auth_admin` |
| SECURITY | **INVOKER** (não é DEFINER) |
| Volatilidade | STABLE (`s`) |
| `proconfig` | `NULL` (sem `search_path` fixado) |

Definição textual (via `pg_get_functiondef`):

```sql
CREATE OR REPLACE FUNCTION auth.uid()
 RETURNS uuid
 LANGUAGE sql
 STABLE
AS $function$
  select
  coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$function$
```

Consequência operacional para a fixture do T28 (a ser escrita no
Turno C — **não executada aqui**):

- `auth.uid()` retorna o UUID resolvido a partir de dois GUCs, nesta
  ordem: `request.jwt.claim.sub` (string escalar) e, em fallback,
  `request.jwt.claims::jsonb ->> 'sub'`.
- Para que `auth.uid()` devolva o UUID da fixture dentro de uma
  transação `SET LOCAL ROLE authenticated`, basta configurar
  **um** dos dois. A forma canônica adotada pelo T28 será:

  ```sql
  -- dentro da transação de teste, antes do SET LOCAL ROLE authenticated
  PERFORM set_config('request.jwt.claim.sub',
                     '<uuid-da-fixture>'::text,
                     true);  -- true => LOCAL (só nesta transação)
  ```

  Como `set_config('...', ..., true)` é local à transação, o valor
  desaparece automaticamente no `ROLLBACK` final do T28 e não vaza
  para nenhuma outra sessão.
- Antes de invocar qualquer RPC legada, o T28 fará uma asserção
  defensiva:

  ```sql
  ASSERT (SELECT auth.uid()) = '<uuid-da-fixture>'::uuid,
         'auth.uid() setup incorreto para o T28';
  ```

  Se essa asserção falhar, o T28 aborta antes de tocar
  `fn_open_import_batch`, evitando falso-positivo.

#### A.3.2 `auth.users` — colunas, constraints, índices, triggers

Colunas observadas (ordem física):

| # | Coluna | Tipo | Nullable | Default |
|---|---|---|---|---|
| 1  | `instance_id`                 | `uuid`          | YES | — |
| 2  | `id`                          | `uuid`          | NO  | — |
| 3  | `aud`                         | `varchar`       | YES | — |
| 4  | `role`                        | `varchar`       | YES | — |
| 5  | `email`                       | `varchar`       | YES | — |
| 6  | `encrypted_password`          | `varchar`       | YES | — |
| 7  | `email_confirmed_at`          | `timestamptz`   | YES | — |
| 8  | `invited_at`                  | `timestamptz`   | YES | — |
| 9  | `confirmation_token`          | `varchar`       | YES | — |
| 10 | `confirmation_sent_at`        | `timestamptz`   | YES | — |
| 11 | `recovery_token`              | `varchar`       | YES | — |
| 12 | `recovery_sent_at`            | `timestamptz`   | YES | — |
| 13 | `email_change_token_new`      | `varchar`       | YES | — |
| 14 | `email_change`                | `varchar`       | YES | — |
| 15 | `email_change_sent_at`        | `timestamptz`   | YES | — |
| 16 | `last_sign_in_at`             | `timestamptz`   | YES | — |
| 17 | `raw_app_meta_data`           | `jsonb`         | YES | — |
| 18 | `raw_user_meta_data`          | `jsonb`         | YES | — |
| 19 | `is_super_admin`              | `boolean`       | YES | — |
| 20 | `created_at`                  | `timestamptz`   | YES | — |
| 21 | `updated_at`                  | `timestamptz`   | YES | — |
| 22 | `phone`                       | `text`          | YES | `NULL::varchar` |
| 23 | `phone_confirmed_at`          | `timestamptz`   | YES | — |
| 24 | `phone_change`                | `text`          | YES | `''::varchar` |
| 25 | `phone_change_token`          | `varchar`       | YES | `''::varchar` |
| 26 | `phone_change_sent_at`        | `timestamptz`   | YES | — |
| 27 | `confirmed_at`                | `timestamptz`   | YES | — |
| 28 | `email_change_token_current`  | `varchar`       | YES | `''::varchar` |
| 29 | `email_change_confirm_status` | `smallint`      | YES | `0` |
| 30 | `banned_until`                | `timestamptz`   | YES | — |
| 31 | `reauthentication_token`      | `varchar`       | YES | `''::varchar` |
| 32 | `reauthentication_sent_at`    | `timestamptz`   | YES | — |
| 33 | `is_sso_user`                 | `boolean`       | NO  | `false` |
| 34 | `deleted_at`                  | `timestamptz`   | YES | — |
| 35 | `is_anonymous`                | `boolean`       | NO  | `false` |

Constraints (via `pg_get_constraintdef`):

- `users_pkey` — `PRIMARY KEY (id)`.
- `users_phone_key` — `UNIQUE (phone)`.
- `users_email_change_confirm_status_check` —
  `CHECK ((email_change_confirm_status >= 0) AND (email_change_confirm_status <= 2))`.

Índices únicos relevantes para a fixture do T28:

- `users_pkey` — unique btree em `(id)`.
- `users_phone_key` — unique btree em `(phone)`.
- `users_email_partial_key` — unique btree em `(email)` com
  predicado `WHERE (is_sso_user = false)`.
- Índices adicionais (não bloqueantes para fixture): `idx_users_email`,
  `idx_users_created_at_desc`, `idx_users_last_sign_in_at_desc`,
  `idx_users_name`, `confirmation_token_idx`,
  `email_change_token_current_idx`, `email_change_token_new_idx`,
  `reauthentication_token_idx`, `recovery_token_idx`,
  `users_instance_id_email_idx`, `users_instance_id_idx`,
  `users_is_anonymous_idx`.

Consequência para a fixture do T28:

- Para inserir uma linha em `auth.users` sem colidir com
  `users_email_partial_key`, basta usar um `email` sintético
  inexistente (`pcp-manual-t28@example.invalid`) e manter
  `is_sso_user = false` (default). `phone` fica `NULL` e não colide
  com `users_phone_key` (a UNIQUE não considera múltiplos `NULL`
  distintos em Postgres). `id` é fornecido explicitamente
  (`gen_random_uuid()`), pois `auth.users.id` não tem default.
- Nenhum outro índice único requer preenchimento.

Triggers não internos em `auth.users` (via Q5):

| Nome | Timing / Evento | Função | Schema da função |
|---|---|---|---|
| `on_auth_user_created` | AFTER INSERT FOR EACH ROW | `handle_new_auth_user()` | `public` |

Definição textual completa (via Q7):

```sql
CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  INSERT INTO public.user_profiles (auth_user_id, email, full_name, role, status)
  VALUES (
    NEW.id,
    NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', NEW.raw_user_meta_data->>'name'),
    'supervisor',
    'pending'
  )
  ON CONFLICT (auth_user_id) DO NOTHING;
  RETURN NEW;
END;
$function$
```

**Comprovação estrutural (sem execução):** inserir uma linha em
`auth.users` dispara `on_auth_user_created`, que executa
`public.handle_new_auth_user()` (`SECURITY DEFINER`, owner
`postgres` — ver §A.3.6). Essa função **cria automaticamente** uma
linha correspondente em `public.user_profiles` com
`role='supervisor'` e `status='pending'`, com `ON CONFLICT DO NOTHING`
sobre `auth_user_id`. Ou seja, a fixture do T28 **não deve** também
inserir manualmente em `public.user_profiles` para o mesmo
`auth_user_id`; basta atualizar `role` e `status` da linha criada
pelo trigger para os valores necessários (`role='gerencia'`,
`status='active'`). Fazer o `INSERT` duplicado seria redundante e o
`ON CONFLICT` do trigger o transformaria em no-op — mas o texto do
setup registrará explicitamente `UPDATE ... WHERE auth_user_id = ...`
para deixar claro o vínculo.

#### A.3.3 `public.user_profiles` — colunas, constraints, triggers

Colunas (ordem física):

| Coluna | Tipo | Nullable | Default |
|---|---|---|---|
| `id`             | `uuid`        | NO  | `gen_random_uuid()` |
| `auth_user_id`   | `uuid`        | NO  | — |
| `email`          | `text`        | NO  | — |
| `full_name`      | `text`        | YES | — |
| `role`           | `app_role`    | NO  | `'supervisor'::app_role` |
| `status`         | `user_status` | NO  | `'pending'::user_status` |
| `last_login_at`  | `timestamptz` | YES | — |
| `created_by`     | `uuid`        | YES | — |
| `created_at`     | `timestamptz` | NO  | `now()` |
| `updated_at`     | `timestamptz` | NO  | `now()` |

Constraints:

- `user_profiles_pkey` — `PRIMARY KEY (id)`.
- `user_profiles_auth_user_id_key` — `UNIQUE (auth_user_id)`.
- `user_profiles_auth_user_id_fkey` —
  `FOREIGN KEY (auth_user_id) REFERENCES auth.users(id) ON DELETE CASCADE`.

Triggers não internos em `public.user_profiles` (via Q5):

| Nome | Timing / Evento | Função |
|---|---|---|
| `trg_user_profiles_updated_at` | BEFORE UPDATE FOR EACH ROW | `public.gdt_set_updated_at()` |
| `trg_audit_user_profile`       | AFTER  UPDATE FOR EACH ROW | `public.fn_audit_user_profile_changes()` |

Definições textuais (via Q7):

```sql
CREATE OR REPLACE FUNCTION public.gdt_set_updated_at()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$function$
```

```sql
CREATE OR REPLACE FUNCTION public.fn_audit_user_profile_changes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_actor_profile_id uuid;
BEGIN
  SELECT id INTO v_actor_profile_id
    FROM public.user_profiles
   WHERE auth_user_id = auth.uid();

  IF NEW.role IS DISTINCT FROM OLD.role THEN
    INSERT INTO public.user_audit_log
           (actor_user_id, actor_profile_id, action,
            target_user_profile_id, details)
    VALUES (auth.uid(), v_actor_profile_id, 'profile_role_changed',
            NEW.id,
            jsonb_build_object('from', OLD.role::text,
                               'to',   NEW.role::text));
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    INSERT INTO public.user_audit_log
           (actor_user_id, actor_profile_id, action,
            target_user_profile_id, details)
    VALUES (auth.uid(), v_actor_profile_id, 'profile_status_changed',
            NEW.id,
            jsonb_build_object('from', OLD.status::text,
                               'to',   NEW.status::text));
  END IF;

  RETURN NEW;
END;
$function$
```

Consequência para a fixture do T28:

- O `UPDATE` que promove a linha do perfil recém-criada a
  `role='gerencia', status='active'` dispara **ambos** os triggers
  em cascata. `trg_audit_user_profile` gravará duas linhas em
  `public.user_audit_log` (uma para role, outra para status). Como
  a fixture roda dentro de uma transação com `ROLLBACK` final, essa
  auditoria também é revertida. O T28 documentará explicitamente que
  essa gravação é esperada e não deve ser confundida com auditoria
  produtiva.
- Como `fn_audit_user_profile_changes` chama `auth.uid()` para
  preencher `actor_user_id`, esse `UPDATE` deve rodar **depois** do
  `set_config('request.jwt.claim.sub', ...)` e do
  `SET LOCAL ROLE authenticated` (senão `actor_user_id` seria `NULL`).
  A fixture cumpre essa ordem por construção (ver §A.4).

#### A.3.4 Funções de autorização, RPCs legadas e permissões extras

Assinaturas, retorno, security, volatilidade, `search_path`, owner,
OID (extraídos de Q1 e Q7):

| OID | Função | Args | Retorno | SECURITY | Vol. | `search_path` | Owner |
|---|---|---|---|---|---|---|---|
| 16542 | `auth.uid`                            | *(nenhum)* | `uuid`    | INVOKER | STABLE   | *(não fixado)* | `supabase_auth_admin` |
| 19145 | `public.can_perform_action`           | `_action text, _uid uuid` (`_uid` com DEFAULT `auth.uid()`) | `boolean` | DEFINER | STABLE   | `pg_catalog, public` | `postgres` |
| 19112 | `public.is_management`                | `_uid uuid` (DEFAULT `auth.uid()`) | `boolean` | DEFINER | STABLE   | `public` | `postgres` |
| 19229 | `public.is_active_profile`            | `_uid uuid` (DEFAULT `auth.uid()`) | `boolean` | DEFINER | STABLE   | `public` | `postgres` |
| 20126 | `public.user_has_extra_permission`    | `_uid uuid, _permission text` | `boolean` | DEFINER | STABLE   | `public` | `postgres` |
| 20006 | `public.fn_open_import_batch`         | `_source_code text, _layout_version text, _file_name text, _file_hash text, _total_rows integer` | `uuid` | DEFINER | VOLATILE | `public` | `postgres` |
| 20007 | `public.fn_close_import_batch_success`| `_batch_id uuid, _report jsonb` | `void` | DEFINER | VOLATILE | `public` | `postgres` |
| 20008 | `public.fn_close_import_batch_error`  | `_batch_id uuid, _error text, _partial_report jsonb` | `void` | DEFINER | VOLATILE | `public` | `postgres` |

**Correção normativa importante frente à r3:** a r3 §6 registrou
`can_perform_action(uuid,text)` como assinatura. Essa assinatura
**não existe**. A assinatura real é
`can_perform_action(_action text, _uid uuid DEFAULT auth.uid())`.
Não há sobrecarga separada com um único parâmetro `text`; a chamada
`can_perform_action('import')` (um argumento) é sintaticamente válida
apenas porque o segundo parâmetro tem `DEFAULT auth.uid()`.
Toda documentação r3.1 usa a chamada explícita
`can_perform_action('import', <uuid>)`.

Corpos completos das três RPCs legadas (via Q7, sem execução):

```sql
CREATE OR REPLACE FUNCTION public.fn_open_import_batch(
    _source_code text, _layout_version text,
    _file_name text,   _file_hash text,
    _total_rows integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid       uuid := auth.uid();
  v_source_id uuid;
  v_batch_id  uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Usuário não autenticado.';
  END IF;
  IF NOT public.is_active_profile(v_uid) THEN
    RAISE EXCEPTION 'Perfil inativo ou não cadastrado.';
  END IF;
  IF NOT public.can_perform_action('import', v_uid) THEN
    RAISE EXCEPTION 'Seu perfil não tem permissão para importar.';
  END IF;

  SELECT id INTO v_source_id
    FROM public.data_sources
   WHERE code = _source_code
     AND active = true;

  IF v_source_id IS NULL THEN
    RAISE EXCEPTION 'Fonte de dados % não encontrada ou inativa.',
      _source_code;
  END IF;

  INSERT INTO public.import_batches (
    data_source_id, layout_version, file_name, file_hash,
    imported_by, status, total_rows
  ) VALUES (
    v_source_id, _layout_version, _file_name, _file_hash,
    v_uid, 'running', COALESCE(_total_rows, 0)
  )
  RETURNING id INTO v_batch_id;

  RETURN v_batch_id;
END;
$function$
```

```sql
CREATE OR REPLACE FUNCTION public.fn_close_import_batch_success(
    _batch_id uuid, _report jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid     uuid := auth.uid();
  v_updated integer;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Usuário não autenticado.';
  END IF;
  IF NOT public.can_perform_action('import', v_uid) THEN
    RAISE EXCEPTION 'Seu perfil não tem permissão para importar.';
  END IF;

  UPDATE public.import_batches
     SET status                 = 'success',
         finished_at            = now(),
         imported_rows          = COALESCE((_report->>'imported')::int, 0),
         duplicates_ignored     = COALESCE((_report->>'duplicatesIgnored')::int, 0),
         invalid_cod_discarded  = COALESCE((_report->>'invalidCodDiscarded')::int, 0),
         invalid_rows_discarded = COALESCE((_report->>'invalidRowsDiscarded')::int, 0),
         technicians_created    = COALESCE((_report->>'techniciansCreated')::int, 0),
         total_rows             = COALESCE((_report->>'totalRows')::int, total_rows),
         warnings               = COALESCE(_report->'warnings', '[]'::jsonb),
         duration_ms            = COALESCE((_report->>'durationMs')::int, duration_ms)
   WHERE id = _batch_id
     AND imported_by = v_uid
     AND status = 'running';

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated = 0 THEN
    RAISE EXCEPTION 'Lote não encontrado, já finalizado ou pertence a outro usuário.';
  END IF;
END;
$function$
```

```sql
CREATE OR REPLACE FUNCTION public.fn_close_import_batch_error(
    _batch_id uuid, _error text, _partial_report jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid     uuid := auth.uid();
  v_updated integer;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Usuário não autenticado.';
  END IF;
  IF NOT public.can_perform_action('import', v_uid) THEN
    RAISE EXCEPTION 'Seu perfil não tem permissão para importar.';
  END IF;

  UPDATE public.import_batches
     SET status                 = 'error',
         finished_at            = now(),
         error_message          = _error,
         imported_rows          = COALESCE((_partial_report->>'imported')::int, imported_rows),
         duplicates_ignored     = COALESCE((_partial_report->>'duplicatesIgnored')::int, duplicates_ignored),
         invalid_cod_discarded  = COALESCE((_partial_report->>'invalidCodDiscarded')::int, invalid_cod_discarded),
         invalid_rows_discarded = COALESCE((_partial_report->>'invalidRowsDiscarded')::int, invalid_rows_discarded),
         technicians_created    = COALESCE((_partial_report->>'techniciansCreated')::int, technicians_created),
         warnings               = COALESCE(_partial_report->'warnings', warnings),
         duration_ms            = COALESCE((_partial_report->>'durationMs')::int, duration_ms)
   WHERE id = _batch_id
     AND imported_by = v_uid
     AND status = 'running';

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated = 0 THEN
    RAISE EXCEPTION 'Lote não encontrado, já finalizado ou pertence a outro usuário.';
  END IF;
END;
$function$
```

Observações que serão consumidas pelo T28 (Turno C):

1. `fn_open_import_batch` exige, **nesta ordem**: `auth.uid()` não
   nulo → `is_active_profile(v_uid)` → `can_perform_action('import',
   v_uid)` → existência de `data_sources` com `code = _source_code`
   e `active = true`. Por isso a fixture cria/reutiliza um
   `data_sources.code = 'connect-t28'` (ou `'connect'` se já existir
   e ativo) e escolhe `role='gerencia'` (que satisfaz
   `can_perform_action('import', ...)` — ver §A.3.5).
2. Ambos os closers exigem que o lote esteja `status='running'` e que
   `imported_by = auth.uid()`. O T28 mantém a mesma identidade
   entre abertura e fechamento (mesmo `set_config` do sub).
3. Nenhuma das três RPCs toca em `pcp_*`. O T28 valida
   exclusivamente o fluxo humano legado; ele **não** invoca
   `pcp_open_import_batch_system` (correção frente ao texto da
   versão anterior do preflight r3.1).

#### A.3.5 Enums

- `app_role`: `admin`, `supervisor`, `gerencia`, `coordenacao`,
  `supervisao`, `consulta`.
- `user_status`: `active`, `pending`, `disabled`.

Corpo relevante de `can_perform_action` (extraído no Turno A via
`pg_get_functiondef`, sem execução):

- Lê `role::text` e `status` de `public.user_profiles` filtrando por
  `auth_user_id = _uid`.
- Retorna `false` se `role IS NULL` ou `status <> 'active'`.
- Ramo `admin` retorna `true` para qualquer `_action`.
- Ramo `gerencia`/`coordenacao` retorna `_action IN (…, 'import', …)`.
- `supervisao`/`supervisor`/`consulta` são rejeitados para `'import'`
  (a menos que possuam concessão via `user_has_extra_permission`,
  que a fixture do T28 não usará).

Escolha da fixture: `role='gerencia'` — a mais restrita que ainda
satisfaz `can_perform_action('import', <uuid>)` diretamente.

#### A.3.6 Owners, RLS e ACL das tabelas relevantes

Todas as tabelas envolvidas têm `relrowsecurity = true` e owner
`postgres`. `relacl` observada (Q11) é idêntica para `user_profiles`,
`import_batches`, `data_sources`, `user_extra_permissions` e
`user_technician_assignments`:

```
{postgres=arwdDxtm/postgres,
 anon=arwdDxtm/postgres,
 authenticated=arwdDxtm/postgres,
 service_role=arwdDxtm/postgres,
 sandbox_exec=ar/postgres}
```

Isto confirma literalmente o snapshot registrado em §3 do preflight
r3 para `import_batches` (interpretação e blocos de rollback abaixo).

Policies vigentes relevantes (Q12):

- `data_sources_select_active_profile` — `SELECT` para
  `authenticated`, `USING is_active_profile(auth.uid())`.
- `import_batches_select_own_or_mgmt` — `SELECT` para
  `authenticated`, `USING is_management(auth.uid()) OR imported_by = auth.uid()`.
- `user_profiles`:
  - `Users can read own profile` — `SELECT` para `authenticated`,
    `USING (auth_user_id = auth.uid()) OR is_admin(auth.uid())`.
  - `Admins manage profiles` — `ALL` para `authenticated`,
    `USING is_admin(auth.uid()) WITH CHECK is_admin(auth.uid())`.

Consequência para o Turno C:

- A fixture manual do T28 **não** insere nem lê `user_profiles`
  pela RLS. O setup roda como `postgres` (owner) via bloco
  `DO $$ ... $$` local: cria a linha em `auth.users` (que dispara
  `handle_new_auth_user`), depois `UPDATE user_profiles SET
  role='gerencia', status='active' WHERE auth_user_id = ...` como
  `postgres`. Só a **execução** das RPCs legadas roda como
  `authenticated`.
- Nenhum caminho da migration F1 escreve em `user_profiles`.

### A.4 Sequência exata que o T28 deverá usar (documental)

Ordem exata a ser codificada no `F1-test-plan-r3.1.sql` (Turno C).
Nada abaixo é executado agora.

1. Setup como `postgres` dentro de um `DO $$ ... $$` local,
   idempotente e fail-fast:
   - garantir `data_sources` com `code='connect-t28'` e
     `active=true` (INSERT ... ON CONFLICT DO NOTHING);
   - `INSERT INTO auth.users (id, email, is_sso_user, ...)` com
     `id := gen_random_uuid()` guardado em GUC local
     `set_config('pcp.t28.uid', v_uuid::text, true)` para uso
     posterior; o trigger `on_auth_user_created` cria a linha
     correspondente em `public.user_profiles` com defaults
     `role='supervisor'`, `status='pending'`;
   - `UPDATE public.user_profiles SET role='gerencia',
     status='active' WHERE auth_user_id = v_uuid` — isso dispara
     `trg_audit_user_profile` (esperado) e `trg_user_profiles_updated_at`.
2. `PERFORM set_config('request.jwt.claim.sub',
   current_setting('pcp.t28.uid'), true);`
3. `SET LOCAL ROLE authenticated;`
4. Asserção `ASSERT (SELECT auth.uid())::text =
   current_setting('pcp.t28.uid'), 'T28 auth.uid() setup incorreto';`
5. Abertura pelo caminho legado:
   `v_batch := public.fn_open_import_batch('connect-t28',
   'r3.1', 'fixture-t28.xlsx', repeat('0', 64), 0);`
6. Fechamento pelo caminho legado — o T28 exercita **os dois**
   fechadores em savepoints distintos:
   - savepoint A: `public.fn_close_import_batch_success(v_batch,
     '{"imported":0,"totalRows":0}'::jsonb);` — ROLLBACK TO A;
   - savepoint B: reabre outro batch e chama
     `public.fn_close_import_batch_error(v_batch2, 'erro-fixture',
     '{"imported":0}'::jsonb);` — ROLLBACK TO B.
7. `SET CONSTRAINTS ALL IMMEDIATE;` — obriga qualquer constraint
   trigger DEFERRABLE eventualmente pendente a resolver antes das
   asserções finais.
8. Asserções finais:
   - a linha em `public.import_batches` gerada pelo path A saiu
     de `running` → `success` com `imported_by = v_uuid`;
   - a linha do path B saiu de `running` → `error` com
     `error_message = 'erro-fixture'`;
   - `RESET ROLE;` e nova query como `postgres` confirma o mesmo.
9. `ROLLBACK` da transação de teste — descarta a linha de
   `auth.users`, a linha de `user_profiles`, as auditorias, os
   dois `import_batches` e o `data_sources.code='connect-t28'` (se
   o INSERT do passo 1 chegou a criar linha nova; se já existia,
   o rollback apenas descarta o estado transacional). O
   `set_config(..., true)` também é revertido automaticamente.

Nada acima foi executado. Toda a sequência é apresentada como
especificação para o Turno C.

---

## B. Script canônico de `normalized_self_sha256` (correção r3.1)

O manifesto do Turno C declara um `normalized_self_sha256`
reproduzível localmente. Regra corrigida:

- O manifesto r3.1 **não** grava dentro de si o próprio SHA-256
  externo. A linha da §1 do manifesto que descreve o próprio
  manifesto usa o marcador literal `(self)`.
- O script canônico substitui essa linha por um placeholder
  determinístico (`| ... | (self) |`) e calcula o SHA-256 do
  conteúdo normalizado (LF, sem BOM).
- O SHA-256 externo real do manifesto será publicado **somente**
  na mensagem final de entrega do Turno C.

Script canônico (referência normativa; será copiado sem alteração
para `tools/pcp_manifest_hash.py` no Turno C):

```python
# tools/pcp_manifest_hash.py  (referência normativa — Turno A.1)
#
# Uso: python3 tools/pcp_manifest_hash.py <caminho-do-manifesto.md>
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

---

## C. Conteúdo estrutural incorporado (ex-r3, corrigido)

Esta seção substitui as seções 1..13 do preflight r3. Cada subseção
abaixo é autossuficiente.

### C.1 `public.import_batches` — colunas

Idêntico ao observado na r3. `imported_by` é hoje `NOT NULL` e F1 o
tornará `NULLABLE`. Colunas adicionadas pela F1: `actor_kind`,
`origin`, `pcp_attempt_id`. Nenhuma outra alteração de colunas.

### C.2 Constraints e policy vigentes

- `import_batches_pkey` — PRIMARY KEY (id).
- `import_batches_data_source_id_fkey` — FK → `data_sources(id)`
  ON DELETE RESTRICT.
- `import_batches_status_check` —
  CHECK `status IN ('running','success','error')`.
- **Não existe** FK de `imported_by` para `auth.users`.
- RLS habilitada. Única policy:
  `import_batches_select_own_or_mgmt` (SELECT, `authenticated`,
  `USING is_management(auth.uid()) OR imported_by = auth.uid()`).

### C.3 Snapshot ACL original (baseline de rollback)

`pg_class.relacl` observado hoje em `public.import_batches`:

```
{ postgres=arwdDxtm/postgres,
  anon=arwdDxtm/postgres,
  authenticated=arwdDxtm/postgres,
  service_role=arwdDxtm/postgres,
  sandbox_exec=ar/postgres }
```

Legenda aclitem: `a`=INSERT, `r`=SELECT, `w`=UPDATE, `d`=DELETE,
`D`=TRUNCATE, `x`=REFERENCES, `t`=TRIGGER, `m`=MAINTAIN. `MAINTAIN`
só existe em Postgres 16+; o rollback aplica bloco condicional
para preservar equivalência funcional em versões anteriores.

Baseline pré-F1 a ser restaurada literalmente pelo rollback:

```
GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON public.import_batches TO anon;
GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON public.import_batches TO authenticated;
GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
  ON public.import_batches TO service_role;
GRANT SELECT, INSERT ON public.import_batches TO sandbox_exec;
```

A F1 r3.1 continua **corrigindo** essa ACL ampla (REVOKE ALL +
GRANT mínimo: `SELECT` a `authenticated`, `ALL` a `service_role`).
A restauração literal acima ocorre **apenas** no bloco de rollback,
único, executável, entre marcadores no draft (§C.12).

### C.4 Dependências de `imported_by`

Nenhuma view / matview / rule / trigger dependente da coluna
`imported_by`. O único trigger na tabela hoje é
`update_updated_at_column`, que não lê `imported_by`.
`ALTER COLUMN imported_by DROP NOT NULL` é seguro.

### C.5 `data_sources` ativo para Connect

```
code    | name    | active
--------+---------+--------
connect | Connect | true
```

`pcp_open_import_batch_system` filtrará por
`code='connect' AND active=true`. O T28 (fluxo humano) usa
`code='connect-t28'` (ver §A.4) para não colidir com a linha real.

### C.6 RPCs legadas — owner e search_path

Correção frente à r3: os valores abaixo vêm da consulta Q1 do
Turno A.1.

| RPC | owner | prosecdef | proconfig |
|---|---|---|---|
| `fn_open_import_batch(text,text,text,text,integer)` | postgres | SECURITY DEFINER | `search_path=public` |
| `fn_close_import_batch_success(uuid,jsonb)`         | postgres | SECURITY DEFINER | `search_path=public` |
| `fn_close_import_batch_error(uuid,text,jsonb)`      | postgres | SECURITY DEFINER | `search_path=public` |
| `is_management(uuid DEFAULT auth.uid())`            | postgres | SECURITY DEFINER | `search_path=public` |
| `can_perform_action(text, uuid DEFAULT auth.uid())` | postgres | SECURITY DEFINER | `search_path=pg_catalog, public` |
| `is_active_profile(uuid DEFAULT auth.uid())`        | postgres | SECURITY DEFINER | `search_path=public` |

As RPCs legadas permanecem intocadas por decisão explícita. As novas
funções `pcp_*` fixam `search_path = pg_catalog, public, pg_temp`.

### C.7 Janela de validade do upload token

O signed upload URL da fatia B2 é **emitido pelo Storage do
PROJ-GDT** (o mesmo Supabase onde vivem `pcp_*` e `import_batches`).
PROJ-EXT permanece como destino legado paralelo (mirror sem uso
operacional nesta fatia). TTL corrente observado no PROJ-GDT
Storage: até 2 horas (7200 s). Baseline única:

- Constante SQL `PCP_UPLOAD_TOKEN_TTL := interval '2 hours'`.
- `token_may_remain_valid_until = last_upload_token_issued_at
  + PCP_UPLOAD_TOKEN_TTL`.
- `commit_deadline = now() + interval '15 minutes'`, sempre
  `<= token_may_remain_valid_until`.

Alteração futura do TTL do Storage exige alteração conjunta desta
constante.

### C.8 Duplicate após sucesso

`pcp_prepare` r3.1 só retorna `resolution='duplicate'` **depois** de
comparar metadados (`size_bytes`, `row_count`, `reference_date`).
Divergência em qualquer um destes campos, mesmo com
`status='succeeded'`, retorna `content_metadata_conflict` sem
mutação. Só quando os metadados conferem é que o retorno `duplicate`
(sem qualquer mutação) é emitido.

### C.9 Vínculo attempt ↔ batch

Hoje não existe vínculo entre `import_batches` e tabelas `pcp_*`. A
F1 mantém as duas colunas espelho
(`pcp_ingestion_attempts.import_batch_id` e
`import_batches.pcp_attempt_id`) e as duas CONSTRAINT TRIGGERs
DEFERRABLE. Regra endurecida:

- Ao alterar `attempt.import_batch_id` (inclusive para NULL): verifica
  se existe batch apontando para a mesma attempt
  (`import_batches.pcp_attempt_id = attempt.id`); se sim, exige que
  seja exatamente `NEW.import_batch_id`. Vínculo unilateral NULL
  quando o outro lado ainda aponta ⇒ `attempt_batch_mirror_mismatch`.
- Ao alterar `batch.pcp_attempt_id` (inclusive para NULL): simétrico
  ⇒ `batch_attempt_mirror_mismatch`.

Nunca há retorno antecipado sem consulta ao lado oposto.

### C.9-bis Succeeded attempt pertence à própria ingestão

`pcp_ingestions.succeeded_attempt_id` é validado por CONSTRAINT
TRIGGER DEFERRABLE (`pcp_ingestions_check_succeeded_attempt`):

- attempt existente;
- attempt.ingestion_id = ingestion.id;
- attempt.state = 'succeeded'.

Códigos neutros: `succeeded_attempt_not_found`,
`succeeded_attempt_ingestion_mismatch`,
`succeeded_attempt_not_succeeded`.

### C.10 Normalização numérica (`counters` e `integrity_facts`)

`pcp_normalize_counters` e `pcp_normalize_integrity_facts`:

- rejeitam `jsonb_typeof(v) <> 'number'` como `counters_invalid`
  (`non_numeric`) ou `integrity_facts_rejected`;
- extraem valor via `numeric` e comparam com `trunc(v)` — qualquer
  fração resulta em `counters_invalid` (`fractional`) ou
  `integrity_facts_rejected`;
- validam faixa `0 .. 2_147_483_647` antes de converter para `int`
  — overflow ⇒ `counters_invalid` (`exceeds_int32`) ou
  `integrity_facts_rejected`;
- negativos onde proibidos ⇒ `counters_invalid` (`negative`) ou
  `integrity_facts_rejected`.

Nenhum input inválido escapa como erro bruto do PostgreSQL. Todas as
conversões ocorrem em `BEGIN..EXCEPTION` reemitindo os códigos
controlados acima.

`integrity_cause` recebe validação análoga (correção r3.1, bloco 5
da mensagem de origem): o texto é validado contra o enum antes do
cast, com código neutro `integrity_cause_invalid`.

### C.11 Constraints de finalização

- `pcp_attempts_finalization_fields_gated_chk`:
  `finalization_counters IS NULL AND finalization_error_code IS NULL
   AND integrity_cause IS NULL AND integrity_facts IS NULL`
  quando `finalization_completed_at IS NULL`.
- `pcp_attempts_integrity_cause_nonempty_chk`:
  `integrity_cause::text <> ''`.
- `pcp_attempts_content_conflict_needs_cause_chk`:
  quando `finalization_error_code = 'content_integrity_conflict'`,
  exige `integrity_cause IS NOT NULL AND integrity_facts IS NOT NULL`.
- Constraint trigger `pcp_ingestions_check_succeeded_attempt`
  garante `succeeded_attempt_id` aponta para tentativa `succeeded`
  da mesma ingestão.

### C.12 Rollback fail-fast (executável único)

**Correção frente à r3:** a r3 §12 afirmava que o rollback já era
executável. Isso não estava correto — o rollback r3 estava mesclado
ao corpo do draft sem marcadores inequívocos. A r3.1 corrige:

- O bloco de ROLLBACK existirá **exclusivamente** em
  `F1-migration-draft-r3.1.sql` (Turno B), delimitado pelos
  marcadores literais:

  ```
  -- >>> BEGIN F1 ROLLBACK EXECUTABLE <<<
  -- ... SQL executável completo ...
  -- >>> END F1 ROLLBACK EXECUTABLE <<<
  ```

- O `T29` de `F1-test-plan-r3.1.sql` executará **exatamente** esse
  trecho (extraído entre os marcadores acima), sem edições, e
  verificará:
  - ACL original de `anon`, `authenticated`, `service_role`,
    `sandbox_exec` restauradas;
  - policy `import_batches_select_own_or_mgmt` restaurada com o
    predicado original;
  - `imported_by` volta a `NOT NULL`;
  - nenhum tipo / função / trigger / índice / tabela F1 restante.

### C.13 Espelho `attempt ↔ batch` (não retorna cedo em NULL)

Qualquer descasamento entre `attempt.import_batch_id` e
`batch.pcp_attempt_id` — inclusive NULL de um lado com o outro
apontando — resulta em `mirror_mismatch` (código específico do lado
alterado, ver §C.9). Nenhum trigger retorna antecipadamente em vínculo
NULL unilateral.

### C.14 Confirmação estrutural

Todas as condições necessárias para a migração F1 r3.1 estão
presentes:

1. Nenhum objeto dependente de `imported_by` além do lógico.
2. RPCs legadas permanecem intocadas.
3. ACL ampla concedida hoje a `anon/authenticated` sobre
   `import_batches` será corrigida (REVOKE + GRANT mínimo). Rollback
   reproduz literalmente a ACL pré-F1 registrada em §C.3.
4. Sem dependência impeditiva para `DROP NOT NULL` em `imported_by`.
5. `data_sources` ativo com `code='connect'` existe.
6. Nenhuma tabela `pcp_*` existe hoje — modelagem greenfield.
7. Signed upload emitido pelo Storage do PROJ-GDT (§C.7).

Autoria de sistema modelada via `actor_kind='system'` +
`origin='pcp-connect'` + `imported_by NULL` + `pcp_attempt_id NOT
NULL`, sem qualquer UUID fictício em `auth.users`.

---

## D. O que o Turno A.1 **não** determinou (fica para B/C)

- Delta de segurança das triggers das novas funções `pcp_*` (Turno B).
- Replay de `pcp_open_import_batch_system` com lease vigente
  (Turno B).
- Superfície controlada de `integrity_cause` no SQL efetivo
  (Turno B).
- Marcadores exatos do rollback executável único no arquivo físico
  (Turno B).
- Presença física de T1..T60 e uso do rollback via T29 (Turno C).

Nenhum desses pontos exige nova introspecção; todos são internos ao
pacote F1-DOC.

---

## E. Inventário de alterações frente ao primeiro Turno A

| # | Ponto | Antes (Turno A) | Agora (Turno A.1) |
|---|---|---|---|
| 1 | Autossuficiência | "seções 1..13 por referência ao r3" | Todo conteúdo estrutural válido incorporado em §C.1..§C.14 |
| 2 | `can_perform_action` | Registrado corretamente como `(text, uuid)`; r3 dizia `(uuid, text)` | Mesma correção mantida + §C.6 explicita `DEFAULT auth.uid()` e reforço textual em §A.3.4 |
| 3 | Rollback r3 "executável" | Herdado sem contestação | §C.12 corrige explicitamente: rollback executável só existe no draft do Turno B, entre marcadores inequívocos, e T29 usa exatamente esse trecho |
| 4 | `user_profiles.user_id` | Ausente | Confirmado ausente em §A.3.3 e reafirmado (coluna real: `auth_user_id`) |
| 5 | `user_profiles.is_active` | Ausente | Confirmado ausente em §A.3.3 e reafirmado (condição real: `status = 'active'`) |
| 6 | `auth.uid()` | Não introspectado | §A.3.1 documenta OID, owner, SECURITY, corpo e forma canônica de configurar via `set_config('request.jwt.claim.sub', ..., true)` |
| 7 | `auth.users` | Não introspectado | §A.3.2 documenta colunas, constraints, índices únicos, trigger `on_auth_user_created` e função `handle_new_auth_user` (com corpo) |
| 8 | Triggers de `public.user_profiles` | Não introspectados | §A.3.3 documenta `trg_user_profiles_updated_at` (`gdt_set_updated_at`) e `trg_audit_user_profile` (`fn_audit_user_profile_changes`), ambos com corpo |
| 9 | Corpos das RPCs legadas | Apenas assinatura | §A.3.4 registra os três corpos completos e lista, na ordem, as pré-condições de `fn_open_import_batch` |
| 10 | T28 vs `pcp_open_import_batch_system` | Texto anterior associava indevidamente o T28 ao caminho `pcp_open_import_batch_system` | §A.3.4 (obs. 3) e §A.4 corrigem: T28 valida exclusivamente o fluxo humano legado (`fn_open_import_batch` + `fn_close_import_batch_*`) |
| 11 | Ordem `can_perform_action` | Ambígua | §A.3.4 fixa a chamada canônica `can_perform_action('import', <uuid>)` |
| 12 | Inventário de consultas | Faltava a consulta a `information_schema.table_privileges` | §A.2 (Q6) registra a consulta, seu resultado vazio e a justificativa para usar `pg_class.relacl` como fonte estrutural alternativa |
| 13 | Ancoragem `n.nspname` | Presente em parte | §A.2 explicita `n.nspname='auth'` para `auth.uid` e `n.nspname='public'` para as demais; §A.3.4 registra os OIDs consumidos por `pg_get_functiondef` |
| 14 | Data/hora UTC | Apenas data (2026-07-23) | Carimbo exato `2026-07-23 12:59:58 UTC` obtido em Q0 |
| 15 | Regra do self-hash | "seguida do hash externo" | §B corrige: manifesto usa marcador literal `(self)`; regex ancorada em `\(self\)`; SHA-256 externo publicado apenas na entrega final do Turno C |

---

## F. Confirmação de zero mutação (Turno A.1)

- Nenhum `INSERT/UPDATE/DELETE/MERGE/TRUNCATE/CREATE/ALTER/DROP/
  GRANT/REVOKE` foi executado.
- Nenhuma RPC ou função user-defined foi invocada
  (`pg_get_functiondef` apenas lê a definição SQL).
- Nenhuma linha de `auth.users`, `public.user_profiles`,
  `public.import_batches`, `public.data_sources`,
  `public.user_audit_log` ou qualquer outra tabela de negócio foi
  lida.
- Nenhum secret, token ou credencial foi consultado.
- Nenhum arquivo em `src/`, `supabase/migrations/`, workflows ou
  Edge Functions foi criado ou alterado.
- Nenhum acesso ao PROJ-EXT.
- Migration não alterada. Testes não criados. Manifesto não criado.
- **Turno B NÃO foi iniciado.**
- **F1-EXEC permanece NÃO AUTORIZADA.**

Fim do Turno A.1. Aguardando autorização explícita para iniciar o
Turno B.
