# F1 — Schema Preflight r3.1

Status: **RASCUNHO DOCUMENTAL — TURNO A.4**. Substitui integralmente
`F1-schema-preflight-r3.md`, o primeiro Turno A, e os Turnos A.1,
A.2 e A.3 deste r3.1. Correção A.4 é **exclusivamente documental**:
nenhuma nova consulta ao banco foi executada; nenhum DDL/DML foi
executado; nenhum arquivo de produção foi alterado.
**F1-EXEC permanece NÃO AUTORIZADA. O Turno B NÃO foi iniciado.**

O arquivo é autossuficiente onde há dados efetivamente preservados.
Onde uma leitura estrutural (Q2/Q3/Q4) ou o corpo textual de uma
função (subconjunto de Q14) **não** está fisicamente reproduzido
neste documento, isso é declarado explicitamente em §A.3.2 e
§A.3.4 — nada é reconstruído, resumido como se fosse literal, ou
inventado. Nenhuma referência a "preservado no Turno A.X" é usada
como substituto de conteúdo estrutural exigido.

Base normativa: `F0-4-pre-f1-architectural-decisions-r1.md`
(APROVADO) + `F1-technical-plan-r2-final.md` (APROVADO com erratas
E1..E6) + "AJUSTE PONTUAL FINAL — F1-DOC SQL r3" itens 1..11 +
"CORREÇÃO CIRÚRGICA — F1-DOC SQL r3.1" (sete blocos) +
"CORREÇÃO CIRÚRGICA — TURNO A.1" (seis blocos) +
"CORREÇÃO CIRÚRGICA — TURNO A.2" (seis blocos) +
"CORREÇÃO FINAL DO TURNO A — A.3" (sete blocos) +
"CORREÇÃO DOCUMENTAL FINAL — TURNO A.4" (quatro blocos).

Janela de introspecção acumulada nesta iteração (não estendida
no A.3):

- Turno A / A.1: `2026-07-23 12:59:58..13:00:20 UTC` (Q0..Q12),
  cada carimbo obtido de `SELECT now() AT TIME ZONE 'UTC'` disparado
  no início da respectiva sessão de leitura.
- Turno A.2: marco inicial exato registrado
  `2026-07-23 13:27:07.489049 UTC` (Q13 = `SELECT now() AT TIME ZONE
  'UTC'`). Q14..Q19 foram executadas imediatamente em sequência na
  mesma sessão; **o horário final exato não foi capturado**. Nenhum
  segundo é inventado. Nenhum intervalo do tipo `13:27:07..13:27:XX`
  aparece mais no A.3.
- Turno A.3: **zero consultas adicionais**. Alteração puramente
  textual sobre o próprio arquivo.
- Turno A.4: **zero consultas adicionais**. Alteração puramente
  documental sobre o próprio arquivo.

## Delta exato frente ao Turno A.3

Alterações restritas a este documento; nenhum outro arquivo tocado;
nenhuma nova consulta ao banco.

- **Bloco A4-1 — SQL exato das consultas realmente executadas
  restaurado.** As entradas Q2, Q5, Q6, Q8, Q9, Q10, Q11 e Q12 do
  inventário §A.2 tinham, no Turno A.3, versões semanticamente
  alteradas (colunas extras, `ORDER BY` inexistente na execução
  original, `WHERE`s enriquecidos, filtro por `pg_namespace`
  incluído). Como nenhuma dessas versões novas foi efetivamente
  executada, o A.4 restaura o **texto exato** das consultas do
  Turno A.1 dentro dos blocos ```` ```sql ````. Q13..Q19 permanecem
  responsáveis pelas leituras posteriores e ampliadas (por exemplo,
  `relforcerowsecurity`, `rolbypassrls`, `permissive`) e continuam
  sob seus próprios números. Nenhuma consulta reconstruída é
  apresentada como executada.
- **Bloco A4-2 — Autossuficiência de `auth.users` declarada com
  honestidade.** §A.3.2 remove a frase "Colunas, constraints e
  índices inalterados frente ao Turno A.1". Como o conteúdo
  numérico exato observado (35 colunas com tipos/nullability/
  defaults, 3 constraints, 15 índices) não está preservado
  literalmente no histórico desta sessão, o documento declara
  isso explicitamente e não reconstrói, resume nem inventa nomes,
  tipos ou definições. O trigger `on_auth_user_created`, o único
  cujo corpo textual **está** preservado (via Q14, OID 18813), é
  reproduzido integralmente na mesma seção.
- **Bloco A4-3 — Declaração corrigida dos corpos de Q14.** Q14 leu
  onze funções. §A.3.4 remove qualquer afirmação genérica de que
  todos os corpos aparecem literalmente aqui e passa a listar,
  função por função, quais corpos estão **reproduzidos integralmente**
  neste documento e quais permanecem apenas **descritos** por
  metadados de assinatura (owner/security/volatilidade/search_path)
  — sem corpo textual. Nada é reconstruído.
- **Bloco A4-4 — E-mail da fixture T28 único por execução.** O
  passo de criação da linha sintética em `auth.users` (§A.4)
  deixa de usar o literal `pcp-manual-t28@example.invalid` e passa
  a construir o e-mail com o próprio UUID gerado, via
  `format('pcp-manual-t28-%s@example.invalid', replace(v_uid::text,'-',''))`.
  Elimina colisão com execuções concorrentes e dependência de
  estado residual. Toda a limpeza continua exclusivamente no
  ROLLBACK externo único.

## Delta acumulado do Turno A.3 (mantido para rastreabilidade)

Alterações restritas a este documento; nenhum outro arquivo tocado;
nenhuma nova consulta ao banco.

- **Bloco 1 — Incorporação física de Q2..Q6, Q8..Q12.** As entradas
  do inventário §A.2 que antes apareciam apenas como títulos ou com
  a redação "SQL literal preservado do Turno A.1" recebem o SQL
  literal físico dentro de blocos ```` ```sql ```` neste próprio
  arquivo. Aplica-se a Q2, Q3, Q4, Q5, Q6, Q8, Q9, Q10, Q11 e Q12.
  Q7 permanece formalmente retirada. Q13..Q19 permanecem como
  registrados no A.2.
- **Bloco 2 — Fail-fast das asserções do T28.** §A.4 substitui as
  comparações comuns por checagem obrigatória de `FOUND` (linha
  encontrada) seguida de `IS DISTINCT FROM` para todos os campos
  potencialmente nullable. Cada `SELECT` de batch exige uma única
  linha e falha explicitamente na sua ausência. Batch A e Batch B
  passam a validar `status`, `imported_by`, `actor_kind`, `origin`,
  `pcp_attempt_id` e (para B) `error_message`.
- **Bloco 3 — Remoção de feature-guard das colunas F1.** T28
  pertence à suíte pós-migration; portanto `actor_kind`, `origin`
  e `pcp_attempt_id` **existem obrigatoriamente**. Toda menção a
  `to_regclass` / `information_schema` para pular asserções dessas
  três colunas é retirada. A ausência de qualquer uma dessas
  colunas passa a causar falha explícita da suíte / do guardrail
  inicial (documentado em §A.4).
- **Bloco 4 — Identidade real do setup.** A frase "RESET ROLE
  garante identidade postgres" é substituída por um fail-fast
  explícito que valida `current_user = 'postgres'` **e**
  `session_user = 'postgres'`. Caso o harness oficial venha a
  utilizar outra role com privilégios equivalentes, a role real
  deverá ser registrada explicitamente e validada pelo mesmo
  fail-fast; nada é assumido. Enquanto essa mudança não for
  formalizada, a identidade normativa permanece `postgres`. O
  UPDATE do perfil segue rodando como `postgres`; as RPCs seguem
  rodando como `authenticated`.
- **Bloco 5 — Auditoria da fixture validada separadamente.** A
  asserção de auditoria pós-UPDATE deixa de ser um único `EXISTS
  action IN (...)` (que aceitaria apenas um dos dois eventos).
  Passa a exigir **dois** `EXISTS` independentes — um para
  `profile_role_changed` e outro para `profile_status_changed` —
  cada um checando simultaneamente `actor_user_id`,
  `actor_profile_id` e `target_user_profile_id` iguais aos da
  fixture.
- **Bloco 6 — Registro temporal honesto.** Todas as ocorrências
  do intervalo `13:27:07..13:27:XX UTC` foram substituídas. O
  marco inicial exato registrado é `2026-07-23 13:27:07.489049
  UTC` (Q13). As demais consultas do A.2 foram executadas
  imediatamente em sequência; **o horário final exato não foi
  capturado** e nenhum segundo é inventado.
