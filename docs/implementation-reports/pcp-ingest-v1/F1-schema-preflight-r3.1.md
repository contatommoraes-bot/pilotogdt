# F1 — Schema Preflight r3.1

Status: **RASCUNHO DOCUMENTAL — TURNO A**. Substitui integralmente
`F1-schema-preflight-r3.md` no que diz respeito ao setup fail-fast e à
introspecção estrutural exigida para o Turno C (T28). Nenhum DDL/DML foi
executado. Nenhum arquivo de produção foi alterado.
**F1-EXEC permanece NÃO AUTORIZADA.**

Base normativa: mesma da r3
(`F0-4-pre-f1-architectural-decisions-r1.md` +
`F1-technical-plan-r2-final.md` + "AJUSTE PONTUAL FINAL — F1-DOC SQL r3"
+ "CORREÇÃO CIRÚRGICA — F1-DOC SQL r3.1").

Diferenças em relação ao r3, todas restritas a este documento:

- §A nova: introspecção read-only autorizada, com as consultas e os
  resultados estruturais efetivamente observados no PROJ-GDT
  (project ref `fipyeknmajdkihuowrpk`). Elimina todo "assume-se" da r3
  no que toca a `user_profiles`, `auth.uid()` e `can_perform_action`.
- §B nova: script Python canônico de normalização do
  `normalized_self_sha256` do manifesto (a ser aplicado apenas no
  Turno C). Sem declarar hash agora — o manifesto ainda não está
  congelado.
- Demais seções (1..13) mantidas por referência ao r3; qualquer texto
  operacional divergente entre r3 e r3.1 é resolvido pelo r3.1.

---

## A. Introspecção read-only (Turno A)

### A.1 Escopo, alvo e regras

- Project ref alvo: `fipyeknmajdkihuowrpk` (PROJ-GDT).
- Data/hora da introspecção: **2026-07-23** (UTC), no início do Turno A
  desta iteração r3.1.
- Ferramenta única: `supabase--read_query` (somente `SELECT` em
  catálogos / `information_schema` / `pg_get_*`).
- Nenhuma linha de negócio foi lida: nenhuma query tocou
  `auth.users`, `public.user_profiles`, `public.import_batches`,
  `public.data_sources` ou qualquer tabela de dados. Apenas
  metadados de catálogo.
- Nenhuma função de negócio foi invocada. `pg_get_functiondef` retorna
  a definição SQL sem executar a função.
- Zero mutação: nenhum `INSERT/UPDATE/DELETE/MERGE/TRUNCATE/CREATE/
  ALTER/DROP/GRANT/REVOKE` foi emitido nesta iteração.

### A.2 Consultas executadas

Todas via `supabase--read_query`. Reproduzíveis por qualquer revisor
com o mesmo project ref e as mesmas permissões de leitura de catálogo.

1. Funções de autorização (assinatura, retorno, security, search_path,
   owner):

   ```sql
   SELECT p.oid, n.nspname, p.proname,
          pg_get_function_identity_arguments(p.oid) AS args,
          pg_get_function_result(p.oid) AS result,
          p.prosecdef, p.provolatile, p.proconfig,
          r.rolname AS owner
     FROM pg_proc p
     JOIN pg_namespace n ON n.oid = p.pronamespace
     JOIN pg_roles r     ON r.oid = p.proowner
    WHERE p.proname IN ('can_perform_action',
                        'is_management',
                        'is_active_profile');
   ```

2. Corpo textual das mesmas funções (não invocação):

   ```sql
   SELECT pg_get_functiondef(oid)
     FROM pg_proc
    WHERE proname IN ('can_perform_action',
                      'is_management',
                      'is_active_profile');
   ```

3. Colunas reais de `public.user_profiles`:

   ```sql
   SELECT column_name, data_type, udt_name,
          is_nullable, column_default
     FROM information_schema.columns
    WHERE table_schema='public' AND table_name='user_profiles'
    ORDER BY ordinal_position;
   ```

