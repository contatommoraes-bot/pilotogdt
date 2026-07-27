# F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R6 — RELATÓRIO

> **Natureza:** exclusivamente documental.
> **Artefatos propostos, não executados:**
> `docs/implementation-reports/f1-env-acl/acl-remediation-r6.sql`
> `docs/implementation-reports/f1-env-acl/run-acl-remediation-r6.sh`
> **Nesta entrega:** zero SQL executado · zero wrapper executado · zero conexão nova ·
> zero coleta read-only · zero arquivo de migration alterado · zero migration 38+ ·
> zero F1 · produção não acessada · migration 37 aplicada e **não congelada** por esta tarefa.
> A entrega da R6 **não autoriza execução** e será auditada integralmente.

---

## 1. Changelog R5 → R6

| # | Bloqueador R5 | Correção na R6 |
|---|---|---|
| 1 | Execução dependia de invocação manual de `psql` | Criado `run-acl-remediation-r6.sh`, **entrypoint único admitido**, com gate URI 12/12 sobre `HOMOLOG_DATABASE_URL` (§2). O SQL isolado deixa de ser procedimento válido. |
| 2 | `f_gate_no_f1()` cobria apenas relações, funções e procedimentos | Acrescentados dois blocos: `pg_type` (enum, domínio, base, range, multirange) e `pg_enum`, em `public` e `admin_internal`, por `typname LIKE 'pcp\_%'` **ou** pelos quatro nomes oficiais F1 (§3). |
| 3 | Inventário considerava apenas `relkind='r'` | Todo o inventário passa a considerar `relkind IN ('r','p')`, com comparação **bidirecional** contra `t_scope`, e um **gate próprio** (`f_gate_relkind`) exige o `relkind` congelado (`'r'`) por tabela normativa (§4). |
| 4 | Atomicidade dependia de convenção informal | O wrapper sempre usa `--single-transaction`; o relatório e o cabeçalho do SQL declaram que execução direta é **invocação inválida** e pode operar em autocommit (§5). |
| 5 | Correções válidas da R5 | Preservadas integralmente (§6). |

---

## 2. Wrapper obrigatório — gate URI 12/12

`run-acl-remediation-r6.sh` é o **único entrypoint admitido**. Ele valida
`HOMOLOG_DATABASE_URL` **sem imprimir, mascarar parcialmente, registrar ou
interpolar** o segredo: cada verificação emite apenas `OK`/`FALHA` e um rótulo
textual fixo. `set +x` é forçado para impedir vazamento por xtrace.

| # | Asserção | Implementação |
|---|---|---|
| 1 | variável presente | `${HOMOLOG_DATABASE_URL+set}` |
| 2 | não vazia | `[ -n "$U" ]` |
| 3 | scheme `postgresql` | `case` com prefixo `postgresql://` |
| 4 | referência `fqqffqfsqjxiklizuqto` presente | `case` por substring |
| 5 | referência produtiva `fipyeknmajdkihuowrpk` **ausente** | `case` por substring (inverso) |
| 6 | host de Session Pooler | `@aws-*.pooler.supabase.com:` |
| 7 | porta 5432 | `:5432/` (6543 = Transaction Pooler ⇒ falha) |
| 8 | database `postgres` | sufixo `/postgres` |
| 9 | exatamente um `@` | `tr -cd '@' \| wc -c` = 1 |
| 10 | nenhum placeholder | lista fixa (`YOUR`, `PASSWORD`, `<`, `>`, `[`, `]`, `{`, `}`, `xxxx`, `CHANGE`, `REPLACE`, `example`, …) |
| 11 | nenhuma aspa | `case` para `'` e `"` |
| 12 | nenhum espaço/tab/quebra de linha | `grep '[[:space:]]'` + reforço `wc -l = 0` |

Somente com `ok_count = 12` e `fail_count = 0` o wrapper prossegue. Antes de
executar, ainda verifica que o SQL existe, **não contém** `BEGIN`/`COMMIT`/
`ROLLBACK`/`SAVEPOINT` e **não contém** `GRANT`. Então invoca exatamente:

```bash
psql "$HOMOLOG_DATABASE_URL" -X --no-psqlrc \
  -v ON_ERROR_STOP=1 --single-transaction \
  -f docs/implementation-reports/f1-env-acl/acl-remediation-r6.sql
```

Códigos de saída: `2` gate URI ou 12/12 não atingido · `3` SQL ausente ·
`4` controle transacional no SQL · `5` `GRANT` no SQL.

**Execução não autorizada nesta tarefa.**

---

## 3. `f_gate_no_f1()` completo

