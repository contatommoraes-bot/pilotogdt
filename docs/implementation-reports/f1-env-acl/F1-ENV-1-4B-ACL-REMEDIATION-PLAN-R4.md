# F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R4 — RELATÓRIO

> **Natureza:** exclusivamente documental.
> **SQL:** `docs/implementation-reports/f1-env-acl/acl-remediation-r4.sql` — **proposto, não executado**.
> **Nesta entrega:** zero SQL executado · zero conexão nova · zero coleta read-only ·
> zero arquivo versionado de migration alterado · zero migration 38+ · zero F1 ·
> zero acesso à produção · migration 37 aplicada e **não congelada** por esta tarefa.
> A entrega da R4 **não autoriza execução**. Será submetida a nova auditoria integral.

---

## 1. Changelog R3 → R4

| # | Bloqueador R3 | Correção na R4 |
|---|---|---|
| 1 | Matriz normativa de `authenticated` incorreta | TARGET reescrito entrada a entrada conforme §3. Não há `user_audit_log.INSERT/UPDATE` nem `address_corrections.UPDATE/DELETE`. `raw_attendances` mantém D/x/t/m (GRANT ALL versionado). Total = **43**. |
| 2 | Cardinalidades SOURCE erradas (219/131) | SOURCE = TARGET(43) + D/x/t/m nas **dez** tabelas ≠ `raw_attendances` (40) = **83**. SOURCE total = 44 + 83 + 88 = **215**. TARGET total = 0 + 43 + 88 = **131**. SOURCE é construída inserindo o TARGET e depois adicionando o excedente com `ON CONFLICT DO NOTHING` sobre PK. |
| 3 | REVOKE de `authenticated` genérico | Loop de REVOKE agora exclui explicitamente `public.raw_attendances` (`WHERE table_name <> 'raw_attendances'`), revogando D/x/t/m apenas nas dez tabelas. |
| 4 | Uso de `information_schema.role_table_grants` | **Removida integralmente.** Captura exclusiva por `aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner)))`, com `table_name`, `grantee` (OID 0 → `PUBLIC`), `grantor`, `privilege_type`, `is_grantable`. |
| 5 | UUID sintético inválido | Substituído por `00000000-0000-4000-8000-00000000f135`. |
| 6 | Validação parcial do DEFAULT ACL | Comparação SOURCE/TARGET por `grantee`, `grantor`, `privilege_type`, `is_grantable` (12 combinações exatas). Gates PRE e POST para DEFAULT ACL **global** (`defaclnamespace = 0`) restaurados; defaults globais não são alterados. |
| 7 | Gate 1 incompleto | Restaurado com 13 asserções (§7 deste relatório). |
| 8 | Gate de migration com literal errado | Aborta quando `version > '20260626182343'` **ou** `version >= '20260626191854'`. O literal `20260722000000` foi eliminado. |
| 9 | Ausência de gate de ACL por coluna | Novo `f_assert_no_column_acl()` executado em PRE e POST: qualquer `attacl` nas colunas das 11 tabelas ⇒ UNKNOWN/MIXED e abort. |
| 10 | Fingerprints com alegações excessivas | `fp_rowcounts` por loop `EXECUTE format` (sem XPath); migration table trata `ABSENT` sem tocar relação inexistente e, quando presente, usa **todas** as colunas; roles incluem `rolcreatedb` e `rolconfig`; memberships incluem `admin_option`, `inherit_option`, `set_option`, `grantor`; comparações PRE/POST com `IS DISTINCT FROM`; funções renomeadas para `fp_functions_partial` (sem alegação de “definição integral”). |
| 11 | Análise de concorrência incorreta | Reescrita em §11: `ACCESS SHARE NOWAIT` é declarado apenas como proteção contra DDL que exige `ACCESS EXCLUSIVE`. |
| 12 | Controle transacional | Mantido: sem `BEGIN`/`COMMIT`/`ROLLBACK`/`SAVEPOINT`. |
| 13 | Pedido de nova coleta | **Removido.** As 43 entradas derivam integralmente do ledger versionado 1..37. |

---

## 2. Escopo — 11 tabelas em `public`

`technicians`, `addresses`, `raw_attendances`, `operational_visits`, `routes`,
`route_waypoints`, `address_corrections`, `route_api_cache`, `user_profiles`,
`user_technician_assignments`, `user_audit_log`.