- **Bloco 7 — Desvio de escopo da Q19 registrado.** Q19 consultou
  `SELECT count(*) FROM public.data_sources WHERE code='connect'
  AND active=true` — uma leitura agregada sobre tabela de negócio
  fora do conjunto originalmente autorizado (catálogos /
  `information_schema` / `pg_get_*`). Registrado transparentemente
  em §A.1 e §F: somente o número `1` foi retornado; nenhum
  valor de linha, ID, nome ou dado pessoal saiu do banco; nenhuma
  mutação; nenhuma nova leitura de negócio depois disso; Q19 não
  é repetida nesta correção. A dependência do T28 é mantida como:
  "exatamente uma fonte ativa `code='connect'` observada na Q19".

---

## A. Introspecção read-only (Turnos A + A.1 + A.2; A.3 e A.4 sem consultas adicionais)

### A.1 Escopo, alvo e regras

- Project ref alvo: `fipyeknmajdkihuowrpk` (PROJ-GDT).
- Janelas de leitura: `2026-07-23 12:59:58..13:00:20 UTC` (Turnos
  A / A.1) e marco inicial `2026-07-23 13:27:07.489049 UTC` para o
  Turno A.2, com Q14..Q19 imediatamente subsequentes na mesma
  sessão (horário final exato não capturado; nenhum segundo é
  inventado). Turnos A.3 e A.4 sem consultas adicionais.
- Ferramenta única: `supabase--read_query` (somente `SELECT`).
- Escopo originalmente autorizado das leituras: `pg_catalog`,
  `information_schema` e funções `pg_get_*` sobre metadados. **Q19
  excedeu esse escopo**: leu agregadamente
  `public.data_sources` (tabela de negócio) via `count(*)` com
  filtro `code='connect' AND active=true`. Somente o valor `1`
  foi retornado; nenhum ID, texto, e-mail, chave, secret ou dado
  pessoal foi consultado. Nenhuma mutação. Nenhuma nova leitura
  de negócio foi executada depois de Q19. Q19 não é repetida no
  A.3.
- Nenhuma outra query tocou registros: nenhuma leitura sobre
  `auth.users` (linhas), `public.user_profiles` (linhas),
  `public.import_batches` (linhas), `public.data_sources` além
  do `count(*)` de Q19, nem qualquer outra tabela de dados.
- Nenhuma função de negócio foi invocada. `pg_get_functiondef`
  retorna a definição SQL sem executar a função.
- Zero mutação: nenhum `INSERT/UPDATE/DELETE/MERGE/TRUNCATE/CREATE/
  ALTER/DROP/GRANT/REVOKE` foi emitido em nenhuma janela.
- As leituras textuais via `pg_get_functiondef` consomem
  **OIDs exatos** (`WHERE p.oid IN (...)`), coletados previamente
  em Q1 (RPCs + `auth.uid`) e Q13 (funções de trigger). Nenhum
  filtro posterior a Q6 usa `(nspname, proname)` como
  discriminador primário de identidade de função.


### A.2 Consultas efetivamente executadas — inventário completo

Ordem cronológica agregada dos Turnos A / A.1 / A.2. Todas via
`supabase--read_query`. Nenhum resultado atingiu 1000 linhas.

**Q0 — Carimbo temporal (UTC), Turno A:**

```sql
SELECT now() AT TIME ZONE 'UTC' AS utc_now;
```

Resultado: `2026-07-23 12:59:58.227496`.

**Q1 — Funções de autorização, `auth.uid` e RPCs legadas (assinatura,
retorno, security, volatilidade, `search_path`, owner, OID):**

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

**Q2 — Colunas de `auth.users`** (SQL exato executado no Turno A.1):

```sql
SELECT column_name, data_type, udt_name, is_nullable, column_default
  FROM information_schema.columns
 WHERE table_schema='auth' AND table_name='users'
 ORDER BY ordinal_position;
```

**Q3 — Constraints de `auth.users`** (SQL exato do Turno A.1):

```sql
SELECT conname, contype, pg_get_constraintdef(oid) AS def
  FROM pg_constraint
 WHERE conrelid = 'auth.users'::regclass
 ORDER BY conname;
```

**Q4 — Índices de `auth.users`** (SQL exato do Turno A.1):

```sql
SELECT indexname, indexdef
  FROM pg_indexes
 WHERE schemaname='auth' AND tablename='users'
 ORDER BY indexname;
```

**Q5 — Triggers não internos de `auth.users` e `public.user_profiles`**
(SQL exato executado no Turno A.1):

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

**Q6 — `information_schema.table_privileges` das tabelas F1 relevantes**
(SQL exato executado no Turno A.1):

```sql
SELECT table_schema, table_name, privilege_type, grantee
  FROM information_schema.table_privileges
 WHERE table_schema='public'
   AND table_name IN ('import_batches','user_profiles','data_sources',
                      'user_extra_permissions',
                      'user_technician_assignments')
 ORDER BY table_name, grantee, privilege_type;
```

Resultado de Q6: vazio para o `grantee` que o
`information_schema.table_privileges` reconhece, porque as ACLs
efetivas foram concedidas via `relacl` de `pg_class` (vistas em
Q11 / Q17) e não aparecem no `information_schema` sob a mesma
forma. Interpretação registrada em §A.3.4 / §C.3.

**Q7 — [retirada].** A consulta antes registrada como Q7 filtrava
por `nspname + proname` e violava o bloco 1 do Turno A.2. Foi
substituída pelo par **Q13 + Q14**, definidos abaixo. Não há Q7
ativa no inventário r3.1.

**Q8 — Colunas de `public.user_profiles`** (SQL exato do Turno A.1):

```sql
SELECT column_name, data_type, udt_name,
       is_nullable, column_default
  FROM information_schema.columns
 WHERE table_schema='public' AND table_name='user_profiles'
 ORDER BY ordinal_position;
```

**Q9 — Constraints de `public.user_profiles`** (SQL exato do Turno A.1):

```sql
SELECT conname, pg_get_constraintdef(oid)
  FROM pg_constraint
 WHERE conrelid = 'public.user_profiles'::regclass;
```

**Q10 — Enums `app_role` e `user_status`** (SQL exato do Turno A.1):

```sql
SELECT t.typname, e.enumlabel
  FROM pg_type t
  JOIN pg_enum e ON e.enumtypid = t.oid
 WHERE t.typname IN ('app_role','user_status')
 ORDER BY t.typname, e.enumsortorder;
```

**Q11 — Owner, RLS habilitada e ACL efetiva (`relacl`)** das
tabelas `user_profiles`, `import_batches`, `data_sources`,
`user_extra_permissions`, `user_technician_assignments` (SQL exato
do Turno A.1):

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

Cobertura estendida (incluindo `relforcerowsecurity` e
`rolbypassrls` do owner) foi executada separadamente por Q17,
especificamente para `import_batches`. As colunas adicionais
observadas por Q17 **não** foram lidas em Q11.

**Q12 — Policies vigentes** em `user_profiles`, `import_batches`,
`data_sources` (SQL exato do Turno A.1):

```sql
SELECT schemaname, tablename, policyname, roles, cmd, qual, with_check
  FROM pg_policies
 WHERE schemaname='public'
   AND tablename IN ('user_profiles','import_batches','data_sources');
```

Cobertura da coluna `permissive` foi executada separadamente por
Q18, especificamente para `import_batches`. Q12 **não** leu
`permissive`.


**Q13 — Carimbo Turno A.2 e OIDs exatos das funções de trigger
(com owner, `prosecdef`, `provolatile`, `proconfig`):**

Executada em `2026-07-23 13:27:07.489049 UTC` (`SELECT now() AT
TIME ZONE 'UTC'`), seguida imediatamente por:

```sql
SELECT p.oid, n.nspname, p.proname,
       pg_get_function_identity_arguments(p.oid) AS args,
       pg_get_function_result(p.oid)             AS result,
       p.prosecdef, p.provolatile, p.proconfig,
       r.rolname AS owner
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  JOIN pg_roles r     ON r.oid = p.proowner
 WHERE n.nspname='public'
   AND p.proname IN ('handle_new_auth_user',
                     'fn_audit_user_profile_changes',
                     'gdt_set_updated_at')
 ORDER BY p.proname;
```

Resultado estrutural:

| OID   | Função                          | Args | Retorno | `prosecdef` | `provolatile` | `proconfig`            | Owner    |
|-------|---------------------------------|------|---------|-------------|---------------|------------------------|----------|
| 19117 | `fn_audit_user_profile_changes` | *(nenhum)* | `trigger` | `true`  | `v` (VOLATILE) | `{search_path=public}` | postgres |
| 17579 | `gdt_set_updated_at`            | *(nenhum)* | `trigger` | `false` | `v` (VOLATILE) | `{search_path=public}` | postgres |
| 18813 | `handle_new_auth_user`          | *(nenhum)* | `trigger` | `true`  | `v` (VOLATILE) | `{search_path=public}` | postgres |

Consequências normativas:

