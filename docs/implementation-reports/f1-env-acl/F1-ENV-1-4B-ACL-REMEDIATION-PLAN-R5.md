# F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R5 — RELATÓRIO

> **Natureza:** exclusivamente documental.
> **SQL:** `docs/implementation-reports/f1-env-acl/acl-remediation-r5.sql` — **proposto, não executado**.
> **Nesta entrega:** zero SQL executado · zero conexão nova · zero coleta read-only ·
> zero arquivo de migration alterado · zero migration 38+ · zero F1 ·
> produção não acessada · migration 37 aplicada e **não congelada** por esta tarefa.
> A entrega da R5 **não autoriza execução** e será auditada integralmente.

---

## 1. Changelog R4 → R5

| # | Bloqueador R4 | Correção na R5 |
|---|---|---|
| 1 | `f_assert_synthetic_state()` incompleta | Reescrita (§5 do SQL): exige `auth.users` com **exatamente 1 linha**, `id = 00000000-0000-4000-8000-00000000f135`, `email = admin-f1-env@homolog.invalid`; `public.user_profiles` com **exatamente 1 linha**, `auth_user_id` = UUID sintético, `email` idêntico, `full_name = Admin Homolog F1`, `role::text = admin`, `status::text = active`. **`user_profiles.id` não é comparado** com `auth.users.id` (nota normativa no código). Mesma função em PRE e POST. |
| 2 | Rowcounts só por fingerprint | Novo gate próprio `f_gate_rowcounts()` (§6): zero linhas em `technicians`, `addresses`, `raw_attendances`, `operational_visits`, `routes`, `route_waypoints`, `address_corrections`, `route_api_cache`, `user_technician_assignments`, `user_audit_log`; `user_profiles` exatamente 1 linha. O fingerprint permanece, mas **não substitui** a asserção. |
| 3 | Igualdade do DEFAULT ACL filtrada por papel | §11: a captura de `defaclrole=postgres`, `defaclobjtype='r'`, schema `public` é **integral** (`grantee = 0 → 'PUBLIC'`, sem filtro por papel). SOURCE = exatamente as 12 combinações {anon, authenticated, service_role} × {TRUNCATE, REFERENCES, TRIGGER, MAINTAIN} com `grantor=postgres` e `is_grantable=false`. TARGET = conjunto vazio. Qualquer entrada para `PUBLIC` ou outro papel ⇒ diferença simétrica ≠ 0 ⇒ **UNKNOWN/MIXED** e abort. |
| 4 | DEFAULT ACL global parcialmente validado | `f_gate_defacl_global()` exige **conjunto vazio** para `defaclrole=postgres`, `defaclnamespace=0`, `defaclobjtype='r'`, incluindo `PUBLIC` e qualquer outro papel, em PRE e POST. O script **não altera** defaults globais; qualquer entrada aborta. |
| 5 | Gate de migrations fraco | `f_gate_migrations()` compara `supabase_migrations.schema_migrations` contra o **conjunto exato das 37 versões congeladas** (tabela `t_migrations_expected`): nenhuma faltando (`EXCEPT`), nenhuma adicional (`EXCEPT` inverso), cardinalidade = 37, presença de `20260626182343` e proibição de `>= 20260626191854`. |
| 6 | Gate F1 incompleto | `f_gate_no_f1()` verifica em `public` **e** `admin_internal`: qualquer `pg_class` com nome `pcp_*` (qualquer `relkind`), qualquer função/procedimento `pcp_*`, e as sentinelas `data_sources`, `import_batches`, `pcp_ingestions`, `pcp_ingestion_attempts`, `pcp_ingest_leases`, `pcp_ingest_audit`, `pcp_ingest_files`, além de artefatos `ingest*` / `%_ingest_%` em `admin_internal`. Qualquer ocorrência aborta. |
| 7 | Timeouts ausentes | §0: `SET LOCAL statement_timeout='60s'`, `lock_timeout='5s'`, `idle_in_transaction_session_timeout='120s'`, dentro da transação de `--single-transaction`. Nenhum `BEGIN`/`COMMIT`/`ROLLBACK`/`SAVEPOINT`. |
| 8 | Gates críticos não reexecutados | `f_gates_critical()` agrupa inventário das 11 tabelas + ACL por coluna, migrations 1–37 exatas, ausência de F1/38+, estado sintético e zero linhas operacionais. Executada em **PRE-LOCK**, **POS-LOCK** e **POST**; o gate de DEFAULT ACL global roda em PRE e POST. |
| 9 | Gate 12 comparava apenas valores | §16: primeiro diferença simétrica do **conjunto de nomes** PRE vs POST (qualquer divergência aborta); só depois comparação valor a valor com `IS DISTINCT FROM`. |
| 10 | Correções válidas da R4 | Preservadas integralmente (§10 deste relatório). |