4. Constraints de `public.user_profiles` (identifica FK real para
   `auth.users` e unique key de vínculo):

   ```sql
   SELECT conname, pg_get_constraintdef(oid)
     FROM pg_constraint
    WHERE conrelid = 'public.user_profiles'::regclass;
   ```

5. Enums `app_role` e `user_status`:

   ```sql
   SELECT t.typname, e.enumlabel
     FROM pg_type t
     JOIN pg_enum e ON e.enumtypid = t.oid
    WHERE t.typname IN ('app_role','user_status')
    ORDER BY t.typname, e.enumsortorder;
   ```

6. Owner, RLS habilitada e ACL de tabelas relevantes:

   ```sql
   SELECT n.nspname, c.relname, c.relkind, c.relrowsecurity,
          r.rolname AS owner, c.relacl::text
     FROM pg_class c
     JOIN pg_namespace n ON n.oid = c.relnamespace
     JOIN pg_roles r     ON r.oid = c.relowner
    WHERE n.nspname='public'
      AND c.relname IN ('user_profiles','import_batches',
                        'data_sources','user_extra_permissions',
                        'user_technician_assignments');
   ```

7. Policies vigentes:

   ```sql
   SELECT schemaname, tablename, policyname, roles, cmd,
          qual, with_check
     FROM pg_policies
    WHERE schemaname='public'
      AND tablename IN ('user_profiles','import_batches',
                        'data_sources');
   ```

8. Funções auxiliares (permissão extra + RPCs legadas de
   import_batches), somente assinatura/config:

   ```sql
   SELECT p.proname,
          pg_get_function_identity_arguments(p.oid) args,
          p.prosecdef, p.proconfig, r.rolname owner
     FROM pg_proc p
     JOIN pg_namespace n ON n.oid = p.pronamespace
     JOIN pg_roles r     ON r.oid = p.proowner
    WHERE n.nspname='public'
      AND p.proname IN ('user_has_extra_permission',
                        'fn_open_import_batch',
                        'fn_close_import_batch_success',
                        'fn_close_import_batch_error');
   ```

9. Colunas reais de `public.import_batches`
   (confirma diff frente à r3, sem depender de `\d`):

   ```sql
   SELECT column_name, data_type, udt_name, is_nullable
     FROM information_schema.columns
    WHERE table_schema='public' AND table_name='import_batches'
    ORDER BY ordinal_position;
   ```

Nenhuma outra query foi emitida no Turno A.

### A.3 Resultado estrutural observado

#### A.3.1 Funções de autorização

| Função | Assinatura real | Retorno | SECURITY | Volatilidade | `search_path` | Owner |
|---|---|---|---|---|---|---|
| `public.can_perform_action` | `(_action text, _uid uuid DEFAULT auth.uid())` | `boolean` | DEFINER | STABLE | `pg_catalog, public` | `postgres` |
| `public.is_management`      | `(_uid uuid DEFAULT auth.uid())` | `boolean` | DEFINER | STABLE | `public` | `postgres` |
| `public.is_active_profile`  | `(_uid uuid DEFAULT auth.uid())` | `boolean` | DEFINER | STABLE | `public` | `postgres` |

Existe **exatamente uma** sobrecarga de `can_perform_action`. Não há
variantes `(uuid, text)`, `(text)` ou `(uuid)`. O parâmetro `_uid`
tem `DEFAULT auth.uid()`, então chamadas de dentro de uma RPC que já
esteja autenticada podem omiti-lo, mas no plano de testes o valor será
sempre passado explicitamente (a fixture não abre sessão real de
Supabase Auth).

Corpo relevante de `can_perform_action` (extraído via
`pg_get_functiondef`, sem execução):

- Lê `role::text` e `status` de `public.user_profiles` filtrando por
  `auth_user_id = _uid` (é essa a coluna de vínculo — ver §A.3.3).