Papéis considerados: owner `postgres` (gate próprio, 8/8 × 11 = 88) e os três
papéis operacionais `anon`, `authenticated`, `service_role` (matriz).

Letras de aclitem relevantes: `r`=SELECT, `a`=INSERT, `w`=UPDATE, `d`=DELETE,
`D`=TRUNCATE, `x`=REFERENCES, `t`=TRIGGER, `m`=MAINTAIN.

---

## 3. Matriz TARGET exata (131 entradas)

### 3.1 `authenticated` — 43 entradas (ledger versionado)

| Tabela | Privilégios | n |
|---|---|---|
| technicians | SELECT, INSERT, UPDATE, DELETE | 4 |
| addresses | SELECT, INSERT, UPDATE, DELETE | 4 |
| raw_attendances | SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, MAINTAIN | 8 |
| operational_visits | SELECT, INSERT, UPDATE, DELETE | 4 |
| routes | SELECT, INSERT, UPDATE, DELETE | 4 |
| route_waypoints | SELECT, INSERT, UPDATE, DELETE | 4 |
| address_corrections | SELECT, INSERT | 2 |
| route_api_cache | SELECT, INSERT, UPDATE, DELETE | 4 |
| user_profiles | SELECT, INSERT, UPDATE, DELETE | 4 |
| user_technician_assignments | SELECT, INSERT, UPDATE, DELETE | 4 |
| user_audit_log | SELECT | 1 |
| **Total** | | **43** |

Exclusões normativas explícitas: `user_audit_log.INSERT`, `user_audit_log.UPDATE`,
`address_corrections.UPDATE`, `address_corrections.DELETE` **não** integram o TARGET.
D/x/t/m de `raw_attendances` **permanecem** — decorrem do `GRANT ALL` versionado.

### 3.2 `service_role` — 88 entradas

`ALL` (8 privilégios) nas 11 tabelas. Nenhuma alteração é proposta.

### 3.3 `anon` — 0 entradas

Nenhum privilégio versionado nas 11 tabelas em 1..37.

### 3.4 Owner `postgres`

88 entradas (8/8 × 11), validadas em gate próprio (`GATE6.4`/`GATE6.5`), em PRE e POST.

---

## 4. Matriz SOURCE exata (215 entradas)

SOURCE = TARGET + excedente proveniente exclusivamente do DEFAULT ACL do papel
`postgres` no schema `public` (`D/x/t/m`).

| Papel | Composição | n |
|---|---|---|
| anon | 11 tabelas × {TRUNCATE, REFERENCES, TRIGGER, MAINTAIN} | **44** |
| authenticated | 43 (TARGET) + 10 tabelas × 4 (todas exceto `raw_attendances`) = 43 + 40 | **83** |
| service_role | 11 × 8 (ALL versionado; D/x/t/m já contidos) | **88** |
| **Total** | | **215** |

Em `raw_attendances`, o DEFAULT ACL não acrescenta nada a `authenticated` porque
os quatro privilégios já são versionados — daí 40 e não 44 de excedente.

### 4.1 DEFAULT ACL — matriz SOURCE (schema `public`, role `postgres`)

12 combinações exatas: {anon, authenticated, service_role} × {TRUNCATE, REFERENCES,
TRIGGER, MAINTAIN}, com `grantor = postgres` e `is_grantable = false`.

### 4.2 DEFAULT ACL — matriz TARGET

Nenhuma entrada para os três papéis no schema `public`.
DEFAULT ACL **global** (`defaclnamespace = 0`): nenhuma entrada para os três papéis,
em PRE e em POST — e não é alterado pelo script.

---

## 5. SQL integral

O arquivo completo é `acl-remediation-r4.sql`, entregue nesta mesma pasta.
Estrutura:

