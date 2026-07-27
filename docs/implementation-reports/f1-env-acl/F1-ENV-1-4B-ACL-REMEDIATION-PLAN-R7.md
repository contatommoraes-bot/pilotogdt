# F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R7 — RELATÓRIO

> **Natureza:** exclusivamente documental.
> **Artefatos propostos, não executados:**
> `docs/implementation-reports/f1-env-acl/acl-remediation-r7.sql`
> `docs/implementation-reports/f1-env-acl/run-acl-remediation-r7.sh`
> **Nesta entrega:** zero SQL executado · zero `psql` executado · zero conexão nova ·
> zero coleta read-only · zero acesso à produção · zero migration 38+ · zero F1 ·
> migration 37 aplicada e **não congelada** por esta tarefa.
> A entrega da R7 **não autoriza execução** e será auditada integralmente.

---

## 1. Changelog R6 → R7

| # | Bloqueador R6 | Correção na R7 |
|---|---------------|----------------|
| 1 | Gate textual `grep -Eiq '^\s*(BEGIN\|COMMIT\|ROLLBACK\|SAVEPOINT)\b'` produzia **falso positivo** sobre os `BEGIN` de PL/pgSQL do próprio SQL, tornando o wrapper inexecutável | Gate textual **removido**. Controle de conteúdo passa a ser **pareamento criptográfico SHA-256** congelado no wrapper (§2). Redação corrigida em relatório e cabeçalho do SQL (§3). |
| 2 | URI aceita por **substring** (`*fqqffqfsqjxiklizuqto*`) | **Parsing estrutural** com 14 asserções sobre componentes decompostos; a referência de homologação passa a ser exigida **ancorada no username** (§4). |
| 3 | `psql "$HOMOLOG_DATABASE_URL"` expunha o segredo no **argv** do processo | URI **nunca** entra em argv: conexão por **service file temporário 0600** (`PGSERVICEFILE` + `PGSERVICE`), com sanitização prévia das variáveis `PG*` (§5). |
| 4 | Ordem de validação implícita | Ordem normativa explícita e obrigatória: hash → arquivo → permissões → URI → projeto → ambiente libpq (§6). |
| 5 | Conteúdo normativo do SQL | **Preservado integralmente** do R6; apenas renomes R6→R7 e a correção de redação sobre `BEGIN` (§7). |

---

## 2. Pareamento criptográfico (substitui o gate textual)

- O SHA-256 final de `acl-remediation-r7.sql` está **congelado** no wrapper na
  constante `SQL_SHA256_EXPECTED`.
- Antes de qualquer conexão o wrapper **recalcula** o SHA-256 do arquivo
  (`sha256sum`, com fallback `shasum -a 256`) e **aborta com exit 4** diante de
  qualquer divergência, imprimindo apenas os dois digests — **nunca** o conteúdo
  do SQL e **nunca** qualquer segredo.
- Nenhum `grep` sobre o conteúdo do SQL permanece no wrapper.

### SHA-256 dos artefatos R7

| Artefato | SHA-256 |
|---|---|
| `acl-remediation-r7.sql` | `1ff2320b760c0145189d02d37b21ed724ef9db69bd4245c917cafdccdfabc088` |
| `run-acl-remediation-r7.sh` | `9e94487524c7ad98e05e9f7433cc6bfa90fe7b9c07a4138431754507bbdd750a` |
| `F1-ENV-1-4B-ACL-REMEDIATION-PLAN-R7.md` | registrado no sidecar `F1-ENV-1-4B-ACL-REMEDIATION-PLAN-R7.sha256` (um documento não pode conter o próprio digest) |

Verificação independente:

```bash
sha256sum docs/implementation-reports/f1-env-acl/acl-remediation-r7.sql \
          docs/implementation-reports/f1-env-acl/run-acl-remediation-r7.sh \
          docs/implementation-reports/f1-env-acl/F1-ENV-1-4B-ACL-REMEDIATION-PLAN-R7.md
```

---

## 3. Redação corrigida sobre controle transacional

Redação normativa, aplicada ao relatório e ao cabeçalho do SQL:

> **O SQL não contém `BEGIN`, `COMMIT`, `ROLLBACK` ou `SAVEPOINT` como comandos
> transacionais de nível superior; `BEGIN` internos de PL/pgSQL são esperados.**

A afirmação anterior ("o SQL não contém `BEGIN`") era factualmente falsa: o
arquivo possui dezenas de `BEGIN` de PL/pgSQL em corpos de função e blocos `DO`.
A atomicidade continua **integralmente delegada** ao wrapper via
`--single-transaction` + `ON_ERROR_STOP=1`.

---

## 4. Parsing estrutural da URI — 14 asserções