- Retorna `false` se `role IS NULL` ou `status <> 'active'`.
- Para `_action = 'import'`, aceita as roles `gerencia` e `coordenacao`
  (o ramo genérico "IF v_role = 'gerencia'/'coordenacao' THEN RETURN
  _action IN (…'import'…)"). `supervisao`/`supervisor`/`consulta` são
  rejeitados. `admin` sempre aceita.

Corpos de `is_management` e `is_active_profile` confirmam que ambos
apenas leem `public.user_profiles` por `auth_user_id` filtrando
`status = 'active'`.

#### A.3.2 Enums

- `app_role`: `admin`, `supervisor`, `gerencia`, `coordenacao`,
  `supervisao`, `consulta`.
- `user_status`: `active`, `pending`, `disabled`.

Para o setup manual do T28 (fluxo `pcp_open_import_batch_system`
depende de `can_perform_action(_,'import')` = `true` **para o system**;
mas o system usa `imported_by = NULL` e `actor_kind='system'`, portanto
não passa por `can_perform_action`; a fixture só existe para T28
manual de humano). A role escolhida na fixture é `gerencia`, que é a
mais restrita que ainda satisfaz `_action='import'` sem depender de
`user_has_extra_permission`.

#### A.3.3 `public.user_profiles` — colunas e constraints reais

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

Conclusões operacionais (usadas pelo Turno C, T28 setup):

1. A coluna real de vínculo com `auth.users` é
   **`auth_user_id`** (não `user_id`, não `id`). Toda a lógica de
   `can_perform_action / is_management / is_active_profile` filtra por
   essa coluna.
2. Não existe coluna `user_id` em `user_profiles`. Qualquer referência
   a `user_id` no r3 é literal-inválida e será corrigida no Turno C.
3. `status = 'active'` é a condição binária que ativa o perfil.
   Não há coluna `is_active`, `active`, `enabled` ou `deleted_at`.
4. `role` é `app_role` NOT NULL. Para o fluxo `import`, `gerencia` é
   suficiente.
5. `email` é NOT NULL e livre — a fixture escolherá um valor
   sintético (`pcp-manual-t28@example.invalid`) para evitar colisão
   com dados reais.

#### A.3.4 RLS e ACL

Todas as tabelas envolvidas têm `relrowsecurity = true`. `relacl`
observada é idêntica para `user_profiles`, `import_batches`,
`data_sources`, `user_extra_permissions` e
`user_technician_assignments`:

```
{postgres=arwdDxtm/postgres,
 anon=arwdDxtm/postgres,
 authenticated=arwdDxtm/postgres,
 service_role=arwdDxtm/postgres,
 sandbox_exec=ar/postgres}
```

Isto confirma literalmente o snapshot registrado em §3 do preflight
r3 para `import_batches` (interpretação e blocos de rollback
permanecem válidos e serão consumidos pelo Turno B / T29).

Policies vigentes relevantes:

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

- A fixture manual do T28 **não** insere nem lê `user_profiles` pela
  RLS; o setup roda como `postgres` (owner) via bloco `DO $$`
  local. Nenhum caminho da migration F1 escreve em `user_profiles`.
- `pcp_open_import_batch_system` roda como `service_role` (ACL a ser
  criada pelo Turno B), sem depender das policies acima.

#### A.3.5 RPCs legadas de `import_batches`

| Função | Assinatura | SECURITY | `search_path` | Owner |
|---|---|---|---|---|
| `fn_open_import_batch(text,text,text,text,integer)`         | `_source_code, _layout_version, _file_name, _file_hash, _total_rows` | DEFINER | `public` | `postgres` |
| `fn_close_import_batch_success(uuid,jsonb)`                 | `_batch_id, _report` | DEFINER | `public` | `postgres` |
| `fn_close_import_batch_error(uuid,text,jsonb)`              | `_batch_id, _error, _partial_report` | DEFINER | `public` | `postgres` |
| `user_has_extra_permission(uuid,text)`                      | `_uid, _permission` | DEFINER | `public` | `postgres` |

Confirmado: nenhuma sobrecarga inesperada. F1 não altera essas
funções (decisão herdada da r3).

### A.4 Correção formal de suposições da r3

O preflight r3 dizia, em §11 e no plano de fixture, "assume-se que
`user_profiles` tem `user_id` e `is_active`". **Isso é falso.** Os
nomes reais, confirmados em §A.3.3, são `auth_user_id` e
`status = 'active'`. O Turno C usará **somente** os nomes reais
comprovados aqui. Qualquer arquivo antigo que mencione `user_id` /
`is_active` no contexto de `user_profiles` será substituído pelos
arquivos r3.1.

### A.5 O que o Turno A **não** determinou (fica para B/C)

- Delta de segurança das triggers (Turno B).
- Replay de `pcp_open_import_batch_system` com lease vigente
  (Turno B).
- Superfície controlada de `integrity_cause` (Turno B).
- Marcadores exatos do rollback executável único (Turno B).
- Presença física de T1..T60 e uso do rollback via T29 (Turno C).

Nenhum desses pontos exige nova introspecção; todos são internos ao
pacote F1-DOC.

## B. Script canônico de `normalized_self_sha256`

O manifesto do Turno C declara um `normalized_self_sha256`
reproduzível localmente pelo próprio revisor. O script canônico —
publicado aqui como referência normativa a ser copiada, sem alteração,
para o Turno C — é:

```python
# tools/pcp_manifest_hash.py  (referência normativa — Turno A)
#
# Uso: python3 tools/pcp_manifest_hash.py <caminho-do-manifesto.md>
#
# Regras (idênticas às da r3):
#   1) Localizar a linha da tabela §1 que descreve o próprio
#      manifesto e substituí-la, exatamente uma vez, por
#      "| ... | (self) |" (literal, sem alteração de espaços fora
#      dos campos).
#   2) Normalizar quebras de linha para "\n" (LF).
#   3) Remover BOM UTF-8 inicial se presente.
#   4) sha256(hexlower) do resultado.
#
# O script FALHA (exit 2) se a substituição não ocorrer exatamente
# uma vez. Isso impede que o hash seja "casualmente" reproduzido a
# partir de um manifesto que não descreve a si mesmo na §1.

import hashlib, re, sys, pathlib

TARGET_RE = re.compile(
    r'^\|\s*`docs/implementation-reports/pcp-ingest-v1/'
    r'F1-sql-review-manifest-r3\.1\.md`\s*\|[^|]*\|\s*$',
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

Regra vinculante para o Turno C:

- O manifesto r3.1 deve conter, em sua §1, uma linha para si mesmo no
  formato exato reconhecido por `TARGET_RE` acima (path literal
  `docs/implementation-reports/pcp-ingest-v1/F1-sql-review-manifest-r3.1.md`,
  seguida do hash externo, dentro de uma linha de tabela Markdown com
  duas pipes internas).
- O `normalized_self_sha256` só será declarado no Turno C, após todos
  os quatro arquivos estarem congelados.
- Qualquer alteração posterior no manifesto exige recomputar o hash
  com este mesmo script.

## Confirmação de zero mutação (Turno A)

- Nenhum `INSERT/UPDATE/DELETE/MERGE/TRUNCATE/CREATE/ALTER/DROP/
  GRANT/REVOKE` foi executado.
- Nenhuma RPC ou função user-defined foi invocada
  (`pg_get_functiondef` apenas lê a definição SQL).
- Nenhuma linha de `auth.users`, `public.user_profiles`,
  `public.import_batches` ou qualquer outra tabela de negócio foi
  lida.
- Nenhum secret, token ou credencial foi consultado.
- Nenhum arquivo em `src/`, `supabase/migrations/`, workflows ou
  Edge Functions foi criado ou alterado.
- Nenhum acesso ao PROJ-EXT.
- F1-EXEC permanece **NÃO AUTORIZADA**.

Fim do Turno A. Aguardando autorização explícita para iniciar o
Turno B.