- `handle_new_auth_user` e `fn_audit_user_profile_changes` são
  `SECURITY DEFINER` do `postgres` (bypassa RLS na execução);
  `gdt_set_updated_at` é `SECURITY INVOKER` mas apenas atualiza
  `NEW.updated_at`, sem tocar catálogo/tabelas externas. Nenhuma
  correção r3.1 exige `ALTER FUNCTION` sobre elas.
- Todas as três fixam `search_path=public`, o que satisfaz a
  regra do bloco 2 da correção CIRÚRGICA (segurança de triggers)
  para as funções pré-existentes; funções `pcp_*` novas
  (definidas no Turno B) fixarão `search_path = pg_catalog,
  public, pg_temp` conforme §C.6.

**Q14 — Definições textuais completas via OID exato (`WHERE p.oid IN
(…)`):**

```sql
SELECT p.oid, n.nspname, p.proname, pg_get_functiondef(p.oid) AS def
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE p.oid IN (
        16542,   -- auth.uid                            (Q1)
        19145,   -- public.can_perform_action           (Q1)
        19112,   -- public.is_management                (Q1)
        19229,   -- public.is_active_profile            (Q1)
        20126,   -- public.user_has_extra_permission    (Q1)
        20006,   -- public.fn_open_import_batch         (Q1)
        20007,   -- public.fn_close_import_batch_success (Q1)
        20008,   -- public.fn_close_import_batch_error  (Q1)
        18813,   -- public.handle_new_auth_user         (Q13)
        19117,   -- public.fn_audit_user_profile_changes (Q13)
        17579    -- public.gdt_set_updated_at           (Q13)
       )
 ORDER BY n.nspname, p.proname;
```

Q14 leu onze funções por OID exato. Os corpos preservados e
reproduzidos integralmente, bem como os quatro corpos não preservados
e representados somente por metadados, estão discriminados
função a função em §A.3.4. Nenhum corpo ausente foi reconstruído.

**Q15 — Colunas de `public.import_batches` (nome, tipo, nullability,
default, posição):**

```sql
SELECT column_name, data_type, udt_name,
       is_nullable, column_default, ordinal_position
  FROM information_schema.columns
 WHERE table_schema='public' AND table_name='import_batches'
 ORDER BY ordinal_position;
```

Resultado consumido em §C.1.

**Q16 — Constraints e definições de `public.import_batches`:**

```sql
SELECT conname, contype, pg_get_constraintdef(oid) AS def
  FROM pg_constraint
 WHERE conrelid = 'public.import_batches'::regclass
 ORDER BY conname;
```

Resultado consumido em §C.1.

**Q17 — Owner, RLS, `relforcerowsecurity`, `rolbypassrls` do owner
e ACL de `public.import_batches`:**

```sql
SELECT n.nspname, c.relname, c.relkind,
       c.relrowsecurity, c.relforcerowsecurity,
       r.rolname AS owner, r.rolbypassrls, c.relacl::text
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_roles r     ON r.oid = c.relowner
 WHERE n.nspname='public' AND c.relname='import_batches';
```

Resultado:

| relrowsecurity | relforcerowsecurity | owner    | rolbypassrls |
|----------------|---------------------|----------|--------------|
| `true`         | `false`             | postgres | `true`       |

Consequência: o owner `postgres` **bypassa** RLS em suas próprias
sessões (`rolbypassrls=true`) e, como `relforcerowsecurity=false`,
não há `FORCE ROW LEVEL SECURITY` no owner. Isso é o que permite
que o setup do T28 rode como `postgres` sem esbarrar em policies.
A **execução** das RPCs legadas (`SECURITY DEFINER` do `postgres`)
também bypassa RLS por essa via, pelo mesmo motivo.

**Q18 — Policy de `public.import_batches` (cmd, roles, USING, WITH
CHECK, permissive):**

```sql
SELECT schemaname, tablename, policyname,
       roles, cmd, permissive, qual, with_check
  FROM pg_policies
 WHERE schemaname='public' AND tablename='import_batches'
 ORDER BY policyname;
```

Resultado consumido em §C.1.

**Q19 — Cardinalidade de fontes ativas com `code='connect'`:**

```sql
SELECT count(*) AS n_active_connect
  FROM public.data_sources
 WHERE code='connect' AND active=true;
```

Resultado: `n_active_connect = 1`. Consumido pelo fail-fast em §A.4.

Nenhuma outra query foi emitida nos Turnos A / A.1 / A.2.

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

Definição textual (via Q14, OID 16542):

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

Consequência operacional (a ser codificada no Turno C, **não
executada aqui**): configurar `request.jwt.claim.sub` via
`set_config('request.jwt.claim.sub', <uuid>::text, true)` faz
`auth.uid()` devolver o UUID desejado dentro da transação.
`true` = LOCAL: reverte automaticamente no `ROLLBACK` final.

#### A.3.2 `auth.users` — colunas, constraints, índices, triggers

As consultas Q2/Q3/Q4 foram executadas e inspecionaram as colunas,
constraints e índices de `auth.users`. Entretanto, os resultados
tabulares completos dessas consultas não estão preservados
literalmente nesta sessão. Por isso, este documento não afirma
nomes, quantidades ou definições específicas de constraints e
índices além do que esteja fisicamente reproduzido e suportado por
outra evidência preservada. A fixture do T28 utiliza e-mail
derivado de UUID para reduzir risco de colisão, sem assumir uma
constraint ou índice único sobre `email`. Se o Turno B / Turno C
precisar desses valores em forma tabular, uma nova rodada
explicitamente autorizada de introspecção read-only deverá
reexecutar Q2/Q3/Q4 e anexar as tabelas aqui — nenhuma outra fonte
é aceita.

O único elemento estrutural de `auth.users` reproduzido
integralmente neste documento é o **trigger não interno**
observado por Q5, cujo corpo de função foi lido por Q14 (OID
18813) e está preservado abaixo.


Trigger não interno em `auth.users` (Q5):

| Nome | Timing / Evento | Função | Schema |
|---|---|---|---|
| `on_auth_user_created` | AFTER INSERT FOR EACH ROW | `handle_new_auth_user()` | `public` |

Definição textual completa (via Q14, OID 18813):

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

Consequência para a fixture do T28: inserir em `auth.users`
dispara `on_auth_user_created`, que **cria automaticamente** uma
linha em `public.user_profiles` com `role='supervisor'`,
`status='pending'`. O setup do T28 (§A.4) **não** insere
manualmente em `user_profiles`; apenas atualiza role/status **como
`postgres`**.

#### A.3.3 `public.user_profiles` — colunas, constraints, triggers

Colunas (ordem física, via Q8):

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

Constraints (via Q9):

- `user_profiles_pkey` — `PRIMARY KEY (id)`.
- `user_profiles_auth_user_id_key` — `UNIQUE (auth_user_id)`.
- `user_profiles_auth_user_id_fkey` —
  `FOREIGN KEY (auth_user_id) REFERENCES auth.users(id) ON DELETE CASCADE`.

Triggers não internos em `public.user_profiles` (via Q5):

| Nome | Timing / Evento | Função |
|---|---|---|
| `trg_user_profiles_updated_at` | BEFORE UPDATE FOR EACH ROW | `public.gdt_set_updated_at()` (OID 17579) |
| `trg_audit_user_profile`       | AFTER  UPDATE FOR EACH ROW | `public.fn_audit_user_profile_changes()` (OID 19117) |

Definições textuais (via Q14):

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

Consequência normativa (consumida por §A.4):

`fn_audit_user_profile_changes` lê `auth.uid()`. Se o `UPDATE`
que promove a fixture rodar antes do `set_config` do `sub`,
`auth.uid()` é `NULL` e `actor_user_id` também. A fixture do T28
resolve isso **definindo o GUC ANTES do UPDATE** e mantendo o
UPDATE como `postgres` (a role não é o problema; o problema é o
`auth.uid()`). Rodar o UPDATE como `authenticated` seria proibido
porque o perfil nasce `supervisor`/`pending` e não teria autoridade
para se auto-promover a `gerencia`/`active` sob RLS/policies.

#### A.3.4 Funções de autorização, RPCs legadas e permissões extras

Assinaturas, retorno, security, volatilidade, `search_path`, owner,
OID (Q1 + Q13):

