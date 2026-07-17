
# Fatia corretiva r3-b.3.4.5.4 — Revisão v18 (Item 6 parcial)

Pacote **exclusivamente documental**. Base = r3-b.3.4.5.3. Nenhuma execução SQL/DDL/DML, nenhuma migration real, nenhuma implementação. Nenhuma alteração em `src/` ou `supabase/migrations/`. TypeScript byte a byte inalterado — SHA-256 obrigatório de `docs/admin-users-server-functions-v18.ts` = `23411cdc0dc07faa31450012093c511c2c94883500e44a96a60227129cba7776`. §R permanece como último bloco executável e termina exatamente com:

```sql
RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
```

Item 6 permanece **parcial**. Nenhum avanço para r3-c.

## Escopo autorizado (4 arquivos)

- `docs/admin-users-migration-v18.sql`
- `docs/admin-users-test-plan-v18.md`
- `docs/admin-users-v18-manifest.md`
- `docs/admin-users-v18-manifest.sha256`

ZIP final = exatamente os 19 arquivos de v18. Os 15 demais permanecem byte a byte inalterados.

## 1. Concluir retirada estrutural de `user_status_change_ops` do contrato de attempts

Em `docs/admin-users-migration-v18.sql`:

- Remover integralmente o bloco `ALTER TABLE public.user_status_change_ops ADD COLUMN IF NOT EXISTS current_attempt_id ... retries ... abandoned ...`.
- Remover qualquer FK entre `user_status_change_ops` e `user_op_attempts`, e qualquer índice ou constraint exclusivo desse vínculo.
- Remover qualquer comentário que classifique `user_status_change_ops` como operação-pai de `user_op_attempts` ou lhe atribua autoridade no ciclo de attempts.
- Remover no §R o check positivo que exige `user_status_change_ops.current_attempt_id`.
- Remover qualquer afirmação de que `current_attempt_id`, `retries` ou `abandoned` em `user_status_change_ops` fazem parte do contrato de attempts.

Não adicionar DROP COLUMN, DROP CONSTRAINT ou migração corretiva — o pacote é um documento substitutivo inerte e nenhuma versão parcial foi autorizada para execução.

Não remover:

- a tabela public.user_status_change_ops;
- suas colunas próprias e independentes;
- suas funções;
- suas policies;
- seus índices próprios;
- estruturas independentes utilizadas pelo fluxo de disable/reactivate.

Após a correção, user_status_change_ops pode aparecer somente em contextos legítimos:

- seu fluxo próprio;
- policies e auditoria próprias;
- preflight de linhas legadas em user_op_attempts;
- testes de parent_table inválida;
- verificações de que não pertence à whitelist de attempts.

user_status_change_ops nunca pode permanecer como parent de attempts nem possuir current_attempt_id, foreign key, índice ou vínculo estrutural com public.user_op_attempts.

Preservar integralmente o bloco único §3.2 entregue em r3-b.3.4.5.3. **Não** reintroduzir segundo bloco name-only nem `CREATE UNIQUE INDEX IF NOT EXISTS` para `uq_user_op_attempts_idem`.

## 2. Corrigir contagem e casos dos probes r3-b.3.4.5

Em `admin-users-test-plan-v18.md`, substituir "Seis probes bloqueantes adicionais" por "Oito probes bloqueantes adicionais". Lista correta:

```text
R3B345-T1
R3B345-T2
R3B345-T3A
R3B345-T3B
R3B345-T4
R3B345-T5A
R3B345-T5B
R3B345-T6
```

Remover o caso genérico `R3B345-T5` e substituí-lo por:

- **R3B345-T5A — índice homônimo com INCLUDE**: em transação isolada / banco descartável, criar `CREATE UNIQUE INDEX uq_user_op_attempts_idem ON public.user_op_attempts(idempotency_key) INCLUDE (state) WHERE idempotency_key IS NOT NULL;` e executar somente o bloco §3.2. Esperado: aborto antes de qualquer aceite, mensagem com `indexdef` atual, identificação de `indnatts <> indnkeyatts`, rollback integral.
- **R3B345-T5B — índice com predicado adicional**: em transação isolada / banco descartável, criar `CREATE UNIQUE INDEX uq_user_op_attempts_idem ON public.user_op_attempts(idempotency_key) WHERE idempotency_key IS NOT NULL AND state = 'started';` e executar somente o bloco §3.2. Esperado: aborto, mensagem com `indexdef` atual, rejeição do predicado adicional, rollback integral.

Atualizar todos os totais e textos de encerramento que mencionem seis ou sete probes para **oito**.