Executado em **PRE-LOCK**, **POS-LOCK** e **POST** (via `f_gates_critical`).
Verifica, em `public` **e** `admin_internal`:

1. `pg_class`: qualquer relação `pcp\_%` (qualquer `relkind`);
2. `pg_proc`: qualquer função/procedimento `pcp\_%`;
3. **`pg_type`** (novo): qualquer tipo com `typname LIKE 'pcp\_%'` **ou** com um
   dos nomes oficiais `pcp_ingestion_status`, `pcp_attempt_state`,
   `pcp_integrity_cause`, `pcp_error_code` — sem filtrar `typtype`, portanto
   cobre enum (`e`), domínio (`d`), base (`b`), composto (`c`), range (`r`) e
   multirange (`m`); o `typtype` é reportado na mensagem de abort;
4. **`pg_enum`** (novo): qualquer rótulo pertencente a tipos que satisfaçam o
   critério acima;
5. sentinelas nominais F1 (`data_sources`, `import_batches`, `pcp_ingestions`,
   `pcp_ingestion_attempts`, `pcp_ingest_leases`, `pcp_ingest_audit`,
   `pcp_ingest_files`) e artefatos `ingest*` / `%_ingest_%` em `admin_internal`.

Qualquer ocorrência aborta a transação inteira.

---

## 4. Inventário de tabelas corrigido

- **Detecção:** todas as consultas de inventário usam `relkind IN ('r','p')`
  (12 ocorrências convertidas), de modo que uma tabela particionada não passa
  despercebida como "ausente".
- **Comparação bidirecional** contra `t_scope`: A7 aborta com qualquer relação
  em `public` fora do escopo; A8 aborta com qualquer tabela do escopo ausente;
  A6 exige cardinalidade exata = 11.
- **Gate próprio de `relkind` (§6B, `f_gate_relkind`)**: `t_relkind_expected`
  congela `'r'` para as 11 tabelas; o gate compara `esperado × real` e aborta
  tanto na ausência quanto em `relkind` divergente. **Tabela particionada não é
  aceita silenciosamente no lugar de tabela comum.**
- **Owner, RLS, FORCE RLS, ACL do owner (88/88) e ACL por coluna** passaram a
  ser aplicados ao **conjunto normativo exato**
  (`c.relname IN (SELECT table_name FROM t_scope)`), e não a "tudo que houver
  em `public`".
- `f_gate_relkind` integra `f_gates_critical`, logo roda em **PRE-LOCK**,
  **POS-LOCK** e **POST**.

---

## 5. Proteção transacional explícita

- O wrapper **sempre** usa `--single-transaction` com `ON_ERROR_STOP=1`.
- O SQL **não contém** `BEGIN`, `COMMIT`, `ROLLBACK` ou `SAVEPOINT`; a
  atomicidade é integralmente delegada ao wrapper. O próprio wrapper aborta se
  detectar controle transacional no arquivo.
- **Registro normativo:** executar `acl-remediation-r6.sql` diretamente, sem o
  wrapper, é **invocação inválida**. Sem `--single-transaction` o `psql` opera
  em **autocommit** e cada `REVOKE` / `ALTER DEFAULT PRIVILEGES` se tornaria
  persistente mesmo que um gate posterior falhasse — o rollback integral
  deixaria de existir.
- Preservados no §0 do SQL, dentro da transação:

```sql
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';
SET LOCAL idle_in_transaction_session_timeout = '120s';
```

---

## 6. Correções da R5 preservadas integralmente

- estado sintético completo (`auth.users` 1 linha, `id = 00000000-0000-4000-8000-00000000f135`,
  `email = admin-f1-env@homolog.invalid`; `user_profiles` 1 linha, `full_name = Admin Homolog F1`,
  `role = admin`, `status = active`; `user_profiles.id` não comparado com `auth.users.id`);
- zero linhas nas **dez** tabelas operacionais; `user_profiles` exatamente **1**;
- migrations **1..37 exatas** (nenhuma faltando, nenhuma adicional, cardinalidade 37,
  presença de `20260626182343`, proibição de `>= 20260626191854`);
- TARGET `authenticated` = **43**; SOURCE `authenticated` = **83**;
- TARGET total = **131** (0 anon + 43 authenticated + 88 service_role);
- SOURCE total = **215** (44 anon + 83 authenticated + 88 service_role);
- `raw_attendances` / `authenticated` com **ALL** preservado (M16);
- captura de ACL **exclusivamente** por `aclexplode()`; `information_schema.role_table_grants` não é usada;
- DEFAULT ACL do schema `public`: SOURCE exato (12 combinações) e **TARGET vazio**, captura integral sem filtro por papel;
- DEFAULT ACL global (`defaclnamespace = 0`): **integralmente vazio**, não alterado;
- remediação de `authenticated` somente nas **dez** tabelas ≠ `raw_attendances`;
- `service_role` **intocado** nas onze tabelas;
- **zero `GRANT`**;
- gates críticos em **PRE-LOCK**, **POS-LOCK** e **POST**;
- fingerprints comparados **primeiro por nomes** (diferença simétrica do conjunto)
  e **depois por valores** (`IS DISTINCT FROM`);