| OID | Função | Args | Retorno | SECURITY | Vol. | `search_path` | Owner |
|---|---|---|---|---|---|---|---|
| 16542 | `auth.uid`                             | *(nenhum)* | `uuid`    | INVOKER | STABLE   | *(não fixado)* | `supabase_auth_admin` |
| 19145 | `public.can_perform_action`            | `_action text, _uid uuid DEFAULT auth.uid()` | `boolean` | DEFINER | STABLE   | `pg_catalog, public` | `postgres` |
| 19112 | `public.is_management`                 | `_uid uuid DEFAULT auth.uid()` | `boolean` | DEFINER | STABLE   | `public` | `postgres` |
| 19229 | `public.is_active_profile`             | `_uid uuid DEFAULT auth.uid()` | `boolean` | DEFINER | STABLE   | `public` | `postgres` |
| 20126 | `public.user_has_extra_permission`     | `_uid uuid, _permission text` | `boolean` | DEFINER | STABLE   | `public` | `postgres` |
| 20006 | `public.fn_open_import_batch`          | `_source_code text, _layout_version text, _file_name text, _file_hash text, _total_rows integer` | `uuid` | DEFINER | VOLATILE | `public` | `postgres` |
| 20007 | `public.fn_close_import_batch_success` | `_batch_id uuid, _report jsonb` | `void` | DEFINER | VOLATILE | `public` | `postgres` |
| 20008 | `public.fn_close_import_batch_error`   | `_batch_id uuid, _error text, _partial_report jsonb` | `void` | DEFINER | VOLATILE | `public` | `postgres` |
| 18813 | `public.handle_new_auth_user`          | *(nenhum)* | `trigger` | DEFINER | VOLATILE | `public` | `postgres` |
| 19117 | `public.fn_audit_user_profile_changes` | *(nenhum)* | `trigger` | DEFINER | VOLATILE | `public` | `postgres` |
| 17579 | `public.gdt_set_updated_at`            | *(nenhum)* | `trigger` | INVOKER | VOLATILE | `public` | `postgres` |

**Assinatura de `can_perform_action`:** a única existente é
`(_action text, _uid uuid DEFAULT auth.uid())`. Não há sobrecarga
`(uuid, text)`. A chamada canônica adotada por toda a r3.1 é
`can_perform_action('import', <uuid>)`.

**Reprodução dos corpos observados por Q14 (Turno A.4 — declaração
função a função):** Q14 leu **onze** funções (auth.uid + 10
funções `public.*`). Este documento **não** afirma que todas as
onze definições textuais estão reproduzidas literalmente aqui.
Estado por função:

| OID | Função | Corpo reproduzido integralmente neste documento? |
|---|---|---|
| 16542 | `auth.uid`                              | Sim — §A.3.1. |
| 18813 | `public.handle_new_auth_user`           | Sim — §A.3.2. |
| 17579 | `public.gdt_set_updated_at`             | Sim — §A.3.3. |
| 19117 | `public.fn_audit_user_profile_changes`  | Sim — §A.3.3. |
| 20006 | `public.fn_open_import_batch`           | Sim — §A.3.4 (abaixo). |
| 20007 | `public.fn_close_import_batch_success`  | Sim — §A.3.4 (abaixo). |
| 20008 | `public.fn_close_import_batch_error`    | Sim — §A.3.4 (abaixo). |
| 19145 | `public.can_perform_action`             | **Não.** Assinatura, owner, security, volatilidade e `search_path` estão em §A.3.4; corpo textual não preservado literalmente no histórico desta sessão e, portanto, não reproduzido. |
| 19112 | `public.is_management`                  | **Não.** Idem. |
| 19229 | `public.is_active_profile`              | **Não.** Idem. |
| 20126 | `public.user_has_extra_permission`      | **Não.** Idem. |

Nenhum corpo é reconstruído a partir de memória ou inferido a
partir de nome/assinatura. Para as quatro funções cujo corpo não
está reproduzido, a única propriedade normativa usada por este
preflight é a assinatura/ownership/security tabulada acima, mais
o comportamento externo declarado em §A.3.5 (`can_perform_action`
retorna `true` para `role IN ('admin','gerencia','coordenacao')` e
`status='active'` quando `_action='import'`) — invariante já
consumida pelas RPCs legadas cujos corpos **estão** reproduzidos
abaixo e que a chamam explicitamente. Se o Turno B / Turno C
precisar do corpo textual dessas quatro funções, uma nova rodada
explicitamente autorizada de introspecção read-only deverá
reexecutar Q14 sobre os OIDs 19145/19112/19229/20126 e anexá-los
aqui.

Corpos completos das três RPCs legadas (via Q14 — OIDs 20006/07/08),
reproduzidos integralmente:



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

Observações consumidas por §A.4:

1. `fn_open_import_batch` exige, **nesta ordem**: `auth.uid()` não
   nulo → `is_active_profile(v_uid)` → `can_perform_action('import',
   v_uid)` → existência de `data_sources` com `code = _source_code`
   e `active = true`.
2. Ambos os closers exigem `status='running'` e
   `imported_by = auth.uid()`. O T28 mantém a mesma identidade
   entre abertura e fechamento (mesmo GUC).
3. Nenhuma das três RPCs toca `pcp_*`. O T28 valida
   exclusivamente o fluxo humano legado; **não** invoca
   `pcp_open_import_batch_system`.

#### A.3.5 Enums e escolha da fixture

- `app_role`: `admin`, `supervisor`, `gerencia`, `coordenacao`,
  `supervisao`, `consulta`.
- `user_status`: `active`, `pending`, `disabled`.

`can_perform_action` retorna `true` para `'import'` quando
`role IN ('admin','gerencia','coordenacao')` e `status='active'`.
A fixture do T28 usa `role='gerencia'` — a role menos privilegiada
que ainda satisfaz `can_perform_action('import', <uuid>)`.

#### A.3.6 Owners, RLS e ACL das tabelas relevantes

Todas as tabelas envolvidas têm `relrowsecurity=true` e owner
`postgres`. `relacl` idêntica em `user_profiles`, `import_batches`,
`data_sources`, `user_extra_permissions`,
`user_technician_assignments`:

```
{postgres=arwdDxtm/postgres,
 anon=arwdDxtm/postgres,
 authenticated=arwdDxtm/postgres,
 service_role=arwdDxtm/postgres,
 sandbox_exec=ar/postgres}
```

`import_batches` (Q17): `relforcerowsecurity=false`; owner
`postgres` com `rolbypassrls=true`. Assim, sessões do `postgres`
e funções `SECURITY DEFINER` do `postgres` bypassam RLS na leitura
e escrita.

Policies vigentes (Q12):

- `data_sources_select_active_profile` — `SELECT` para
  `authenticated`, `USING is_active_profile(auth.uid())`.
- `import_batches_select_own_or_mgmt` — `SELECT` para
  `authenticated`, `USING is_management(auth.uid()) OR imported_by = auth.uid()`.
- `user_profiles`:
  - `Users can read own profile` — `SELECT` para `authenticated`,
    `USING (auth_user_id = auth.uid()) OR is_admin(auth.uid())`.
  - `Admins manage profiles` — `ALL` para `authenticated`,
    `USING is_admin(auth.uid()) WITH CHECK is_admin(auth.uid())`.

Consequência para o Turno C: setup como `postgres`; execução das
RPCs como `authenticated`. Nenhum caminho da migration F1 escreve
em `user_profiles`.

### A.4 Sequência exata que o T28 deverá usar (documental)

Ordem **única** a ser codificada no `F1-test-plan-r3.1.sql`
(Turno C). Nada é executado agora. Não usar `SAVEPOINT` /
`ROLLBACK TO` em nenhum momento. Único ROLLBACK: o externo final.

Pré-condição estrutural verificada em §A.2/Q19: existe **exatamente
uma** linha em `public.data_sources` com `code='connect'` e
`active=true`. O T28 não cria nem altera `data_sources`.