---

## 2. Escopo — 11 tabelas em `public`

`technicians`, `addresses`, `raw_attendances`, `operational_visits`, `routes`,
`route_waypoints`, `address_corrections`, `route_api_cache`, `user_profiles`,
`user_technician_assignments`, `user_audit_log`.

Letras de aclitem: `r`=SELECT, `a`=INSERT, `w`=UPDATE, `d`=DELETE, `D`=TRUNCATE,
`x`=REFERENCES, `t`=TRIGGER, `m`=MAINTAIN.

---

## 3. Matriz TARGET exata (131 entradas)

### 3.1 `authenticated` — 43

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

Exclusões normativas: `user_audit_log.INSERT/UPDATE` e
`address_corrections.UPDATE/DELETE` **não** integram o TARGET.
D/x/t/m de `raw_attendances` **permanecem** (GRANT ALL versionado, M16).

### 3.2 `service_role` — 88 · **intocado**

`ALL` (8 privilégios) × 11 tabelas.

### 3.3 `anon` — 0

### 3.4 Owner `postgres` — 88 (gate próprio, PRE e POST)

---

## 4. Matriz SOURCE exata (215 entradas)

| Papel | Composição | n |
|---|---|---|
| anon | 11 × {TRUNCATE, REFERENCES, TRIGGER, MAINTAIN} | **44** |
| authenticated | 43 (TARGET) + 10 tabelas ≠ `raw_attendances` × 4 | **83** |
| service_role | 11 × 8 (ALL versionado; D/x/t/m já contidos) | **88** |
| **Total** | | **215** |

SOURCE é construída inserindo o TARGET e adicionando o excedente com
`ON CONFLICT DO NOTHING` sobre a PK — daí 40 (e não 44) de excedente em
`authenticated`.

### 4.1 DEFAULT ACL do schema `public` (registro `defaclrole=postgres`, `defaclobjtype='r'`)

- **SOURCE:** exatamente 12 combinações {anon, authenticated, service_role} × {TRUNCATE, REFERENCES, TRIGGER, MAINTAIN}, `grantor=postgres`, `is_grantable=false`.
- **TARGET:** conjunto **vazio**.
- Captura integral, sem filtro por papel: entradas para `PUBLIC` ou qualquer outro papel ⇒ UNKNOWN/MIXED.

### 4.2 DEFAULT ACL global (`defaclnamespace = 0`)

Conjunto **vazio** exigido em PRE e POST, inclusive para `PUBLIC`. Não é alterado.

---

## 5. Estrutura do SQL integral

| § | Conteúdo |
|---|---|
| §0 | Timeouts fail-fast (`SET LOCAL`) |
| §1 | Escopo estático: 11 tabelas, 10 tabelas de rowcount zero, 37 migrations, sentinelas F1 |
| §2 | `f_gate_inventory()` — 13 asserções (identidade, versão, papéis, ownership, RLS, inventário, owner 88/88, `attacl`) |
| §3 | `f_gate_migrations()` — conjunto exato 1–37 |
| §4 | `f_gate_no_f1()` — ausência integral de artefatos F1 em `public` e `admin_internal` |
| §5 | `f_assert_synthetic_state()` — estado sintético (PRE e POST) |
| §6 | `f_gate_rowcounts()` — rowcounts congelados |
| §7 | `f_gates_critical()` + execução **PRE-LOCK** |
| §8 | `LOCK TABLE … ACCESS SHARE NOWAIT` (11) + reexecução **POS-LOCK** |
| §9 | Matrizes normativas estáticas SOURCE/TARGET + Gate 5.5 (44/83/88/215 e 0/43/88/131) |
| §10 | Captura de ACL por `aclexplode` + gates de grantee/grantor/grant-option |
| §11 | DEFAULT ACL: captura integral (schema) + gate global |
| §12 | Classificação SOURCE / TARGET / UNKNOWN por diferença simétrica parentetizada |
| §13 | Fingerprints PRE (14 categorias) |
| §14 | Remediação condicional subtrativa (Estratégia B) |
| §15 | Captura POST + gates finais (`f_gates_critical('POST')`, igualdade com TARGET, 0/43/88/88, DEFAULT ACL vazio) |
| §16 | Gate 12: nomes por diferença simétrica, depois valores por `IS DISTINCT FROM` |
| §17 | Relatório final legível |

Remediação (§14), apenas quando `pre_state = 'SOURCE'`:

