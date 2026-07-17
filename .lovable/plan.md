# Geração do pacote documental r3-b.3.4.5.1 — Revisão v18 (Item 6 parcial)

Aprovado exclusivamente para gerar `/mnt/documents/admin-users-v18-review-r3-b.3.4.5.1.zip`. Nenhuma execução SQL/DDL/DML, nenhuma migration real, nenhuma implementação. Nenhuma alteração em `src/` ou `supabase/migrations/`. TypeScript byte a byte inalterado. §R permanece como último bloco executável e termina exatamente com:

```sql
RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
```

Item 6 permanece **parcial** após a entrega.

## Escopo autorizado (4 arquivos)

- `docs/admin-users-migration-v18.sql`
- `docs/admin-users-test-plan-v18.md`
- `docs/admin-users-v18-manifest.md`
- `docs/admin-users-v18-manifest.sha256`

ZIP mantém exatamente os 19 arquivos da revisão v18. Nenhum outro arquivo de `docs/` pode ser alterado.

## 1. Preflight de `uq_user_op_attempts_idem` — validação catalogal estruturada

Substituir integralmente a checagem textual (`ILIKE` sobre `indexdef`) por validação catalogal estruturada usando `pg_class`, `pg_namespace`, `pg_index`, `pg_attribute`. `pg_indexes` só para diagnóstico legível.

Antes de qualquer `CREATE UNIQUE INDEX`, existindo índice homônimo `public.uq_user_op_attempts_idem`, exigir cumulativamente:

- schema = `public`;
- nome = `uq_user_op_attempts_idem`;
- `i.indrelid = 'public.user_op_attempts'::regclass`;
- `i.indisunique = true`;
- `i.indnkeyatts = 1`;
- `i.indnatts = 1`;
- nenhuma coluna `INCLUDE`;
- uma única coluna-chave;
- coluna-chave, via `pg_attribute`, exatamente `idempotency_key`;
- predicado por `pg_get_expr(i.indpred, i.indrelid)`, normalizado, equivalente exclusivamente a `idempotency_key IS NOT NULL`.

Qualquer divergência aborta antes do `CREATE`, exibindo `indexdef` atual. `CREATE UNIQUE INDEX IF NOT EXISTS` não é mecanismo de validação. O `CREATE` só ocorre com ausência do índice homônimo e aprovação de todos os preflights.

## 2. §R — validação catalogal do índice

Incluir explicitamente `i.indrelid = 'public.user_op_attempts'::regclass`. Preservar `indisunique=true`, `indnkeyatts=1`, `indnatts=1`, sem `INCLUDE`, coluna-chave única via `pg_attribute` = `idempotency_key`, predicado normalizado equivalente exclusivamente a `idempotency_key IS NOT NULL`. §R permanece como último bloco executável; `RAISE EXCEPTION` final preservado exatamente.

## 3. Retirada estrutural completa de `user_status_change_ops` do contrato de attempts

Remover do corpo documental da migration:

- adição de `current_attempt_id` em `user_status_change_ops` apontando para `user_op_attempts`;
- FK correspondente;
- índices exclusivos desse vínculo;
- campos `retries`, `abandoned` ou equivalentes exclusivos ao contrato de attempts;
- verificações em §R que exijam `user_status_change_ops.current_attempt_id`;
- comentários autoritativos classificando `user_status_change_ops` como parent de attempts;
- referências estruturais que a incluam na autoridade/ciclo de vida de `user_op_attempts`.

**Não remover** a tabela, suas funções próprias, nem estruturas independentes de disable/reactivate. Nenhum DROP/DELETE/UPDATE/INSERT no ambiente real.

## 4. Plano de testes — oito probes

Corrigir contagem para **oito/8**: R3B345-T1, T2, T3A, T3B, T4, T5A, T5B, T6.

- **R3B345-T5A** — índice com `INCLUDE (state)` divergente: só preflight; aborto antes do `CREATE`; exibir `indexdef`; identificar `indnatts <> indnkeyatts`; rollback integral.
- **R3B345-T5B** — índice com predicado adicional `state='started'` divergente: só preflight; aborto antes do `CREATE`; exibir `indexdef`; rejeitar predicado adicional; rollback integral.

Probes pré-migração **T3B, T4, T5A, T5B, T6**: estado legado apenas em transação isolada/banco descartável; executar somente preflight; comprovar bloqueio e mensagem; rollback integral; nunca adulterar ambiente real.

## 5. Invariância do TypeScript

`docs/admin-users-server-functions-v18.ts` permanece byte a byte inalterado. SHA-256 esperado:

```
23411cdc0dc07faa31450012093c511c2c94883500e44a96a60227129cba7776
```

Qualquer valor diferente bloqueia a entrega.

## 6. Manifesto — seção r3-b.3.4.5.1

Em `admin-users-v18-manifest.md`, registrar:

- substituição da checagem textual por validação catalogal estruturada;
- inclusão explícita de `indrelid` no §R;
- rejeição de `INCLUDE`;
- rejeição de predicado adicional;
- retirada estrutural completa de `user_status_change_ops` do contrato de attempts;
- contagem corrigida para oito probes;
- divisão em R3B345-T5A e R3B345-T5B;
- invariância do TypeScript e SHA-256 esperado;
- manutenção do item 6 como parcial;
- manutenção da proibição de execução;
- pendências documentais fora do escopo.

Não declarar o item 6 concluído.

## 7. `admin-users-v18-manifest.sha256` — convenção determinística

18 linhas não autorreferentes: SHA-256 convencional, verificáveis com `sha256sum -c` após excluir a linha autorreferente.

Linha autorreferente (determinística):

1. gerar arquivo com 19 linhas;
2. substituir temporariamente o hash autorreferente por 64 caracteres `0`;
3. calcular SHA-256 do arquivo completo normalizado;
4. registrar o resultado no campo autorreferente;
5. documentar no manifesto o comando/script exato para reproduzir;
6. não alegar compatibilidade direta com `sha256sum -c` para a linha autorreferente.

Manifesto documenta separadamente: comando de validação das 18 linhas convencionais; comando/script da linha autorreferente; normalização por 64 zeros; determinismo. Recalcular e reescrever com exatamente 19 linhas.

## 8. Empacotamento

Gerar `/mnt/documents/admin-users-v18-review-r3-b.3.4.5.1.zip` com exatamente os 19 arquivos de v18. Apenas os quatro autorizados podem diferir em relação a r3-b.3.4.5.

## 9. Relatório final

- caminho completo do ZIP;
- SHA-256 externo do ZIP;
- total de arquivos no ZIP: 19;
- lista dos quatro arquivos alterados;
- confirmação de que nenhum outro arquivo mudou;
- SHA-256 de `docs/admin-users-server-functions-v18.ts` e confirmação de `23411cdc0dc07faa31450012093c511c2c94883500e44a96a60227129cba7776`;
- TypeScript byte a byte inalterado;
- ausência de alterações em `src/` e `supabase/migrations/`;
- nenhuma execução SQL/DDL/DML;
- §R permanece como último bloco executável;
- §R termina exatamente com:

  ```sql
  RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
  ```

- item 6 permanece parcial.

Após entrega do ZIP, aguardar análise do usuário antes de qualquer avanço.

## Fora do escopo

Nada em `src/`. Nada em TypeScript. Nenhuma migration real. Nenhuma execução SQL. Nenhum DML. Nenhum outro arquivo de `docs/`. Nenhum avanço para r3-c. Nenhuma autorização de implementação.