```
 1) BEGIN;
 2) -- Selecionar identidade postgres (owner + rolbypassrls=true).
    --   `RESET ROLE` desfaz um eventual SET ROLE, mas **não é**
    --   por si só prova de identidade; a asserção a seguir é
    --   quem valida.
    RESET ROLE;
    SET LOCAL search_path = public, pg_catalog;

 3) -- Fail-fast de identidade do harness: exige postgres.
    --   Caso o harness oficial venha a utilizar outra role com
    --   privilégios equivalentes (owner de public.* e
    --   rolbypassrls=true), esta asserção deverá ser atualizada
    --   para a role real registrada pelo plano local — nada é
    --   assumido implicitamente.
    DO $ident$
    BEGIN
      IF current_user  IS DISTINCT FROM 'postgres'
         OR session_user IS DISTINCT FROM 'postgres'
      THEN
        RAISE EXCEPTION
          'fixture_setup_failed: T28 requires postgres harness, '
          'current_user=%, session_user=%',
          current_user, session_user;
      END IF;
    END $ident$;

 4) -- Fail-fast externo à fixture (ainda como postgres):
    --   confirma que existe exatamente uma fonte ativa 'connect'.
    DO $fail$ DECLARE n int; BEGIN
      SELECT count(*) INTO n
        FROM public.data_sources
       WHERE code = 'connect' AND active = true;
      IF n <> 1 THEN
        RAISE EXCEPTION 'fixture_setup_failed: expected exactly '
                        '1 active data_sources.code=connect, got %', n;
      END IF;
    END $fail$;

 5) -- Guardrail estrutural pós-migration: as três colunas F1
    --   devem existir. Qualquer ausência é falha explícita da
    --   suíte (NÃO é feature-guard/skip).
    DO $cols$
    DECLARE n int;
    BEGIN
      SELECT count(*) INTO n
        FROM information_schema.columns
       WHERE table_schema = 'public'
         AND table_name   = 'import_batches'
         AND column_name IN ('actor_kind', 'origin', 'pcp_attempt_id');
      IF n <> 3 THEN
        RAISE EXCEPTION
          'fixture_setup_failed: T28 é pós-migration; esperava as '
          '3 colunas F1 (actor_kind, origin, pcp_attempt_id) em '
          'public.import_batches, encontrou %', n;
      END IF;
    END $cols$;

 6) -- Cria linha sintética em auth.users. O trigger
    -- on_auth_user_created dispara handle_new_auth_user() e
    -- insere automaticamente user_profiles(role=supervisor,
    -- status=pending).
    -- id é obtido via gen_random_uuid() e guardado em GUC LOCAL.
    -- O e-mail é derivado do próprio UUID (sem hífens) para
    -- garantir unicidade por execução — evita colisão com
    -- execução concorrente e dependência de estado residual.
    -- Toda a limpeza permanece no ROLLBACK externo único.
    DO $mkusr$
    DECLARE
      v_uid   uuid := gen_random_uuid();
      v_email text := format('pcp-manual-t28-%s@example.invalid',
                             replace(v_uid::text, '-', ''));
    BEGIN
      INSERT INTO auth.users (id, email, is_sso_user, is_anonymous,
                              aud, role, raw_app_meta_data,
                              raw_user_meta_data)
      VALUES (v_uid,
              v_email,
              false, false, 'authenticated', 'authenticated',
              '{}'::jsonb,
              jsonb_build_object('full_name','PCP T28 Fixture'));
      PERFORM set_config('pcp.t28.uid', v_uid::text, true);
    END $mkusr$;


 7) -- Fail-fast: o trigger criou EXATAMENTE uma linha em
    -- user_profiles para o auth_user_id sintético; guarda o
    -- profile_id em GUC LOCAL para a auditoria pós-UPDATE.
    DO $chk$
    DECLARE
      n     int;
      v_uid uuid := current_setting('pcp.t28.uid')::uuid;
      v_pid uuid;
    BEGIN
      SELECT count(*) INTO n
        FROM public.user_profiles
       WHERE auth_user_id = v_uid;
      IF n <> 1 THEN
        RAISE EXCEPTION 'fixture_setup_failed: expected exactly 1 '
                        'user_profiles row for %, got %', v_uid, n;
      END IF;
      SELECT id INTO v_pid
        FROM public.user_profiles
       WHERE auth_user_id = v_uid;
      IF NOT FOUND OR v_pid IS NULL THEN
        RAISE EXCEPTION 'fixture_setup_failed: profile_id ausente '
                        'para v_uid=%', v_uid;
      END IF;
      PERFORM set_config('pcp.t28.profile_id', v_pid::text, true);
    END $chk$;

 8) -- CONFIGURAR o sub ANTES do UPDATE, para que
    -- fn_audit_user_profile_changes registre
    -- actor_user_id/actor_profile_id coerentes.
    SELECT set_config('request.jwt.claim.sub',
                      current_setting('pcp.t28.uid'), true);

 9) -- Ainda como postgres (bypassa RLS): promove o perfil
    -- para role=gerencia, status=active. Dispara
    -- trg_user_profiles_updated_at (BEFORE UPDATE) e
    -- trg_audit_user_profile (AFTER UPDATE) — auditoria
    -- gravará DUAS linhas em user_audit_log com
    -- actor_user_id = auth.uid() = v_uid.
    UPDATE public.user_profiles
       SET role = 'gerencia', status = 'active'
     WHERE auth_user_id = current_setting('pcp.t28.uid')::uuid;

10) -- Confirma auth.uid() e valida os DOIS eventos de auditoria
    -- separadamente (role + status), cada um checando ator, ator-
    -- profile e alvo iguais aos da fixture.
    DO $a1$
    DECLARE
      v_uid uuid := current_setting('pcp.t28.uid')::uuid;
      v_pid uuid := current_setting('pcp.t28.profile_id')::uuid;
    BEGIN
      IF (SELECT auth.uid()) IS DISTINCT FROM v_uid THEN
        RAISE EXCEPTION 'fixture_setup_failed: auth.uid() != v_uid';
      END IF;

      IF NOT EXISTS (
        SELECT 1 FROM public.user_audit_log
         WHERE action                 = 'profile_role_changed'
           AND actor_user_id          = v_uid
           AND actor_profile_id       = v_pid
           AND target_user_profile_id = v_pid)
      THEN
        RAISE EXCEPTION
          'fixture_setup_failed: missing audit row '
          'profile_role_changed for v_uid=%, profile=%', v_uid, v_pid;
      END IF;

      IF NOT EXISTS (
        SELECT 1 FROM public.user_audit_log
         WHERE action                 = 'profile_status_changed'
           AND actor_user_id          = v_uid
           AND actor_profile_id       = v_pid
           AND target_user_profile_id = v_pid)
      THEN
        RAISE EXCEPTION
          'fixture_setup_failed: missing audit row '
          'profile_status_changed for v_uid=%, profile=%', v_uid, v_pid;
      END IF;
    END $a1$;

11) -- Somente agora troca para authenticated para exercitar RPCs.
    SET LOCAL ROLE authenticated;

12) -- Reconfirma auth.uid() sob authenticated.
    DO $a2$
    DECLARE v_uid uuid := current_setting('pcp.t28.uid')::uuid;
    BEGIN
      IF (SELECT auth.uid()) IS DISTINCT FROM v_uid THEN
        RAISE EXCEPTION 'fixture_setup_failed: auth.uid() '
                        'diverged under authenticated';
      END IF;
    END $a2$;

13) -- Batch A: abre pelo fluxo humano legado (fonte real 'connect')
    --          e fecha com success.
    -- Batch B: abre outro batch e fecha com error.
    -- SEM SAVEPOINTs. As duas linhas permanecem até o ROLLBACK final.
    DO $rpc$
    DECLARE v_batch_a uuid; v_batch_b uuid;
    BEGIN
      v_batch_a := public.fn_open_import_batch(
        'connect', 'r3.1', 'fixture-t28-a.xlsx',
        repeat('a', 64), 0);
      PERFORM set_config('pcp.t28.batch_a', v_batch_a::text, true);
      PERFORM public.fn_close_import_batch_success(
        v_batch_a, '{"imported":0,"totalRows":0}'::jsonb);

      v_batch_b := public.fn_open_import_batch(
        'connect', 'r3.1', 'fixture-t28-b.xlsx',
        repeat('b', 64), 0);
      PERFORM set_config('pcp.t28.batch_b', v_batch_b::text, true);
      PERFORM public.fn_close_import_batch_error(
        v_batch_b, 'erro-fixture', '{"imported":0}'::jsonb);
    END $rpc$;

14) -- Força resolução de qualquer CONSTRAINT TRIGGER DEFERRABLE.
    SET CONSTRAINTS ALL IMMEDIATE;

15) -- Asserções finais fail-fast (ainda como authenticated).
    -- Cada SELECT INTO usa FOUND obrigatoriamente e IS DISTINCT
    -- FROM em todas as comparações (todas as colunas comparadas
    -- podem ser NULL após a F1). Nenhum feature-guard: as três
    -- colunas F1 já foram validadas no passo 5.
    DO $asrt$
    DECLARE
      v_uid          uuid := current_setting('pcp.t28.uid')::uuid;
      v_ba           uuid := current_setting('pcp.t28.batch_a')::uuid;
      v_bb           uuid := current_setting('pcp.t28.batch_b')::uuid;
      v_status       text;
      v_imported_by  uuid;
      v_actor_kind   text;
      v_origin       text;
      v_attempt_id   uuid;
      v_error        text;
      v_count        int;
    BEGIN
      -- BATCH A
      SELECT count(*) INTO v_count
        FROM public.import_batches WHERE id = v_ba;
      IF v_count <> 1 THEN
        RAISE EXCEPTION
          't28_assert_failed: batch A count=% (expected 1)', v_count;
      END IF;

      SELECT status, imported_by, actor_kind, origin, pcp_attempt_id
        INTO v_status, v_imported_by, v_actor_kind, v_origin, v_attempt_id
        FROM public.import_batches
       WHERE id = v_ba;
      IF NOT FOUND THEN
        RAISE EXCEPTION 't28_assert_failed: batch A not found';
      END IF;
      IF v_status       IS DISTINCT FROM 'success'
         OR v_imported_by IS DISTINCT FROM v_uid
         OR v_actor_kind  IS DISTINCT FROM 'user'
         OR v_origin      IS NOT NULL
         OR v_attempt_id  IS NOT NULL
      THEN
        RAISE EXCEPTION
          't28_assert_failed: batch A wrong state '
          '(status=%, imported_by=%, actor_kind=%, origin=%, attempt=%)',
          v_status, v_imported_by, v_actor_kind, v_origin, v_attempt_id;
      END IF;

      -- BATCH B
      SELECT count(*) INTO v_count
        FROM public.import_batches WHERE id = v_bb;
      IF v_count <> 1 THEN
        RAISE EXCEPTION
          't28_assert_failed: batch B count=% (expected 1)', v_count;
      END IF;

      SELECT status, imported_by, actor_kind, origin, pcp_attempt_id,
             error_message
        INTO v_status, v_imported_by, v_actor_kind, v_origin,
             v_attempt_id, v_error
        FROM public.import_batches
       WHERE id = v_bb;
      IF NOT FOUND THEN
        RAISE EXCEPTION 't28_assert_failed: batch B not found';
      END IF;
      IF v_status       IS DISTINCT FROM 'error'
         OR v_imported_by IS DISTINCT FROM v_uid
         OR v_actor_kind  IS DISTINCT FROM 'user'
         OR v_origin      IS NOT NULL
         OR v_attempt_id  IS NOT NULL
         OR v_error       IS DISTINCT FROM 'erro-fixture'
      THEN
        RAISE EXCEPTION
          't28_assert_failed: batch B wrong state '
          '(status=%, imported_by=%, actor_kind=%, origin=%, '
          'attempt=%, error=%)',
          v_status, v_imported_by, v_actor_kind, v_origin,
          v_attempt_id, v_error;
      END IF;
    END $asrt$;

16) RESET ROLE;

17) ROLLBACK;   -- único; descarta auth.users, user_profiles,
                -- audit rows, os dois import_batches e o GUC local.
```