1. `ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon | authenticated | service_role`;
2. `REVOKE ALL ON TABLE public.<t> FROM anon` nas 11 tabelas;
3. `REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN … FROM authenticated` nas **dez** tabelas ≠ `raw_attendances`;
4. `service_role` e owner `postgres`: nenhuma alteração.

Todas as operações são **subtrativas**. **Zero `GRANT`.**

---

## 6. Substituição de `information_schema.role_table_grants`

Mantida da R4: captura exclusiva por
`aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner)))`, registrando
`table_name`, `grantee` (OID 0 → `PUBLIC`), `grantor`, `privilege_type`,
`is_grantable`. A view do `information_schema` omite grants a `PUBLIC`, não
representa `MAINTAIN` (PG17) e não distingue grantor/grant option com exatidão.

---

## 7. Atomicidade, idempotência e concorrência

### 7.1 Atomicidade

Sem `BEGIN`/`COMMIT`/`ROLLBACK`/`SAVEPOINT`. A transação é aberta e fechada por
`--single-transaction`. Qualquer `RAISE EXCEPTION` aborta tudo; `GRANT`/`REVOKE`
e `ALTER DEFAULT PRIVILEGES` são transacionais no PostgreSQL, portanto o rollback
é completo. Os timeouts do §0 usam `SET LOCAL`, revertidos com a transação.

### 7.2 Comportamento da primeira execução (estado `SOURCE`)

Gates PRE-LOCK e POS-LOCK passam; classificação = `SOURCE`; a remediação aplica
3 `ALTER DEFAULT PRIVILEGES` + 11 `REVOKE ALL` (anon) + 10 `REVOKE D/x/t/m`
(authenticated); os gates POST exigem `0/43/88` para os papéis operacionais,
`88` para o owner, DEFAULT ACL de `public` vazio e DEFAULT ACL global vazio.
Somente `fp_relacl` e `fp_defacl` divergem.

### 7.3 Comportamento da segunda execução (estado `TARGET`)

A classificação detecta `TARGET`, a remediação é integralmente ignorada e o
script conclui com **zero mutações persistentes de ACL ou DEFAULT ACL**; nenhum
fingerprint diverge. Qualquer outro estado ⇒ `UNKNOWN/MIXED` e abort antes de
qualquer mutação.

### 7.4 Concorrência — reconhecimento explícito

`LOCK TABLE … IN ACCESS SHARE MODE NOWAIT` protege apenas contra DDL que exige
`ACCESS EXCLUSIVE` sobre as 11 relações. Reconhece-se explicitamente que:

- **não impede a criação de novos objetos** no schema `public`;
- **não cobre DCL concorrente** (`GRANT`/`REVOKE`);
- **não cobre `ALTER DEFAULT PRIVILEGES` concorrente**.

Por isso os gates críticos são reexecutados **após** a aquisição dos locks e
**ao final**, e a **janela isolada de homologação permanece obrigatória**, sem
sessões administrativas concorrentes. Qualquer interferência materializada é
detectada pelos gates finais e causa rollback integral.

---

## 8. Execução futura (única forma admitida)

```bash
psql "$HOMOLOG_DATABASE_URL" -X --no-psqlrc \
     -v ON_ERROR_STOP=1 --single-transaction \
     -f acl-remediation-r5.sql
```

**Não autorizada nesta tarefa.**

---

## 9. Derivação sem nova coleta

As 43 entradas de `authenticated` e o conjunto das 37 migrations derivam
integralmente do ledger versionado 1..37 presente no repositório. Nenhuma
conexão, consulta read-only ou coleta foi realizada ou é solicitada.

---

## 10. Correções da R4 preservadas

- TARGET `authenticated` = **43**; SOURCE `authenticated` = **83**;
- SOURCE total = **215**; TARGET total = **131**;
- `raw_attendances` preserva `ALL` de `authenticated`;
- captura de ACL exclusivamente por `aclexplode`;
- remediação de `authenticated` apenas nas **dez** tabelas ≠ `raw_attendances`;
- Estratégia B removendo defaults de `anon`, `authenticated` e `service_role`;
- UUID sintético `00000000-0000-4000-8000-00000000f135`;
- transação exclusivamente por `psql --single-transaction`;
- **zero `GRANT`**;
- `service_role` **intocado** nas onze tabelas.

---

## 11. Confirmação final

- SQL executado nesta tarefa: **zero**
- Conexões novas: **zero**
- Coletas read-only: **zero**
- Arquivos de migration alterados: **zero**
- Migration 38+: **não iniciadas**
- F1 / F1-EXEC.1: **não retomadas**
- Produção: **não acessada, não alterada**
- Migration 37: **aplicada em homologação, não congelada por esta tarefa**

**F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R5 — ENTREGUE PARA AUDITORIA.**
