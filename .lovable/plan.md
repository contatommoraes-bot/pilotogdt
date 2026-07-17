# Fatia corretiva r3-b.3.4.5.2 — Revisão v18 (Item 6 parcial)

Pacote **exclusivamente documental**. Nenhuma execução SQL/DDL/DML, nenhuma migration real, nenhuma implementação. Nenhuma alteração em `src/` ou `supabase/migrations/`. TypeScript byte a byte inalterado (SHA-256 obrigatório `23411cdc0dc07faa31450012093c511c2c94883500e44a96a60227129cba7776`). §R permanece como último bloco executável e termina exatamente com:

```sql
RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
```

Item 6 permanece **parcial**.

## Escopo autorizado (4 arquivos, base = r3-b.3.4.5.1)

- `docs/admin-users-migration-v18.sql`
- `docs/admin-users-test-plan-v18.md`
- `docs/admin-users-v18-manifest.md`
- `docs/admin-users-v18-manifest.sha256`

ZIP final = exatamente os 19 arquivos de v18. Nenhum outro arquivo pode mudar.

## 1. Conclusão da retirada estrutural de `user_status_change_ops` do contrato de attempts

Remover de `docs/admin-users-migration-v18.sql`: `ALTER TABLE public.user_status_change_ops` adicionando `current_attempt_id`; FK `current_attempt_id` → `public.user_op_attempts`; `retries` e `abandoned` vinculados a attempts; índices/constraints exclusivos desse vínculo; verificação em §R que exige `user_status_change_ops.current_attempt_id`; comentários que a incluam entre operações-pai de `user_op_attempts` ou lhe atribuam autoridade no ciclo de vida de attempts; a nota transitória da r3-b.3.4.5.1 que adiava a retirada.

**Não adicionar `DROP COLUMN`** — pacote é documento substitutivo inerte.

**Não remover**: a tabela, campos/estruturas próprios do fluxo de status, funções independentes, policies, índices próprios, nem estruturas de disable/reactivate independentes de `user_op_attempts`.

`user_status_change_ops` pode continuar aparecendo em contextos legítimos (fluxo próprio, preflight de linhas legadas, teste de `parent_table` inválida, exclusão da whitelist de attempts, policies/auditoria próprias). Nunca como parent de attempts, nunca com FK/`current_attempt_id` ligados a `user_op_attempts`.

## 2. Preflight de `uq_user_op_attempts_idem` — resolução por nome

Substituir o preflight atual (eliminar o segundo bloco que só verifica nome e pula o `CREATE`):

1. Localizar em `pg_class + pg_namespace` qualquer objeto `public.uq_user_op_attempts_idem` (sem filtrar `indrelid` na busca inicial).
2. Nenhum objeto: nome disponível; `CREATE` só após todos os demais preflights.
3. Objeto não índice: abortar antes do `CREATE`, informando o tipo encontrado.
4. Índice encontrado: carregar `pg_index` por `indexrelid` e exigir `i.indrelid = 'public.user_op_attempts'::regclass`; tabela diferente aborta imediatamente; exibir `indexdef` via `pg_indexes`/`pg_get_indexdef`.
5. Só após confirmar a tabela correta, validar cumulativamente: `indisunique=true`, `indnkeyatts=1`, `indnatts=1`, sem `INCLUDE`, única coluna-chave = `idempotency_key`, predicado normalizado equivalente exclusivamente a `idempotency_key IS NOT NULL`.

Não usar `CREATE UNIQUE INDEX IF NOT EXISTS` como validação. Índice válido pré-existente não é recriado. Ausência total de homônimo → criar exatamente:

```sql
CREATE UNIQUE INDEX uq_user_op_attempts_idem
  ON public.user_op_attempts(idempotency_key)
  WHERE idempotency_key IS NOT NULL;
```

## 3. §R

Preservar todas as verificações catalogais. Manter `i.indrelid = 'public.user_op_attempts'::regclass`. Adicionar verificação de que `public.uq_user_op_attempts_idem` é efetivamente índice associado à tabela correta — não apenas relação homônima. §R continua como último bloco executável e mantém o `RAISE EXCEPTION` final exato.

## 4. Plano de testes

Corrigir "Seis probes bloqueantes adicionais" → **"Oito probes bloqueantes adicionais"**. Manter T1, T2, T3A, T3B, T4, T5A, T5B, T6.

Nova seção **"Probes r3-b.3.4.5.2"**:

- **R3B3452-T1** — índice homônimo em outra tabela: sem o índice real, criar tabela descartável e nela um índice `uq_user_op_attempts_idem`; executar só o preflight. Esperado: aborto antes do `CREATE`, mensagem indicando associação a tabela diferente, `indexdef` exibido, rollback integral.
- **R3B3452-T2** — objeto não índice homônimo: sem o índice real, criar objeto não índice em `public` com nome `uq_user_op_attempts_idem`; executar só o preflight. Esperado: aborto antes do `CREATE`, mensagem indicando que o homônimo não é índice, rollback integral.

Ambos: estado montado apenas em transação isolada/banco descartável; só preflight; comprovar bloqueio e mensagem; rollback integral; nenhuma adulteração do ambiente real.

## 5. Manifesto

Nova seção **r3-b.3.4.5.2** registrando: conclusão efetiva da retirada estrutural de `user_status_change_ops`; remoção de `current_attempt_id`, FK, `retries`, `abandoned`; remoção do check em §R; correção dos comentários autoritativos; "seis probes" → "oito probes"; preflight detectando índice homônimo em tabela diferente; detecção de objeto homônimo não índice; inclusão de R3B3452-T1 e R3B3452-T2; TypeScript byte a byte inalterado; item 6 parcial; nenhuma autorização de execução; nenhum avanço para r3-c.

Revisar a seção r3-b.3.4.5.1 para **não** declarar retirada estrutural concluída naquela fatia. Registrar que r3-b.3.4.5.2 substitui a nota transitória da r3-b.3.4.5.1.

## 6. `admin-users-v18-manifest.sha256`

Exatamente 19 linhas. 18 convencionais (verificáveis com `sha256sum -c` após excluir a autorreferente). Linha autorreferente mantém convenção determinística (64 zeros → SHA-256 do arquivo normalizado → registro do valor → documentação do comando; sem alegar compatibilidade direta com `sha256sum -c`).

## 7. Empacotamento

Gerar `/mnt/documents/admin-users-v18-review-r3-b.3.4.5.2.zip` com exatamente 19 arquivos. Apenas os quatro autorizados podem diferir da r3-b.3.4.5.1.

## 8. Relatório final

- caminho completo do ZIP;
- SHA-256 externo do ZIP;
- total de 19 arquivos;
- 4 arquivos alterados listados;
- confirmação dos 15 arquivos byte a byte inalterados;
- SHA-256 do TypeScript = `23411cdc0dc07faa31450012093c511c2c94883500e44a96a60227129cba7776`;
- ausência de alterações em `src/` e `supabase/migrations/`;
- nenhuma execução SQL/DDL/DML;
- §R como último bloco executável;
- `RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';` preservado;
- item 6 ainda parcial;
- nenhum avanço para r3-c.

Aguardar análise do usuário após a entrega do ZIP.

## Fora do escopo

Nada em `src/`. Nada em TypeScript. Nenhuma migration real. Nenhuma execução SQL. Nenhum DML. Nenhum outro arquivo de `docs/`. Nenhum avanço para r3-c. Nenhuma autorização de implementação.