## 3. Incorporar probes r3-b.3.4.5.2 omitidos

Adicionar seção "Probes r3-b.3.4.5.2" com:

- **R3B3452-T1 — índice homônimo associado a outra tabela**: em ambiente isolado, garantir ausência do índice correto, criar tabela descartável e nela um índice chamado `uq_user_op_attempts_idem`, executar somente o bloco §3.2. Esperado: aborto antes do CREATE correto, mensagem indicando associação a tabela diferente, exibição do `indexdef` atual, rollback integral.
- **R3B3452-T2 — objeto não índice homônimo**: em ambiente isolado, garantir ausência do índice correto, criar em `public` um objeto não índice chamado `uq_user_op_attempts_idem`, executar somente o bloco §3.2. Esperado: aborto, mensagem indicando que o objeto homônimo não é índice, rollback integral.

Ambos declaram explicitamente: ambiente isolado ou banco descartável; execução somente do trecho correspondente; comprovação da mensagem esperada; rollback integral; nenhuma adulteração do ambiente real.

Preservar R3B3453-T1 e R3B3453-T2.

## 4. Endurecer verificação independente do índice no §R (§4.3)

Além das verificações existentes, carregar explicitamente `i.indrelid` e exigir `i.indrelid = 'public.user_op_attempts'::regclass`. Resolver o objeto pelo nome em `public` e confirmar cumulativamente:

- objeto é efetivamente índice;
- associado a `public.user_op_attempts`;
- `indisunique = true`, `indnkeyatts = 1`, `indnatts = 1`, sem `INCLUDE`;
- única coluna-chave = `idempotency_key`;
- predicado exclusivamente equivalente a `idempotency_key IS NOT NULL`.

Se o índice existir associado a outra tabela, §R aborta com mensagem explícita indicando a tabela incorreta — não tratar como "índice ausente". §R permanece como último bloco executável.

## 5. Manifesto

Adicionar seção **r3-b.3.4.5.4** registrando: conclusão efetiva da retirada estrutural de `user_status_change_ops` do contrato de attempts; remoção documental de `current_attempt_id`, FK, `retries` e `abandoned` vinculados a attempts; remoção do check positivo de `current_attempt_id` no §R; correção de seis para oito probes; substituição de `R3B345-T5` por `T5A`/`T5B`; incorporação de `R3B3452-T1`/`T2`; preservação de `R3B3453-T1`/`T2`; inclusão explícita de `indrelid` no §R; preservação do bloco único §3.2 da r3-b.3.4.5.3; TypeScript byte a byte inalterado; item 6 parcial; nenhuma autorização de execução; nenhum avanço para r3-c.

Corrigir seções históricas sem atribuir retroativamente às fatias anteriores algo que elas não entregaram. A seção r3-b.3.4.5 deve registrar que a retirada do CHECK e da whitelist ocorreu naquela fatia, mas a excisão mecânica das colunas e FK só foi concluída em r3-b.3.4.5.4. Remover declaração de que `R3B3452-T1`/`T2` foram deliberadamente omitidos. Corrigir qualquer referência a `R3B345-T5` singular.

## 6. Hashes

`admin-users-v18-manifest.sha256` mantém 19 linhas. As 18 não autorreferentes usam SHA-256 convencional. A linha autorreferente mantém a convenção determinística (64 zeros → SHA-256 do arquivo normalizado → registro), documentando o comando de validação e não alegando compatibilidade direta com `sha256sum -c`.

## 7. Empacotamento

Gerar `/mnt/documents/admin-users-v18-review-r3-b.3.4.5.4.zip` com exatamente 19 arquivos; somente os 4 autorizados diferem da r3-b.3.4.5.3.

## 8. Relatório final

Reportar: caminho do ZIP; SHA-256 externo; 19 arquivos; 4 alterados listados; 15 byte a byte inalterados; SHA-256 do TypeScript = `23411cdc0dc07faa31450012093c511c2c94883500e44a96a60227129cba7776`; nenhuma alteração em `src/` ou `supabase/migrations/`; nenhuma execução SQL/DDL/DML; bloco único §3.2 preservado; §R como último bloco executável terminando exatamente com:

```sql
RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
```

Item 6 parcial; nenhum avanço para r3-c.

Aguardar análise do usuário após entrega do ZIP.

## Fora do escopo

Nada em `src/`. Nada em TypeScript. Nenhuma migration real. Nenhuma execução SQL. Nenhum DML. Nenhum outro arquivo de `docs/`. Nenhum avanço para r3-c. Nenhuma autorização de implementação.
