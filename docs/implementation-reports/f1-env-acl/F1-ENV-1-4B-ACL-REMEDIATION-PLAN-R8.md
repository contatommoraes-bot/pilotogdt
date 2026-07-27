# F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R8 — RELATÓRIO

> **Natureza:** exclusivamente documental.
> **Artefatos propostos, não executados:**
> `docs/implementation-reports/f1-env-acl/acl-remediation-r8.sql`
> `docs/implementation-reports/f1-env-acl/run-acl-remediation-r8.sh`
> **Nesta entrega:** zero SQL executado · zero `psql` executado · zero conexão ·
> zero coleta read-only · zero acesso à produção · zero migration 38+ · zero F1 ·
> migration 37 aplicada e **não congelada** por esta tarefa.
> A entrega da R8 **não autoriza execução** e será auditada integralmente.

---

## 1. Changelog R7 → R8

| # | Bloqueador R7 | Correção na R8 |
|---|---------------|----------------|
| 1 | Decoder manual de URI em shell (`pct_decode` com `printf %b`, `sed 's/+/ /g'`, `%` → `\x`) | **Removido integralmente.** Parsing e percent-decoding passam a ser feitos por **Python 3** (`urllib.parse.urlsplit` + `urllib.parse.unquote`, **nunca** `unquote_plus`), com 14 asserções e rejeição de caracteres de controle pós-decoding (§2). |
| 2 | Service file `PGSERVICEFILE`/`PGSERVICE` com `password=` | Substituído por **PGPASSFILE 0600** em diretório 0700, formato libpq `host:port:db:user:password`, com escapes `\\` e `\:` (§3). |
| 3 | `exec psql` impedia o cleanup e descartava o `trap EXIT` | `psql` roda como **processo filho**; `rc` é capturado em sucesso e falha, o cleanup ocorre sempre, o `trap EXIT` é removido e o wrapper termina com `exit "$rc"` (§4). |
| 4 | Traps agregados | `trap cleanup EXIT`, `trap 'exit 130' INT`, `trap 'exit 143' TERM`; durante a janela do filho, INT/TERM propagam o sinal ao `psql` antes do cleanup (§4). |
| 5 | Matriz de testes sem cobertura de decoding e cleanup | 14 testes documentais T1–T14, todos sem alcançar banco (§6). |
| 6 | — | Lógica SQL da R7 **preservada integralmente**: apenas renomes R7→R8 e atualização do cabeçalho (§5). |

---

## 2. Parser robusto de URI (Python 3) — 14 asserções

A URI é entregue ao parser pelo **ambiente** (`HOMOLOG_DATABASE_URL`), nunca por
`argv` — `stdin` transporta o próprio programa Python. Nenhum componente
sensível é impresso: a saída é composta apenas de rótulos `OK`/`FALHA` e, ao
final, `HOST=` e `PORT=` (não sensíveis), consumidos pelo shell.

| # | Asserção |
|---|---|
| 1 | nenhuma aspa e nenhum espaço/CR/LF/TAB na URI bruta |
| 2 | nenhum placeholder (`YOUR`, `PASSWORD`, `<`, `>`, `[`, `]`, `{`, `}`, `xxxx`, `CHANGE`, `REPLACE`, `example`, …) |
| 3 | percent-encoding **sintaticamente válido** em toda a URI (`%ZZ` reprova) |
| 4 | URI decomponível por `urlsplit` |
| 5 | scheme **exatamente** `postgresql` |
| 6 | username **exatamente** `postgres.fqqffqfsqjxiklizuqto` |
| 7 | password presente e não vazia (valor jamais impresso) |
| 8 | hostname no padrão `aws-*.pooler.supabase.com` (glob completo) |
| 9 | **exatamente um host**: um único `@`, sem vírgulas, um único `:` no host, sem forma `[…]` ambígua |
| 10 | porta **exatamente** `5432` |
| 11 | path **exatamente** `/postgres`, `query` vazia e `fragment` vazio |
| 12 | referência produtiva `fipyeknmajdkihuowrpk` ausente em toda a URI |
| 13 | projeto de homologação **ancorado no username** (sufixo `.fqqffqfsqjxiklizuqto`) |
| 14 | componentes **decodificados** sem NUL, CR, LF, TAB ou qualquer caractere de controle (`< 0x20`, `0x7F`) |

Somente `14/14` libera a continuação; qualquer falha aborta com **exit 2**,
antes da criação de qualquer arquivo de conexão.

**`+` preservado:** o decoding usa `unquote` (nunca `unquote_plus`), portanto
uma senha contendo `+` mantém `+` literal. Sequências percent inválidas são
rejeitadas antes (asserção 3) e `unquote(..., errors="strict")` reprova bytes
não decodificáveis.