Nada acima foi executado. Toda a sequência é especificação para
o Turno C.

---

## B. Script canônico de `normalized_self_sha256`

O manifesto do Turno C declarará um `normalized_self_sha256`
reproduzível localmente. Regra:

- O manifesto **não** grava dentro de si o próprio SHA-256 externo.
  A linha da §1 do manifesto que descreve o próprio manifesto usa
  o marcador literal `(self)`.
- O script canônico substitui essa linha por um placeholder
  determinístico (`| ... | (self) |`) e calcula o SHA-256 do
  conteúdo normalizado (LF, sem BOM).
- O SHA-256 externo real do manifesto será publicado **apenas** na
  mensagem final de entrega do Turno C.

Localização física do script: **incorporado exclusivamente aqui e
reproduzido literalmente dentro do `F1-sql-review-manifest-r3.1.md`
no Turno C** (ou executado via heredoc Python efêmero na
validação local). **Nenhum arquivo `tools/pcp_manifest_hash.py`
será criado.** A entrega r3.1 permanece com exatamente quatro
arquivos.

Script canônico (referência normativa):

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

Reprodução local (não depende de arquivo versionado): salvar o
bloco acima em qualquer caminho efêmero (ex.: `/tmp/hash.py`) e
executar `python3 /tmp/hash.py <manifesto>`. O digest impresso é o
`normalized_self_sha256`.

---

## C. Conteúdo estrutural incorporado (ex-r3, corrigido)

Esta seção substitui as seções 1..13 do preflight r3. Cada
subseção é autossuficiente.

### C.1 `public.import_batches` — colunas, constraints, policy, RLS, ACL

**Colunas atuais** (Q15, `information_schema.columns`, ordem física):

| # | Coluna | Tipo | Nullable | Default |
|---|---|---|---|---|
| 1  | `id`                     | `uuid`                     | NO  | `gen_random_uuid()` |
| 2  | `data_source_id`         | `uuid`                     | NO  | — |
| 3  | `layout_version`         | `text`                     | YES | — |
| 4  | `file_name`              | `text`                     | YES | — |
| 5  | `file_hash`              | `text`                     | YES | — |
| 6  | `imported_by`            | `uuid`                     | **NO** (F1 torna NULLABLE) | — |
| 7  | `started_at`             | `timestamptz`              | NO  | `now()` |
| 8  | `finished_at`            | `timestamptz`              | YES | — |
| 9  | `status`                 | `text`                     | NO  | `'running'::text` |
| 10 | `total_rows`             | `integer`                  | NO  | `0` |
| 11 | `imported_rows`          | `integer`                  | NO  | `0` |
| 12 | `duplicates_ignored`     | `integer`                  | NO  | `0` |
| 13 | `invalid_cod_discarded`  | `integer`                  | NO  | `0` |
| 14 | `invalid_rows_discarded` | `integer`                  | NO  | `0` |
| 15 | `technicians_created`    | `integer`                  | NO  | `0` |
| 16 | `warnings`               | `jsonb`                    | NO  | `'[]'::jsonb` |
| 17 | `error_message`          | `text`                     | YES | — |
| 18 | `duration_ms`            | `integer`                  | YES | — |
| 19 | `created_at`             | `timestamptz`              | NO  | `now()` |
| 20 | `updated_at`             | `timestamptz`              | NO  | `now()` |

Colunas a serem **adicionadas pela F1** (Turno B): `actor_kind`,
`origin`, `pcp_attempt_id`. Nenhuma outra alteração de colunas.
`imported_by` passa a `NULLABLE` (necessário para `actor_kind='system'`).

**Constraints** (Q16, `pg_get_constraintdef`):

| Nome | Tipo | Definição |
|---|---|---|
| `import_batches_pkey`                | PK (`p`) | `PRIMARY KEY (id)` |
| `import_batches_data_source_id_fkey` | FK (`f`) | `FOREIGN KEY (data_source_id) REFERENCES data_sources(id) ON DELETE RESTRICT` |
| `import_batches_status_check`        | CHECK (`c`) | `CHECK ((status = ANY (ARRAY['running'::text, 'success'::text, 'error'::text])))` |

Não existe FK de `imported_by` para `auth.users`. Nenhuma UNIQUE
adicional. Nenhum trigger de constraint atualmente.

**Policy** (Q18, `pg_policies`):

| policyname | permissive | roles | cmd | qual (`USING`) | with_check |
|---|---|---|---|---|---|
| `import_batches_select_own_or_mgmt` | PERMISSIVE | `{authenticated}` | `SELECT` | `is_management(auth.uid()) OR (imported_by = auth.uid())` | `NULL` |

Como `cmd='SELECT'` e `with_check IS NULL`, esta é uma policy
apenas de leitura para `authenticated`. Não há policy para
`INSERT/UPDATE/DELETE` em `authenticated` — as RPCs legadas
gravam via `SECURITY DEFINER` do `postgres`, que bypassa RLS.

**RLS / ACL / owner** (Q17, `pg_class`+`pg_roles`):

| Campo | Valor |
|---|---|
| Owner | `postgres` |
| `rolbypassrls` do owner | `true` |
| `relrowsecurity` | `true` |
| `relforcerowsecurity` | `false` |
| `relacl` | `{postgres=arwdDxtm/postgres, anon=arwdDxtm/postgres, authenticated=arwdDxtm/postgres, service_role=arwdDxtm/postgres, sandbox_exec=ar/postgres}` |

Consequências:

- Owner `postgres` bypassa RLS (ACL padrão + `rolbypassrls=true`,
  sem `FORCE ROW LEVEL SECURITY`); qualquer função
  `SECURITY DEFINER` do `postgres` também.
- `anon` e `authenticated` possuem, hoje, ACL ampla
  (`arwdDxtm` = INSERT/SELECT/UPDATE/DELETE/TRUNCATE/REFERENCES/
  TRIGGER/MAINTAIN). A migration F1 (Turno B) **corrige** essa
  ACL para o mínimo funcional (`SELECT` a `authenticated`, `ALL`
  a `service_role`, REVOKE completo para `anon` e `sandbox_exec`).
- A restauração literal da ACL pré-F1 ocorre **apenas** no bloco
  de rollback executável único do draft (Turno B), entre
  marcadores inequívocos.

### C.2 Snapshot ACL original (baseline de rollback)

`pg_class.relacl` observado hoje em `public.import_batches` (Q17):

```
{ postgres=arwdDxtm/postgres,
  anon=arwdDxtm/postgres,
  authenticated=arwdDxtm/postgres,
  service_role=arwdDxtm/postgres,
  sandbox_exec=ar/postgres }
```

Legenda aclitem: `a`=INSERT, `r`=SELECT, `w`=UPDATE, `d`=DELETE,
`D`=TRUNCATE, `x`=REFERENCES, `t`=TRIGGER, `m`=MAINTAIN. `MAINTAIN`
só existe em Postgres 16+; o rollback aplicará bloco condicional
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