| § | Conteúdo |
|---|---|
| §1 | Gate 1 completo (13 asserções) |
| §2 | Gate de baseline: 37 aplicada, 38+ proibidas, objetos F1 ausentes |
| §3 | `pg_temp.f_assert_synthetic_state()` — função única, UUID `…f135` |
| §4 | `LOCK TABLE … IN ACCESS SHARE MODE NOWAIT` nas 11 tabelas |
| §5 | Matrizes normativas estáticas SOURCE/TARGET + Gate 5.5 (44/83/88/215 e 0/43/88/131) |
| §6 | Captura ACL por `aclexplode`; gates de grantee/grantor/grant-option; gate de owner; gate de `attacl` |
| §7 | Captura e matrizes de DEFAULT ACL (schema + global) |
| §8 | Classificação SOURCE / TARGET / UNKNOWN por diferença simétrica parentetizada |
| §9 | Fingerprints PRE (14 categorias) |
| §10 | Remediação condicional subtrativa (Estratégia B) |
| §11 | Captura POST e gates finais (igualdade conjuntista com TARGET) |
| §12 | Fingerprints POST e comparação `IS DISTINCT FROM` |
| §13 | Relatório final legível |

Remediação (§10), aplicada apenas quando `pre_state = 'SOURCE'`:

1. `ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon | authenticated | service_role`;
2. `REVOKE ALL ON TABLE public.<t> FROM anon` nas 11 tabelas;
3. `REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN … FROM authenticated` nas **dez** tabelas ≠ `raw_attendances`;
4. `service_role` e owner `postgres`: nenhuma alteração.

Todas as operações são **subtrativas**. Nenhum `GRANT` é emitido.

---

## 6. Substituição de `information_schema.role_table_grants`

A view foi eliminada do plano porque:

- omite grants concedidos a `PUBLIC`;
- não representa o privilégio `MAINTAIN` (PG17);
- não permite distinguir grantor nem grant option de forma exata para uma matriz ACL.

A captura passa a ser:

```sql
SELECT c.relname::text AS table_name,
       CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END AS grantee,
       pg_get_userbyid(a.grantor) AS grantor,
       a.privilege_type::text,
       a.is_grantable
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
WHERE n.nspname = 'public' AND c.relkind = 'r';
```

Os privilégios do owner são tratados em **gate próprio** exigindo 8/8 nas 11 tabelas
(88 entradas) e ficam fora da matriz dos três papéis operacionais.
Qualquer grantee fora de `{postgres, anon, authenticated, service_role}` — inclusive
`PUBLIC` —, qualquer grantor ≠ `postgres` e qualquer `is_grantable = true`
classificam o estado como **UNKNOWN/MIXED** e abortam.

---

## 7. Gate 1 restaurado (13 asserções)

`current_database() = postgres` · major exatamente `17` · `current_user = postgres` ·
`session_user = postgres` · `current_user = session_user` · existência de `anon`,
`authenticated`, `service_role` · owner de `public` = `pg_database_owner` ·
exatamente 11 tabelas base · nenhuma tabela fora do escopo · nenhuma tabela do escopo
ausente · owner `postgres` em cada tabela · `relrowsecurity = true` em todas ·
`relforcerowsecurity = false` em todas.

---

## 8. Gate de baseline (migrations)

```sql
WHERE version > '20260626182343' OR version >= '20260626191854'
```

Qualquer linha ⇒ abort. Exige também a presença de `20260626182343`.
`schema_migrations` ausente ⇒ abort (baseline não verificável).
Gate F1 adicional: presença de `public.pcp_ingestions` ou
`public.pcp_ingestion_attempts` ⇒ abort.

---

## 9. Gate de privilégios por coluna

Em PRE e POST, `attacl IS NOT NULL` em qualquer coluna viva das 11 tabelas ⇒
UNKNOWN/MIXED e abort. Nenhum `REVOKE` por coluna é proposto: a existência de ACL
de coluna invalida a classificação binária SOURCE/TARGET.

---

## 10. Fingerprints (14 categorias) — alegações ajustadas

`fp_tables`, `fp_columns`, `fp_constraints`, `fp_indexes`, `fp_policies`,
`fp_functions_partial`, `fp_triggers`, `fp_enums`, `fp_roles`, `fp_memberships`,
`fp_defacl`, `fp_relacl`, `fp_rowcounts` (+ `fp_rowcounts_detail`), `fp_migrations`
(+ `fp_migrations_columns`).