**Caso adversarial:** URI com `user=postgres.OUTROPROJETO` e a referência de
homologação presente **apenas na senha** falha nas asserções 6 e 13 — a
identidade do projeto deriva exclusivamente do username.

---

## 3. PGPASSFILE 0600 (sem service file, sem `PGPASSWORD`)

- `mktemp -d` + `chmod 700`; dentro dele o parser cria o password file com
  `os.open(..., O_CREAT|O_EXCL, 0o600)`.
- Formato libpq: `hostname:port:database:username:password`, com escape de
  `\` → `\\` e `:` → `\:` aplicado a **todos** os campos.
- A senha decodificada **nunca retorna ao shell**: é escrita pelo próprio
  parser. Não existe `PGPASSWORD`, nem senha em `argv`, `stdout`, `stderr`
  ou `xtrace` (`set +x` no topo, `umask 077`).
- O shell reconfere permissões do arquivo (`600`) antes de prosseguir.
- Ambiente de conexão definido **somente** com:
  `PGHOST` (host validado), `PGPORT=5432`, `PGDATABASE=postgres`,
  `PGUSER=postgres.fqqffqfsqjxiklizuqto`, `PGPASSFILE=<tmp 0600>`,
  `PGSSLMODE=require`.
- Antes disso, `unset` de todas as variáveis `PG*` herdadas já listadas na R7
  (`PGHOST`, `PGHOSTADDR`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD`,
  `PGSERVICE`, `PGSERVICEFILE`, `PGOPTIONS`, `PGPASSFILE`, `PGSSLMODE`,
  `PGSSLCERT`, `PGSSLKEY`, `PGSSLROOTCERT`, `PGSSLCRL`, `PGREQUIRESSL`,
  `PGCONNECT_TIMEOUT`, `PGCLIENTENCODING`, `PGTARGETSESSIONATTRS`, `PGAPPNAME`,
  `PGCHANNELBINDING`, `PGKRBSRVNAME`, `PGGSSLIB`, `PGSYSCONFDIR`, `PGLOCALEDIR`,
  `PGTZ`, `PGDATESTYLE`, `PGGEQO`).

---

## 4. Cleanup e código de saída

```bash
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
...
"$PSQL_BIN" -X --no-psqlrc -v ON_ERROR_STOP=1 --single-transaction -f "$SQL_FILE" &
PSQL_PID=$!
wait "$PSQL_PID" || rc=$?
cleanup
trap - EXIT
exit "$rc"
```

- **Sem `exec`.** `psql` é processo filho e o `rc` é preservado em sucesso e em
  falha.
- Na janela do filho, INT/TERM propagam o sinal ao `psql`, aguardam, limpam e
  saem com 130/143; fora dela valem os traps de topo.
- O diretório temporário e o password file são removidos em **todos** os
  desfechos: sucesso, falha, SIGINT, SIGTERM e modo documental (que executa
  `cleanup` + `trap - EXIT` + `exit 0`).

Códigos de saída: `2` URI/variável · `3` arquivo SQL ausente/irregular ·
`4` SHA-256 divergente · `5` PGPASSFILE não criado · `6` ferramenta SHA-256
indisponível · `7` permissões · `8` `python3` indisponível · `130`/`143` sinais.

Ordem normativa de validação (inalterada): hash → arquivo → permissões → URI →
projeto → ambiente libpq.

---

## 5. Preservação integral do SQL R7

Diferenças R7 → R8 no SQL: **apenas** renomes `r7`→`r8` / `R7`→`R8` e a
atualização do cabeçalho (service file → PGPASSFILE, processo filho sem
`exec`). Preservados sem alteração:

- gates F1 em `pg_class`, `pg_proc`, `pg_type`, `pg_enum` + sentinelas nominais;
- inventário `relkind IN ('r','p')` bidirecional e `f_gate_relkind` com `'r'`
  congelado para as 11 tabelas;
- owner, RLS, FORCE RLS, ACL do owner (88/88) e `attacl` no escopo normativo;
- `f_assert_synthetic_state()` (auth.users 1 linha,
  `00000000-0000-4000-8000-00000000f135`, `admin-f1-env@homolog.invalid`;
  `user_profiles` 1 linha, `Admin Homolog F1`, `admin`, `active`);
- `f_gate_rowcounts()` — zero linhas nas dez tabelas operacionais;
- migrations **1..37 exatas** (cardinalidade 37, presença de `20260626182343`,
  proibição de `>= 20260626191854`);
- **SOURCE total 215** (44 anon + 83 authenticated + 88 service_role) e
  **TARGET total 131** (0 anon + 43 authenticated + 88 service_role);