A URI é decomposta em memória; **nenhum componente sensível é impresso**, cada
verificação emite apenas `OK`/`FALHA` e um rótulo textual fixo. `set +x` é
forçado; `umask 077` é aplicado.

| # | Asserção | Implementação |
|---|---|---|
| 1 | nenhuma aspa | `case` para `'` e `"` |
| 2 | nenhum espaço, tab, CR ou LF | `grep '[[:space:]]'` + `tr -cd '\r\n\t '` = 0 |
| 3 | nenhum placeholder | lista fixa (`YOUR`, `PASSWORD`, `<`, `>`, `[`, `]`, `{`, `}`, `xxxx`, `CHANGE`, `REPLACE`, `example`, …) |
| 4 | scheme **exatamente** `postgresql` | prefixo `postgresql://`; `postgres://` **falha** |
| 5 | exatamente um `@` não codificado | `tr -cd '@' \| wc -c` sobre o restante pós-scheme |
| 6 | username **exatamente** `postgres.fqqffqfsqjxiklizuqto` | igualdade estrita com `EXPECTED_USER` |
| 7 | password presente e não vazia | `[ -n "$uri_pass" ]`; valor jamais impresso |
| 8 | nenhuma query string nem fragmento | `case` para `?` e `#` (sem autorização documental) |
| 9 | hostname no padrão Session Pooler Supabase | `aws-*.pooler.supabase.com` (glob completo, não substring) |
| 10 | porta **exatamente** `5432` | igualdade estrita (`6543` ⇒ falha) |
| 11 | database **exatamente** `postgres` | igualdade estrita do path |
| 12 | referência produtiva `fipyeknmajdkihuowrpk` ausente em **toda** a URI | `case` inverso |
| 13 | host coerente com pooler regional | glob de host autorizado |
| 14 | projeto de homologação **ancorado no username** | sufixo `*fqqffqfsqjxiklizuqto` sobre `uri_user` |

Somente `uri_ok = 14` e `fail_count = 0` liberam a continuação (exit `2` caso
contrário).

**Caso adversarial exigido:** uma URI com `user=postgres.OUTROPROJETO` e a
string `fqqffqfsqjxiklizuqto` presente **apenas na senha** falha nas asserções
6 e 14 — a identidade do projeto é derivada **exclusivamente** do username, e a
senha nunca é inspecionada como fonte de identidade.

---

## 5. Conexão sem segredo em argv

- `HOMOLOG_DATABASE_URL` **não** é passada ao `psql`.
- O wrapper cria `mktemp -d` (0700) e dentro dele um **service file 0600**
  contendo `host`, `port`, `dbname`, `user`, `password` (percent-decodificada,
  pois libpq não decodifica valores de service file) e `sslmode=require`.
  `trap ... EXIT INT TERM` remove o diretório sempre.
- Exporta apenas `PGSERVICEFILE` e `PGSERVICE`.
- **Sanitização prévia** (`unset`) de: `PGHOST`, `PGHOSTADDR`, `PGPORT`,
  `PGDATABASE`, `PGUSER`, `PGPASSWORD`, `PGSERVICE`, `PGSERVICEFILE`,
  `PGOPTIONS`, `PGPASSFILE`, `PGSSLMODE`, `PGSSLCERT`, `PGSSLKEY`,
  `PGSSLROOTCERT`, `PGSSLCRL`, `PGREQUIRESSL`, `PGCONNECT_TIMEOUT`,
  `PGCLIENTENCODING`, `PGTARGETSESSIONATTRS`, `PGAPPNAME`, `PGCHANNELBINDING`,
  `PGKRBSRVNAME`, `PGGSSLIB`, `PGSYSCONFDIR`, `PGLOCALEDIR`, `PGTZ`,
  `PGDATESTYLE`, `PGGEQO` — o ambiente de conexão é reconstruído do zero.
- Invocação futura (argv sem qualquer segredo, caminho absoluto de `SCRIPT_DIR`):

```bash
exec psql -X --no-psqlrc -v ON_ERROR_STOP=1 --single-transaction -f "$SQL_FILE"
```

- O `exec` está adicionalmente travado por `ACL_R7_EXECUTE=1`; sem essa variável
  o wrapper avalia todos os gates e termina em **modo documental**, sem `psql`.
- Segredo ausente de stdout, stderr, xtrace e argv em todos os caminhos.

Códigos de saída: `2` URI/variável · `3` arquivo SQL ausente/irregular ·
`4` SHA-256 divergente · `6` ferramenta SHA-256 indisponível · `7` permissões.

---

## 6. Ordem normativa de validação

1. integridade **SHA-256** do SQL (precedida apenas do pré-requisito físico de
   existência/legibilidade, sem o qual o digest não pode ser calculado);