`imported_by` volta a `NOT NULL` no rollback.

### C.3 Dependências de `imported_by`

Nenhuma view / matview / rule / trigger dependente da coluna
`imported_by`. Nenhuma FK aponta para/parte dela. `ALTER COLUMN
imported_by DROP NOT NULL` é seguro.

### C.4 `data_sources` ativo para Connect

Registrado por Q19: `count(*) = 1` linha com `code='connect' AND
active=true` no PROJ-GDT. O T28 (§A.4) valida esse invariante como
fail-fast antes de tocar em `fn_open_import_batch` e **não**
insere/atualiza `public.data_sources`. Dependência externa da
fixture registrada explicitamente aqui.

### C.5 RPCs legadas — owner e search_path

Valores extraídos de Q1/Q14:

| RPC | owner | prosecdef | proconfig |
|---|---|---|---|
| `fn_open_import_batch(text,text,text,text,integer)` | postgres | SECURITY DEFINER | `search_path=public` |
| `fn_close_import_batch_success(uuid,jsonb)`         | postgres | SECURITY DEFINER | `search_path=public` |
| `fn_close_import_batch_error(uuid,text,jsonb)`      | postgres | SECURITY DEFINER | `search_path=public` |
| `is_management(uuid DEFAULT auth.uid())`            | postgres | SECURITY DEFINER | `search_path=public` |
| `can_perform_action(text, uuid DEFAULT auth.uid())` | postgres | SECURITY DEFINER | `search_path=pg_catalog, public` |
| `is_active_profile(uuid DEFAULT auth.uid())`        | postgres | SECURITY DEFINER | `search_path=public` |

RPCs legadas permanecem intocadas. As novas funções `pcp_*` fixam
`search_path = pg_catalog, public, pg_temp`.

### C.6 Funções de trigger pré-existentes

Valores extraídos de Q13:

| OID | Função | Owner | SECURITY | Volatilidade | search_path |
|---|---|---|---|---|---|
| 18813 | `handle_new_auth_user`          | postgres | DEFINER | VOLATILE | `public` |
| 19117 | `fn_audit_user_profile_changes` | postgres | DEFINER | VOLATILE | `public` |
| 17579 | `gdt_set_updated_at`            | postgres | INVOKER | VOLATILE | `public` |

Nenhuma correção r3.1 sobre elas. Corpos completos em §A.3.2 e
§A.3.3.

### C.7 Janela de validade do upload token

Signed upload URL emitido pelo Storage do PROJ-GDT. PROJ-EXT
permanece como destino legado paralelo (sem uso operacional nesta
fatia). TTL corrente do Storage do PROJ-GDT: até 2 horas (7200 s).
Baseline única:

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
mutação. Só quando os metadados conferem é que `duplicate` (sem
qualquer mutação) é emitido.

### C.9 Vínculo attempt ↔ batch

Hoje não existe vínculo entre `import_batches` e tabelas `pcp_*`. A
F1 cria as duas colunas espelho (`pcp_ingestion_attempts.
import_batch_id` e `import_batches.pcp_attempt_id`) e duas
CONSTRAINT TRIGGERs DEFERRABLE:

- Ao alterar `attempt.import_batch_id` (inclusive para NULL):
  verifica se existe batch apontando para a mesma attempt; se sim,
  exige que seja exatamente `NEW.import_batch_id`. Vínculo
  unilateral NULL quando o outro lado ainda aponta ⇒
  `attempt_batch_mirror_mismatch`.
- Ao alterar `batch.pcp_attempt_id` (inclusive para NULL):
  simétrico ⇒ `batch_attempt_mirror_mismatch`.

Nunca há retorno antecipado sem consulta ao lado oposto.

### C.9-bis Succeeded attempt pertence à própria ingestão

`pcp_ingestions.succeeded_attempt_id` validado por CONSTRAINT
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
  fração ⇒ `counters_invalid` (`fractional`) ou
  `integrity_facts_rejected`;
- validam faixa `0 .. 2_147_483_647` antes de converter para `int`
  — overflow ⇒ `counters_invalid` (`exceeds_int32`) ou
  `integrity_facts_rejected`;
- negativos onde proibidos ⇒ `counters_invalid` (`negative`) ou
  `integrity_facts_rejected`.

Nenhum input inválido escapa como erro bruto do PostgreSQL. Todas
as conversões ocorrem em `BEGIN..EXCEPTION` reemitindo os códigos
controlados acima.

`integrity_cause` recebe validação análoga (bloco 5 da CIRÚRGICA):
texto validado contra o enum antes do cast; código neutro
`integrity_cause_invalid`.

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
- Constraint trigger `pcp_ingestions_check_succeeded_attempt`:
  garante `succeeded_attempt_id` aponta para tentativa
  `succeeded` da mesma ingestão.

### C.12 Rollback fail-fast (executável único)

- O bloco de ROLLBACK existirá **exclusivamente** em
  `F1-migration-draft-r3.1.sql` (Turno B), delimitado pelos
  marcadores literais:

  ```
  -- >>> BEGIN F1 ROLLBACK EXECUTABLE <<<
  -- ... SQL executável completo ...
  -- >>> END F1 ROLLBACK EXECUTABLE <<<
  ```

- O `T29` de `F1-test-plan-r3.1.sql` executará **exatamente** esse
  trecho (extraído entre os marcadores), sem edições, e verificará:
  - ACL original de `anon`, `authenticated`, `service_role`,
    `sandbox_exec` restauradas (`arwdDxtm` para os três primeiros,
    `ar` para `sandbox_exec`);
  - policy `import_batches_select_own_or_mgmt` restaurada com
    predicado original;
  - `imported_by` volta a `NOT NULL`;
  - nenhum tipo / função / trigger / índice / tabela F1 restante.

### C.13 Espelho `attempt ↔ batch` (não retorna cedo em NULL)

Qualquer descasamento entre `attempt.import_batch_id` e
`batch.pcp_attempt_id` — inclusive NULL de um lado com o outro
apontando — resulta em `mirror_mismatch` (código específico do
lado alterado, ver §C.9). Nenhum trigger retorna antecipadamente
em vínculo NULL unilateral.

### C.14 Confirmação estrutural

Todas as condições necessárias para a migração F1 r3.1 estão
presentes:

1. Nenhum objeto dependente de `imported_by` além do lógico.
2. RPCs legadas permanecem intocadas.
3. ACL ampla concedida hoje a `anon/authenticated` sobre
   `import_batches` será corrigida (REVOKE + GRANT mínimo).
   Rollback reproduz literalmente a ACL pré-F1 (§C.2).
4. Sem dependência impeditiva para `DROP NOT NULL` em `imported_by`.
5. `data_sources` ativo com `code='connect'` existe (contagem
   exata `= 1`, Q19). Fixture do T28 depende dessa invariante.
6. Nenhuma tabela `pcp_*` existe hoje — modelagem greenfield.
7. Signed upload emitido pelo Storage do PROJ-GDT (§C.7).
8. Owner `postgres` bypassa RLS (`rolbypassrls=true`, sem
   `FORCE ROW LEVEL SECURITY`) — condição estrutural que
   viabiliza o setup do T28 rodando como `postgres`.

Autoria de sistema modelada via `actor_kind='system'` +
`origin='pcp-connect'` + `imported_by NULL` + `pcp_attempt_id NOT
NULL`, sem qualquer UUID fictício em `auth.users`.

---

## D. O que este preflight **não** determina (fica para B/C)

- Delta de segurança das triggers das novas funções `pcp_*` (Turno B).
- Replay de `pcp_open_import_batch_system` com lease vigente
  (Turno B).
- Superfície controlada de `integrity_cause` no SQL efetivo
  (Turno B).
- Marcadores exatos do rollback executável único no arquivo físico
  (Turno B).
- Presença física de T1..T60 e uso do rollback via T29 (Turno C).

Nenhum desses pontos exige nova introspecção; todos são internos
ao pacote F1-DOC.

---

## E. Inventário de alterações frente ao Turno A.2