- produção **absolutamente proibida** (gate URI 5 rejeita a referência produtiva).

---

## 7. Estrutura do SQL R6

| § | Conteúdo |
|---|---|
| §0 | Timeouts fail-fast (`SET LOCAL`) |
| §1 | Escopo estático: 11 tabelas, `t_relkind_expected`, 10 tabelas de rowcount zero, 37 migrations |
| §2 | `f_gate_inventory()` — identidade, papéis, ownership, RLS, FORCE RLS, inventário bidirecional (`'r','p'`), owner 88/88, `attacl` — restritos ao conjunto normativo |
| §3 | `f_gate_migrations()` — conjunto exato 1..37 |
| §4 | `f_gate_no_f1()` — relações, funções/procedimentos, **tipos (`pg_type`)**, **enums (`pg_enum`)** e sentinelas |
| §5 | `f_assert_synthetic_state()` |
| §6 | `f_gate_rowcounts()` |
| §6B | **`f_gate_relkind()`** — relkind congelado por tabela normativa |
| §7 | `f_gates_critical()` + execução **PRE-LOCK** |
| §8 | `LOCK TABLE … ACCESS SHARE NOWAIT` (11) + reexecução **POS-LOCK** |
| §9 | Matrizes normativas estáticas SOURCE/TARGET + Gate 5.5 (44/83/88/215 e 0/43/88/131) |
| §10 | Captura de ACL por `aclexplode` + gates de grantee/grantor/grant-option |
| §11 | DEFAULT ACL: captura integral (schema) + gate global vazio |
| §12 | Classificação SOURCE / TARGET / UNKNOWN por diferença simétrica parentetizada |
| §13 | Fingerprints PRE (14 categorias) |
| §14 | Remediação condicional subtrativa (Estratégia B) |
| §15 | Captura POST + gates finais |
| §16 | Gate 12: nomes por diferença simétrica, depois valores |
| §17 | Relatório final legível |

Remediação (§14), apenas quando `pre_state = 'SOURCE'`:

1. `ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon | authenticated | service_role`;
2. `REVOKE ALL ON TABLE public.<t> FROM anon` nas 11 tabelas;
3. `REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN … FROM authenticated` nas **dez** tabelas ≠ `raw_attendances`;
4. `service_role` e owner `postgres`: nenhuma alteração.

Todas subtrativas. **Zero `GRANT`.**

---

## 8. Primeira e segunda execução (futuras, não autorizadas)

- **Primeira (estado `SOURCE`):** gates PRE-LOCK/POS-LOCK passam; a remediação
  aplica 3 `ALTER DEFAULT PRIVILEGES` + 11 `REVOKE ALL` (anon) + 10
  `REVOKE D/x/t/m` (authenticated); gates POST exigem `0/43/88`, owner 88,
  DEFAULT ACL de `public` vazio e DEFAULT ACL global vazio. Apenas `fp_relacl`
  e `fp_defacl` divergem.
- **Segunda (estado `TARGET`):** classificação detecta `TARGET`, remediação
  integralmente ignorada, **zero mutações persistentes de ACL ou DEFAULT ACL**,
  nenhum fingerprint diverge.
- Qualquer outro estado ⇒ `UNKNOWN/MIXED` e abort **antes** de qualquer mutação.

Concorrência: `ACCESS SHARE NOWAIT` não impede criação de objetos, DCL
concorrente nem `ALTER DEFAULT PRIVILEGES` concorrente — por isso os gates
críticos são reexecutados após os locks e ao final, e a **janela isolada de
homologação permanece obrigatória**.

---

## 9. Confirmação final

- SQL executado nesta tarefa: **zero**
- Wrapper executado: **zero**
- Conexões novas: **zero**
- Coletas read-only: **zero**
- Arquivos de migration alterados: **zero**
- Migration 38+: **não iniciadas**
- F1 / F1-EXEC.1: **não retomadas**
- Produção: **não acessada, não alterada**
- Migration 37: **aplicada em homologação, não congelada por esta tarefa**

**F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R6 — ENTREGUE PARA AUDITORIA.**