- `raw_attendances` / `authenticated` com **ALL** preservado (M16);
- DEFAULT ACL do schema `public` (SOURCE 12 combinações, TARGET vazio) e
  DEFAULT ACL global (`defaclnamespace = 0`) vazio;
- captura de ACL exclusivamente por `aclexplode()`;
- **zero `GRANT`**; `service_role` **intocado** nas 11 tabelas;
- remediação subtrativa **apenas quando `pre_state = 'SOURCE'`**;
- gates críticos em PRE-LOCK, POS-LOCK e POST;
- timeouts fail-fast (`statement_timeout` 60s, `lock_timeout` 5s,
  `idle_in_transaction_session_timeout` 120s);
- fingerprints (14 categorias) comparados por nomes e depois por valores.

---

## 6. Matriz documental de testes T1–T14

Nenhum teste alcança banco: os casos de sucesso param em **modo documental**
(`ACL_R8_EXECUTE` ausente) e os casos T11–T13 usam um **binário simulado** via
`PSQL_BIN`, jamais o `psql` real.

| # | Cenário | Gate/mecanismo | Resultado esperado | banco? |
|---|---|---|---|---|
| T1 | URI sintética correta | 14/14 | gates passam; termina em modo documental sem `psql` | não |
| T2 | username errado, ref de homologação só na senha | asserções 6 e 13 | abort, exit 2 | não |
| T3 | senha contendo `+` | `unquote` (não `unquote_plus`) | `+` preservado no PGPASSFILE | não |
| T4 | senha contendo `%3A` | escape libpq | grava `\:` no PGPASSFILE | não |
| T5 | senha contendo `%5C` | escape libpq | grava `\\` no PGPASSFILE | não |
| T6 | senha contendo `%0A` | asserção 14 | abort antes de criar arquivo de conexão | não |
| T7 | senha contendo `%0D` | asserção 14 | abort, exit 2 | não |
| T8 | senha contendo `%00` | asserção 14 | abort, exit 2 | não |
| T9 | percent-encoding inválido (`%ZZ`) | asserção 3 | abort, exit 2 | não |
| T10 | SQL com hash divergente | SHA-256 | abort, exit 4 | não |
| T11 | `psql` simulado com sucesso | cleanup + rc | rc 0, diretório temporário removido | não |
| T12 | `psql` simulado com falha (rc 42) | cleanup + rc | rc 42 preservado, diretório removido | não |
| T13 | SIGINT / SIGTERM simulados | traps | rc 130 / 143, diretório removido | não |
| T14 | qualquer execução documental | `ACL_R8_EXECUTE` + `PSQL_BIN` simulado | nenhuma conexão de rede | não |

**Observação de método (T13):** um processo iniciado em segundo plano por shell
não interativo ignora `SIGINT`; a validação de INT deve ser feita com o wrapper
em primeiro plano (sinal entregue por processo auxiliar). `SIGTERM` é entregue
em ambos os modos.

---

## 7. SHA-256 dos artefatos R8

| Artefato | SHA-256 |
|---|---|
| `acl-remediation-r8.sql` | `7d1b27d486aeffa6605fde08cc022989d61486a0d7b195806a99b2047bbbff8a` |
| `run-acl-remediation-r8.sh` | `6f39923ddb5cb98efe254e747fd85cb7600d70476e745d94479b9ba1977c31ca` |
| `F1-ENV-1-4B-ACL-REMEDIATION-PLAN-R8.md` | registrado no sidecar `F1-ENV-1-4B-ACL-REMEDIATION-PLAN-R8.sha256` |

Verificação independente:

```bash
sha256sum docs/implementation-reports/f1-env-acl/acl-remediation-r8.sql \
          docs/implementation-reports/f1-env-acl/run-acl-remediation-r8.sh \
          docs/implementation-reports/f1-env-acl/F1-ENV-1-4B-ACL-REMEDIATION-PLAN-R8.md
```

**Limite explícito da autoverificação:** o wrapper confere apenas o digest do
**SQL**. O digest do **próprio wrapper** não pode ser autoverificado; a futura
autorização deverá congelar externamente ambos os hashes e conferi-los fora
deste repositório antes de qualquer execução.

---

## 8. Confirmação final

- SQL executado: **zero**
- `psql` executado: **zero**
- Conexões: **zero**
- Coletas read-only: **zero**
- Acesso à produção: **zero**
- Migration 38+: **zero**
- F1 / F1-EXEC.1: **zero**
- Migration 37: **aplicada em homologação, não congelada por esta tarefa**

**F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R8 — ENTREGUE PARA AUDITORIA.**
