# Fatia r3-b.3.4.5 — Revisão v18 (Item 6 parcial, versão final corrigida)

Aprovado apenas para geração documental do ZIP `/mnt/documents/admin-users-v18-review-r3-b.3.4.5.zip`. Nenhuma execução SQL, DDL, DML, migration real ou implementação está autorizada. TypeScript intacto. §R permanece como último bloco executável e termina com:

```sql
RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
```

Item 6 permanece parcial após esta entrega.

## Escopo autorizado — rigoroso

Alterar somente:
- `docs/admin-users-migration-v18.sql`
- `docs/admin-users-test-plan-v18.md`
- `docs/admin-users-v18-manifest.md`
- `docs/admin-users-v18-manifest.sha256`

Referências desatualizadas em `admin-users-unique-index-strategy-v18.md`, `admin-users-server-functions-v18.md` e demais docs permanecem intactas e são registradas como pendência documental no manifesto para fatia posterior.

Entrega: `/mnt/documents/admin-users-v18-review-r3-b.3.4.5.zip`, contendo os mesmos 19 arquivos de `docs/` da revisão v18.

## 1. Reordenar diagnóstico em `rpc_admin_user_attempt_open`

Exclusivo a `public.rpc_admin_user_attempt_open`. Nomes inexistentes (`rpc_admin_user_attempt_confirm`, `rpc_admin_user_attempt_fail`) não aparecem. C2/C4 mantêm a ordem de r3-b.3.4.4 e não são alterados.

Ordem obrigatória em `attempt_open`:
1. Validar `_parent_table` contra a whitelist fechada.
2. Fora da whitelist → `invalid_parent_table` antes de qualquer SQL dinâmico, lock ou INSERT.
3. Resolver schema/tabela exclusivamente por mapeamento interno.
4. `SELECT ... FOR UPDATE` na operação-pai.
5. Carregar última attempt relevante.
6. Se última = `confirmed`:
   - parent `confirmed` → `attempt_already_confirmed`;
   - parent em estado aberto permitido → `parent_state_inconsistent`.
7. Se não houver attempt `confirmed` relevante e parent terminal → `parent_terminal`.
8. Demais validações contratadas: `attempt_kind_mismatch`, uma única `started`, replay idempotente, `attempt_already_open`, invariantes existentes.

Dois marcadores únicos, literais, inseridos no corpo da função:

```sql
-- r3-b.3.4.5: attempt-history precedes parent_terminal in attempt_open
```

E, imediatamente antes do branch genérico:

```sql
-- r3-b.3.4.5: generic parent_terminal after attempt-history
```

Atualizar probe `R3B344-T5` para apontar `rpc_admin_user_attempt_open` e cobrir os dois caminhos (`attempt_already_confirmed` e `parent_state_inconsistent`).

## 2. Remover `user_status_change_ops` do contrato de attempts

### 2.1 Preflight de linhas legadas

Antes de alterar a constraint, bloco `DO $iv$` documental:

```sql
SELECT id FROM public.user_op_attempts
WHERE parent_table = 'user_status_change_ops';
```

Havendo linhas, `RAISE EXCEPTION` listando IDs. Sem DELETE, sem correção automática, sem migração.

### 2.2 Identificação dinâmica do CHECK

Localizar em `pg_constraint` o CHECK sobre `public.user_op_attempts` cuja definição, obtida por `pg_get_constraintdef(c.oid)`, referencie `parent_table`. Regras:
- 0 candidatos → bloquear;
- mais de 1 candidato → bloquear e listar os `conname` encontrados;
- exatamente 1 candidato → remover com `EXECUTE format('ALTER TABLE public.user_op_attempts DROP CONSTRAINT %I', v_conname)`.

Recriar com nome explícito e estável `user_op_attempts_parent_table_check`. Whitelist final:
- `user_invitation_requests`
- `user_auth_pending_ops`
- `user_access_link_ops`
- `invitation_reconcile_ops`

### 2.3 Parent guard

`user_op_attempts_parent_guard` aceita somente as quatro tabelas da whitelist final. Nenhum branch, CASE ou fallback com `user_status_change_ops`.

## 3. Endurecer `uq_user_op_attempts_idem`

Preflight bloqueante antes de `CREATE UNIQUE INDEX`.

### 3.1 Chaves duplicadas

```sql
SELECT idempotency_key, array_agg(id ORDER BY id)
FROM public.user_op_attempts
WHERE idempotency_key IS NOT NULL
GROUP BY idempotency_key
HAVING count(*) > 1;
```

Duplicidades → bloquear listando chaves e IDs. Sem correção automática.

### 3.2 Índice homônimo divergente

Se existir índice `uq_user_op_attempts_idem`, consultar `pg_indexes` para diagnóstico legível. Definição divergente do contrato → bloquear exibindo `indexdef` atual. Não aceitar silenciosamente via `IF NOT EXISTS`.