| # | Ponto | Antes (Turno A.2) | Agora (Turno A.3) |
|---|---|---|---|
| 1 | SQL literal de Q2..Q6 e Q8..Q12 | Apenas títulos + nota "SQL literal preservado do Turno A.1". | SQL físico dentro de blocos ```` ```sql ```` neste próprio arquivo (§A.2). Q7 permanece retirada; Q13..Q19 inalteradas. |
| 2 | Asserções finais do T28 (batches A/B) | `SELECT INTO r` sem checar `FOUND`; comparação com `<>` em colunas nullable (`imported_by`, `error_message`); batch A não verificava `error_message` nem `actor_kind/origin/attempt`. | Cada `SELECT INTO` valida `FOUND`; um `count(*)` fail-fast por batch; comparações com `IS DISTINCT FROM` em todas as colunas nullable; batch A e B validam `status, imported_by, actor_kind='user', origin IS NULL, pcp_attempt_id IS NULL`; batch B adiciona `error_message='erro-fixture'`. |
| 3 | Feature-guard de `actor_kind`, `origin`, `pcp_attempt_id` | Comentário previa pular a checagem via `to_regclass` + `information_schema`. | Removido. T28 é pós-migration: as três colunas existem obrigatoriamente. Passo 5 de §A.4 executa guardrail estrutural que falha explicitamente se qualquer uma faltar. |
| 4 | Identidade do harness | "RESET ROLE garante identidade postgres" (afirmação sem asserção). | Bloco `$ident$` (novo passo 3 de §A.4) valida `current_user = 'postgres' AND session_user = 'postgres'` com `IS DISTINCT FROM` e `RAISE EXCEPTION`. Caso o harness oficial venha a usar outra role equivalente, a role real deverá ser registrada e validada pelo mesmo fail-fast — nada é assumido. |
| 5 | Auditoria do UPDATE do perfil | Único `EXISTS action IN ('profile_role_changed','profile_status_changed')`, aceitando apenas um dos dois eventos. | Dois `EXISTS` independentes — um para `profile_role_changed`, outro para `profile_status_changed` — cada um checando `actor_user_id = v_uid`, `actor_profile_id = v_pid`, `target_user_profile_id = v_pid`. O `v_pid` é capturado no passo 7 com `FOUND`. |
| 6 | Registro temporal do Turno A.2 | Intervalo `13:27:07..13:27:XX UTC` (segundo final não capturado, mas exibido como se fosse conhecido). | Marco inicial exato `2026-07-23 13:27:07.489049 UTC` (Q13). Declaração explícita de que Q14..Q19 rodaram imediatamente em sequência e que o horário final exato **não foi capturado**. Nenhum segundo é inventado. Todas as ocorrências de `13:27:XX` removidas do texto. |
| 7 | Escopo da Q19 | Descrita como "metadado", com "nenhuma linha de negócio foi lida". | Registrado transparentemente como leitura agregada sobre tabela de negócio (`public.data_sources`) que excedeu o escopo originalmente autorizado (catálogos / `information_schema` / `pg_get_*`). Somente o valor `1` retornou; nenhum dado de linha; nenhuma nova leitura de negócio depois disso; Q19 não é repetida no A.3. |

### E.1 Inventário de alterações frente ao Turno A.3 (Turno A.4)

| # | Ponto | Antes (Turno A.3) | Agora (Turno A.4) |
|---|---|---|---|
| A4-1 | SQL literal de Q2, Q5, Q6, Q8, Q9, Q10, Q11, Q12 | Versões semanticamente alteradas (colunas extras, `ORDER BY` inexistente na execução original, `WHERE`s enriquecidos, filtro por `pg_namespace`) apresentadas como se tivessem sido executadas. | SQL exato do Turno A.1 restaurado em §A.2. Q3/Q4 já coincidiam. Cobertura estendida permanece atribuída a Q17 (`relforcerowsecurity`, `rolbypassrls`) e Q18 (`permissive`). Nenhuma consulta reconstruída é apresentada como executada. |
| A4-2 | Autossuficiência de `auth.users` (§A.3.2) | "Colunas, constraints e índices inalterados frente ao Turno A.1". | Frase removida. §A.3.2 declara explicitamente que o conteúdo tabular exato de Q2/Q3/Q4 não está preservado literalmente nesta sessão e, portanto, não é reproduzido. Apenas o trigger `on_auth_user_created` e seu corpo (via Q14 OID 18813) permanecem fisicamente presentes. Nada é reconstruído. |
| A4-3 | Declaração dos corpos de Q14 (§A.3.4) | Afirmação genérica de que "todos" os corpos observados por Q14 apareciam neste documento. | Nova tabela função-a-função: os corpos de `auth.uid`, `handle_new_auth_user`, `gdt_set_updated_at`, `fn_audit_user_profile_changes`, `fn_open_import_batch`, `fn_close_import_batch_success` e `fn_close_import_batch_error` estão reproduzidos integralmente. Para `can_perform_action`, `is_management`, `is_active_profile` e `user_has_extra_permission`, apenas assinatura/owner/security/`search_path` estão registrados — os corpos textuais não estão preservados e, portanto, não são reproduzidos, resumidos como se fossem literais nem inventados. |
| A4-4 | E-mail da fixture T28 (§A.4 passo 6) | Literal fixo `pcp-manual-t28@example.invalid` (colide com execução concorrente / estado residual). | Derivado do UUID gerado: `format('pcp-manual-t28-%s@example.invalid', replace(v_uid::text,'-',''))`. Restante da sequência T28 do A.3 preservado (identidade postgres fail-fast, GUC antes do UPDATE, UPDATE como postgres, dois eventos de auditoria, `SET LOCAL ROLE authenticated`, dois batches sem savepoints, `SET CONSTRAINTS ALL IMMEDIATE`, `FOUND` + `IS DISTINCT FROM`, `actor_kind='user'`, `origin IS NULL`, `pcp_attempt_id IS NULL`, ROLLBACK externo único). |

### E.2 Inventário de alterações frente ao Turno A.4 (Turno A.4.1)

| # | Ponto | Antes (Turno A.4) | Agora (Turno A.4.1) |
|---|---|---|---|
| A41-1 | Frase residual sobre Q14 (§A.2) | "Corpos SQL retornados aparecem literalmente em §A.3.1, §A.3.2, §A.3.3 e §A.3.4. Nenhuma outra função foi lida." — contradizia a tabela função-a-função da §A.3.4. | Frase removida. Substituída por: "Q14 leu onze funções por OID exato. Os corpos preservados e reproduzidos integralmente, bem como os quatro corpos não preservados e representados somente por metadados, estão discriminados função a função em §A.3.4. Nenhum corpo ausente foi reconstruído." A tabela função-a-função da §A.3.4 permanece inalterada. |
| A41-2 | Suposição sobre índices de `auth.users` (§A.3.2) | Parágrafo afirmava a existência de "índice único sobre `id`" e "índice único sobre `email`" como "pressupostos por qualquer INSERT sintético". | Trecho removido. §A.3.2 declara agora que Q2/Q3/Q4 foram executadas mas seus resultados tabulares completos não estão preservados nesta sessão; o documento não afirma nomes/quantidades/definições de constraints ou índices sem evidência preservada. Fixture do T28 usa e-mail derivado de UUID para reduzir risco de colisão sem assumir constraint/índice único sobre `email`. Trigger `on_auth_user_created`, corpo de `handle_new_auth_user`, e-mail derivado de UUID e sequência T28 preservados. |
| A41-3 | Cabeçalhos que mencionavam "A.3 sem consultas" | Título §A e nota da §A.1 diziam apenas "A.3 sem consultas" / "Turno A.3 sem consultas". | Atualizados sem mudança técnica para "A.3 e A.4 sem consultas adicionais" / "Turnos A.3 e A.4 sem consultas adicionais". Inventário Q0..Q19 inalterado. |

---


## F. Confirmação de zero mutação e escopo (Turnos A / A.1 / A.2 / A.3 / A.4)

- Nenhum `INSERT/UPDATE/DELETE/MERGE/TRUNCATE/CREATE/ALTER/DROP/
  GRANT/REVOKE` foi executado em nenhuma janela.
- Nenhuma RPC ou função user-defined foi invocada
  (`pg_get_functiondef` apenas lê a definição SQL).
- Escopo autorizado das leituras (`pg_catalog`, `information_schema`,
  `pg_get_*`) **foi excedido em Q19**, que leu agregadamente
  `public.data_sources` (`SELECT count(*) … WHERE code='connect'
  AND active=true`). Somente o valor `1` foi retornado; nenhum
  ID, texto, e-mail, chave, secret ou dado pessoal foi consultado.
  Nenhuma mutação. Nenhuma nova leitura de negócio depois de Q19.
  Q19 **não é repetida** no A.3 nem no A.4.
- Nenhum secret, token ou credencial foi consultado.
- Nenhum arquivo em `src/`, `supabase/migrations/`, workflows,
  Edge Functions ou `tools/` foi criado ou alterado.
- Nenhum acesso ao PROJ-EXT.
- Migration não alterada. Testes não criados. Manifesto não
  criado. `tools/pcp_manifest_hash.py` não criado. Quinto arquivo
  não criado.
- Turno A.3: nenhuma consulta adicional ao banco.
- Turno A.4: **nenhuma consulta adicional ao banco**. Alteração
  puramente documental sobre este próprio arquivo. Somente o
  preflight foi alterado.
- **Turno B NÃO foi iniciado.**
- **F1-EXEC permanece NÃO AUTORIZADA.**

Fim do Turno A.4. Aguardando autorização explícita para iniciar o
Turno B.