- `fp_rowcounts`: loop PL/pgSQL com `EXECUTE format('SELECT count(*) FROM public.%I')`, registrando `tabela=contagem`. Nenhum XPath.
- `fp_migrations`: estado `ABSENT` registrado sem consultar a relação; quando presente, o hash cobre **todas** as colunas obtidas de `information_schema.columns`, e a lista de colunas é registrada.
- `fp_roles`: inclui `rolcreatedb` e `rolconfig` além de super/inherit/createrole/canlogin/replication/bypassrls/connlimit/validuntil.
- `fp_memberships`: `admin_option`, `inherit_option`, `set_option` e `grantor`.
- `fp_functions_partial`: nome qualificado, kind, `prosecdef`, volatilidade, strict, leakproof, linguagem, owner, `proconfig`, `proacl` e `md5(prosrc)`. **Não** se alega definição integral.
- Comparação PRE/POST com `IS DISTINCT FROM`. Divergência é tolerada apenas em `fp_relacl` e `fp_defacl`, e somente quando `pre_state = 'SOURCE'`.

---

## 11. Atomicidade, idempotência e concorrência

### 11.1 Atomicidade

O arquivo não contém `BEGIN`, `COMMIT`, `ROLLBACK` ou `SAVEPOINT`. A transação é
aberta e fechada por `--single-transaction`. Qualquer `RAISE EXCEPTION` em qualquer
gate aborta a transação inteira; nenhum `REVOKE` ou `ALTER DEFAULT PRIVILEGES`
permanece. `GRANT`/`REVOKE` e `ALTER DEFAULT PRIVILEGES` são transacionais em
PostgreSQL, portanto o rollback é completo.

### 11.2 Idempotência

- **Primeira execução** (estado `SOURCE`): gates PRE passam; remediação aplica 3 `ALTER DEFAULT PRIVILEGES` + 11 `REVOKE ALL` (anon) + 10 `REVOKE D/x/t/m` (authenticated); gates POST exigem exatamente `0/43/88 = 131` e DEFAULT ACL de `public` sem entradas para os três papéis; apenas `fp_relacl` e `fp_defacl` mudam.
- **Segunda execução** (estado `TARGET`): a classificação detecta TARGET, a remediação é integralmente ignorada e o script conclui com **zero mutações persistentes de ACL ou DEFAULT ACL**; nenhum fingerprint muda.
- **Qualquer outro estado**: `UNKNOWN/MIXED` ⇒ abort antes de qualquer mutação.

### 11.3 Concorrência

`LOCK TABLE … IN ACCESS SHARE MODE NOWAIT` é mantido **exclusivamente** como proteção
contra DDL concorrente que exige `ACCESS EXCLUSIVE` (por exemplo `ALTER TABLE`,
`DROP TABLE`): nesse caso a aquisição falha imediatamente e a transação aborta, em vez
de bloquear.

Declarações explícitas, sem sobre-afirmação:

- **Não** se afirma que `GRANT`/`REVOKE` concorrente adquire `ACCESS EXCLUSIVE`, nem que fica necessariamente bloqueado pelo `LOCK TABLE`.
- DCL concorrente e `ALTER DEFAULT PRIVILEGES` concorrente **não são integralmente cobertos** pelos locks de tabela.
- A execução futura exigirá **janela isolada de homologação**, sem sessões administrativas concorrentes.
- Qualquer interferência que se materialize é detectada pelos gates finais (§11 do SQL: igualdade conjuntista com o TARGET, cardinalidades 0/43/88, DEFAULT ACL zerado, `attacl` ausente, owner 8/8) e causa **rollback integral**.

---

## 12. Execução futura (única forma admitida)

```bash
psql "$HOMOLOG_DATABASE_URL" -X --no-psqlrc \
     -v ON_ERROR_STOP=1 --single-transaction \
     -f acl-remediation-r4.sql
```

**Não autorizada nesta tarefa.**

---

## 13. Derivação sem nova coleta

As 43 entradas de `authenticated` foram derivadas integralmente do ledger versionado
das migrations 1..37 (notadamente o `GRANT ALL` de `raw_attendances` na M16 e o
`GRANT SELECT` de `user_audit_log` na M37). Nenhuma nova conexão, consulta read-only
ou coleta é solicitada ou necessária.

---

## 14. Confirmação final

- SQL executado nesta tarefa: **zero**
- Conexões novas: **zero**
- Coletas read-only: **zero**
- Arquivos de migration versionados alterados: **zero**
- Migration 38+: **não iniciadas**
- F1 / F1-EXEC.1: **não retomadas**
- Produção: **não acessada, não alterada**
- Migration 37: **aplicada em homologação, não congelada por esta tarefa**

**F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R4 — ENTREGUE PARA AUDITORIA.**
