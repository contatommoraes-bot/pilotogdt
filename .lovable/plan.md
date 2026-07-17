# Fatia corretiva r3-b.3.4.5.3 — Revisão v18 (Item 6 parcial)

Pacote **exclusivamente documental**. Base = r3-b.3.4.5.2. Nenhuma execução SQL/DDL/DML, nenhuma migration real, nenhuma implementação. Nenhuma alteração em `src/` ou `supabase/migrations/`. TypeScript byte a byte inalterado — SHA-256 obrigatório `23411cdc0dc07faa31450012093c511c2c94883500e44a96a60227129cba7776`. §R permanece como último bloco executável e termina exatamente com:

```sql
RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
```

Item 6 permanece **parcial**.

## Escopo autorizado (4 arquivos)

- `docs/admin-users-migration-v18.sql`
- `docs/admin-users-test-plan-v18.md`
- `docs/admin-users-v18-manifest.md`
- `docs/admin-users-v18-manifest.sha256`

ZIP final = exatamente os 19 arquivos de v18. Os 15 demais permanecem byte a byte inalterados.

## 1. Unificar preflight + CREATE de `uq_user_op_attempts_idem` (§3.2)

Em `docs/admin-users-migration-v18.sql`, colapsar preflight e criação em **um único bloco DO**:

1. Localizar `public.uq_user_op_attempts_idem` por nome em `pg_class + pg_namespace` (sem filtrar `indrelid`).
2. Se **nenhum objeto** existir, executar dentro do mesmo bloco:
   ```sql
   CREATE UNIQUE INDEX uq_user_op_attempts_idem
     ON public.user_op_attempts(idempotency_key)
     WHERE idempotency_key IS NOT NULL;
   ```
   e encerrar o bloco.
3. Se **um objeto existir**, executar no mesmo bloco todas as validações já implementadas:
   - é índice (aborta se não for, exibindo o tipo encontrado);
   - `indrelid = 'public.user_op_attempts'::regclass` (aborta com `indexdef` se diferente);
   - `indisunique=true`, `indnkeyatts=1`, `indnatts=1`, sem `INCLUDE`;
   - única coluna-chave = `idempotency_key`;
   - predicado normalizado exclusivamente equivalente a `idempotency_key IS NOT NULL`.
   Índice válido pré-existente é preservado, sem tentativa de recriação.

**Remover integralmente** o segundo bloco `DO` que voltava a consultar apenas o nome e criava o índice quando `v_relkind IS NULL`. Nenhuma segunda consulta name-only pode restar.

**Regra de concorrência** — Não pode existir janela de aceite silencioso entre a validação e o CREATE. Uma colisão concorrente deve produzir erro bloqueante, nunca ser capturada ou ignorada:

- resolução, validação e decisão de CREATE ficam no mesmo bloco DO;
- não pode existir uma segunda consulta name-only;
- se nenhum objeto existir na consulta inicial, executar o CREATE diretamente;
- se um objeto homônimo surgir concorrentemente antes do CREATE, o CREATE deve falhar naturalmente;
- não capturar nem ignorar `duplicate_table`, `duplicate_object`, `duplicate_relation` ou erro equivalente para continuar silenciosamente;
- nunca considerar a operação aprovada sem que o índice correto exista e seja posteriormente validado pelo §R.

## 2. Comentários e manifesto

- Corrigir comentários no SQL para refletirem que **um único bloco** resolve, valida e (quando necessário) cria o índice; não há segundo bloco name-only; nenhum aceite silencioso; colisão concorrente é erro bloqueante.
- No manifesto (`admin-users-v18-manifest.md`) adicionar seção **r3-b.3.4.5.3** registrando: unificação preflight+CREATE em um único bloco DO; remoção efetiva do segundo bloco; regra de concorrência (erro bloqueante, sem captura de `duplicate_*`); inclusão de R3B3453-T1 e R3B3453-T2; TypeScript inalterado; item 6 parcial; nenhum avanço para r3-c.
- Revisar a seção r3-b.3.4.5.2 para não declarar já unificada a decisão de criação — r3-b.3.4.5.3 substitui aquela nota.

## 3. Plano de testes

Em `admin-users-test-plan-v18.md`, seção "Probes r3-b.3.4.5.3":

- **R3B3453-T1** — sem qualquer objeto `public.uq_user_op_attempts_idem`, em transação isolada / banco descartável, executar o bloco único de §3.2. Esperado: índice criado exatamente conforme especificação (tabela correta, `indisunique=true`, `indnkeyatts=1`, `indnatts=1`, sem `INCLUDE`, coluna-chave `idempotency_key`, predicado `idempotency_key IS NOT NULL`). Rollback integral.
- **R3B3453-T2** — criar previamente o índice correto e executar o bloco único novamente. Esperado: validado e preservado; nenhuma tentativa de recriação; sem erros. Rollback integral.

## 4. Hashes e empacotamento

- Recalcular hashes dos 4 arquivos alterados; manter os 15 restantes inalterados.
- `admin-users-v18-manifest.sha256` mantém exatamente 19 linhas, preservando a convenção autorreferente determinística já validada (64 zeros → SHA-256 do arquivo normalizado → registro do valor).
- Gerar `/mnt/documents/admin-users-v18-review-r3-b.3.4.5.3.zip` com os 19 arquivos. Somente os quatro autorizados diferem da r3-b.3.4.5.2.

## 5. Relatório final

- caminho e SHA-256 externo do ZIP;
- 19 arquivos, 4 alterados listados, 15 byte a byte inalterados;
- SHA-256 do TypeScript = `23411cdc0dc07faa31450012093c511c2c94883500e44a96a60227129cba7776`;
- ausência de alterações em `src/` e `supabase/migrations/`;
- nenhuma execução SQL/DDL/DML;
- §R como último bloco executável, terminando exatamente com:

  ```sql
  RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
  ```

- item 6 ainda parcial; nenhum avanço para r3-c.

Aguardar análise do usuário após entrega do ZIP.

## Fora do escopo

Nada em `src/`. Nada em TypeScript. Nenhuma migration real. Nenhuma execução SQL. Nenhum DML. Nenhum outro arquivo de `docs/`. Nenhum avanço para r3-c. Nenhuma autorização de implementação.