2. existência e **tipo regular** do arquivo (rejeita symlink);
3. **permissões** aceitáveis (aborta se gravável por grupo/outros);
4. URI **estruturalmente** válida (14/14);
5. **projeto exato** de homologação (asserções 6, 12, 14);
6. **ambiente libpq sanitizado** + service file 0600.

Somente após 1–6 poderá ocorrer o `exec` futuro.

---

## 7. Preservação integral do SQL R6

Diferenças R6 → R7 no SQL: **apenas** os renomes `r6`→`r7` / `R6`→`R7` e a
correção da redação sobre `BEGIN` de nível superior no cabeçalho. Preservados
sem alteração:

- gates F1 em `pg_class`, `pg_proc`, `pg_type`, `pg_enum` + sentinelas nominais;
- inventário `relkind IN ('r','p')` com comparação **bidirecional**;
- `f_gate_relkind` com `relkind` congelado `'r'` para as 11 tabelas;
- owner, RLS, FORCE RLS, ACL do owner (88/88) e `attacl` no **escopo normativo**;
- `f_assert_synthetic_state()` completo (`auth.users` 1 linha,
  `00000000-0000-4000-8000-00000000f135`, `admin-f1-env@homolog.invalid`;
  `user_profiles` 1 linha, `Admin Homolog F1`, `admin`, `active`);
- `f_gate_rowcounts()` — zero linhas nas dez tabelas operacionais;
- migrations **1..37 exatas** (cardinalidade 37, presença de `20260626182343`,
  proibição de `>= 20260626191854`);
- SOURCE total **215** (44 anon + 83 authenticated + 88 service_role) e
  TARGET total **131** (0 anon + 43 authenticated + 88 service_role);
- `raw_attendances` / `authenticated` com **ALL** preservado (M16);
- DEFAULT ACL do schema `public` (SOURCE 12 combinações, TARGET vazio) e
  DEFAULT ACL global (`defaclnamespace = 0`) integralmente vazio;
- captura de ACL exclusivamente por `aclexplode()`;
- **zero `GRANT`**; `service_role` **intocado** nas 11 tabelas;
- remediação subtrativa **apenas quando `pre_state = 'SOURCE'`**;
- gates críticos em **PRE-LOCK**, **POS-LOCK** e **POST**;
- timeouts fail-fast (`statement_timeout` 60s, `lock_timeout` 5s,
  `idle_in_transaction_session_timeout` 120s);
- fingerprints (14 categorias) comparados por nomes e depois por valores.

---

## 8. Matriz documental de testes do wrapper

Todos os cenários abaixo são **documentais**: nenhum invoca `psql` nesta entrega
(o `exec` está travado por `ACL_R7_EXECUTE`, e todos os casos de aborto ocorrem
antes dele).

| # | Cenário | Gate acionado | Resultado esperado | psql? |
|---|---|---|---|---|
| T1 | `HOMOLOG_DATABASE_URL` ausente | variável indefinida | abort, exit 2 | não |
| T2 | URI correta sintética (`postgresql://postgres.fqqffqfsqjxiklizuqto:<senha>@aws-0-sa-east-1.pooler.supabase.com:5432/postgres`) | 14/14 | passa o gate; para em modo documental | não |
| T3 | ref de homologação **apenas na senha**, username de outro projeto | asserções 6 e 14 | abort, exit 2 | não |
| T4 | ref produtivo `fipyeknmajdkihuowrpk` presente em qualquer posição | asserção 12 | abort, exit 2 | não |
| T5 | porta `6543` (Transaction Pooler) | asserção 10 | abort, exit 2 | não |
| T6 | SQL com hash divergente (1 byte alterado) | SHA-256 | abort, exit 4 | não |
| T7 | SQL íntegro contendo `BEGIN` de PL/pgSQL | SHA-256 | **passa** — nenhum falso positivo | não |
| T8 | SQL ausente / symlink / não regular | tipo de arquivo | abort, exit 3 | não |
| T9 | SQL gravável por grupo ou outros | permissões | abort, exit 7 | não |
| T10 | `PGHOST`/`PGSERVICE`/`PGPASSFILE` hostis no ambiente | sanitização | neutralizadas antes do exec | não |

---

## 9. Confirmação final

- SQL executado: **zero**
- `psql` executado: **zero**
- Conexões novas: **zero**
- Coletas read-only: **zero**
- Acesso à produção: **zero**
- Migration 38+: **zero**
- F1 / F1-EXEC.1: **zero**
- Migration 37: **aplicada em homologação, não congelada por esta tarefa**

**F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R7 — ENTREGUE PARA AUDITORIA.**