## 4. §R — checks catalogais estruturados

Manter §R como último bloco executável, preservando o `RAISE EXCEPTION` final de pacote parcial.

### 4.1 CHECK de `parent_table`

Via `pg_get_constraintdef(c.oid)` (nunca `pg_constraint.consrc`):
- `conname = 'user_op_attempts_parent_table_check'`;
- contém as quatro tabelas da whitelist final;
- não contém `user_status_change_ops`.

### 4.2 Parent guard

Via `pg_get_functiondef(...)`, `user_op_attempts_parent_guard`:
- contém as quatro tabelas permitidas;
- não contém `user_status_change_ops`.

### 4.3 Índice `uq_user_op_attempts_idem`

Via catálogos estruturados:
- `pg_index.indisunique = true`;
- `indrelid = 'public.user_op_attempts'::regclass`;
- `pg_index.indnkeyatts = 1`;
- `pg_index.indnatts = 1`;
- sem colunas `INCLUDE`;
- única coluna-chave resolvida por `pg_attribute` = `idempotency_key`;
- predicado obtido por `pg_get_expr(i.indpred, i.indrelid)`, normalizado (espaços e parênteses), equivalente a `idempotency_key IS NOT NULL`.

### 4.4 Ordem em `attempt_open`

Via `pg_get_functiondef(...)` e `strpos`:
- ambos os marcadores existem;
- `strpos(marker_history) > 0`;
- `strpos(marker_generic) > 0`;
- `strpos(marker_history) < strpos(marker_generic)`.

Nunca usar a primeira ocorrência genérica do texto `parent_terminal`.

## 5. Probes em `admin-users-test-plan-v18.md`

Atualizar `R3B344-T5` conforme §1.

Adicionar:
- **R3B345-T1** — `attempt_open`: parent `confirmed` + última attempt `confirmed` → `attempt_already_confirmed`.
- **R3B345-T2** — `attempt_open`: parent aberto + última attempt `confirmed` → `parent_state_inconsistent`.
- **R3B345-T3A** — `rpc_admin_user_attempt_open` com `parent_table='user_status_change_ops'` → `invalid_parent_table`; rejeição antes de SQL dinâmico, lock ou INSERT.
- **R3B345-T3B** — INSERT direto em `public.user_op_attempts` com `parent_table='user_status_change_ops'`, em fixture transacional controlada, rejeitado pelo CHECK e/ou pelo `user_op_attempts_parent_guard`.
- **R3B345-T4** — linha legada com `parent_table='user_status_change_ops'` faz o preflight de §2.1 abortar o ALTER, listando IDs.
- **R3B345-T5** — índice homônimo `uq_user_op_attempts_idem` com definição divergente faz o preflight de §3.2 abortar exibindo `indexdef` atual.
- **R3B345-T6** — duplicidade existente de `idempotency_key` faz o preflight de §3.1 abortar antes da criação do índice, listando chaves e IDs.

Regras dos probes pré-migração (T3B, T4, T5, T6), declaradas explicitamente no plano de testes:
1. montar o estado legado somente em transação isolada ou banco descartável;
2. executar apenas o trecho de preflight correspondente;
3. comprovar o bloqueio e a mensagem esperada;
4. executar rollback integral;
5. nunca adulterar o ambiente real para produzir o cenário.

## 6. Manifesto, hashes e empacotamento

`admin-users-v18-manifest.md` recebe a seção **r3-b.3.4.5** registrando:
- correção da ordem de `attempt_open`;
- retirada estrutural de `user_status_change_ops`;
- identificação dinâmica da constraint (0 / mais de 1 / exatamente 1);
- endurecimento de `uq_user_op_attempts_idem`;
- checks catalogais do §R;
- atualização do `R3B344-T5`;
- inclusão de `R3B345-T1` a `R3B345-T6`, com T3A e T3B separados;
- pendências documentais em `admin-users-unique-index-strategy-v18.md`, `admin-users-server-functions-v18.md` e demais arquivos fora do escopo.

`admin-users-v18-manifest.sha256`: recalcular SHA-256 dos 19 arquivos de `docs/` e reescrever com 19 linhas.

Empacotar os 19 arquivos em `/mnt/documents/admin-users-v18-review-r3-b.3.4.5.zip` e emitir `<presentation-artifact>` para o ZIP.

Ao concluir, reportar: SHA-256 externo do ZIP; quantidade total de arquivos (19); quatro arquivos alterados; TypeScript inalterado; §R como último bloco executável; item 6 parcial.

## Fora do escopo

- Nenhuma alteração em `src/`.
- Nenhuma alteração no TypeScript.
- Nenhuma migration real em `supabase/migrations/`.
- Nenhuma execução SQL.
- Nenhum DML no ambiente real.
- Nenhum arquivo adicional de `docs/` alterado.
- Nenhuma autorização de implementação.
