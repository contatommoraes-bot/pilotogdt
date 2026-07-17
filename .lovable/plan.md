# Fatia corretiva r3-b.3.4.5.5 — Revisão v18 (Item 6 parcial)

Pacote **exclusivamente documental**. Base = r3-b.3.4.5.4. Nenhuma execução SQL/DDL/DML, nenhuma migration real, nenhuma implementação. Nenhuma alteração em `src/`, `supabase/migrations/`, no SQL ou no TypeScript.

Invariâncias obrigatórias:
- `docs/admin-users-migration-v18.sql` byte a byte inalterado — SHA-256 = `b7e463729ec4c68af19683c8384b77b5d2bf9f74f9a5bc979facff6dcf5fba86`.
- `docs/admin-users-server-functions-v18.ts` byte a byte inalterado — SHA-256 = `23411cdc0dc07faa31450012093c511c2c94883500e44a96a60227129cba7776`.
- §R permanece intacto como último bloco executável.
- Item 6 permanece **parcial**. Nenhum avanço para r3-c.

## Escopo autorizado (3 arquivos)

- `docs/admin-users-test-plan-v18.md`
- `docs/admin-users-v18-manifest.md`
- `docs/admin-users-v18-manifest.sha256`

ZIP final = exatamente os 19 arquivos de v18. Os 16 demais permanecem byte a byte inalterados.

## 1. Correção de R3B21-T2 (plano de testes)

No teste "R3B21-T2 — Parent guard resolve schema por tabela", substituir a lista atual `('user_status_change_ops','user_auth_pending_ops','user_access_link_ops')` que resolve em `public.%I` pela regra coerente com a whitelist final:

- `user_auth_pending_ops` e `user_access_link_ops` → resolvem em `public.%I`;
- `user_invitation_requests` e `invitation_reconcile_ops` → resolvem em `admin_internal`;
- `user_status_change_ops` **fora da whitelist**;
- `parent_table='user_status_change_ops'` deve abortar com `invalid_parent_table` (ou erro equivalente contratado) **antes** de SQL dinâmico, lock ou INSERT.

Whitelist final dos quatro parents (não alterar):
```text
user_invitation_requests
user_auth_pending_ops
user_access_link_ops
invitation_reconcile_ops
```

## 2. Correção de R3A-T5 (plano de testes)

Em "R3A-T5 — Attempts multi-linha (S12 parcial)", remover a afirmação de que `user_status_change_ops` recebe `current_attempt_id`, `retries`, `abandoned`. Reescrever para registrar:

- `public.user_auth_pending_ops` recebe `current_attempt_id` (referencia `user_op_attempts.id`), `retries`, `abandoned`;
- `public.user_status_change_ops` permanece independente do contrato de attempts;
- `user_status_change_ops` não possui `current_attempt_id`, FK ou vínculo estrutural com `user_op_attempts`;
- A autoridade multi-attempt permanece em `public.user_op_attempts` para os quatro parents da whitelist final.

Preservar o restante do teste.

## 3. Revisão de consistência no plano de testes

Varrer o arquivo inteiro em busca de afirmações autoritativas ou resultados esperados incompatíveis com a arquitetura final:

- `user_status_change_ops` pertence à whitelist de attempts;
- `user_status_change_ops` é operação-pai de attempts;
- `user_status_change_ops` possui `current_attempt_id` ligado a `user_op_attempts`;
- `user_status_change_ops` recebe `retries`/`abandoned` pelo contrato de attempts.

Corrigir **somente** essas afirmações. **Preservar** referências legítimas em: testes de `parent_table` inválida, preflight de linhas legadas, verificação de ausência na whitelist, fluxo próprio de disable/reactivate, policies e auditoria próprias.

## 4. Manifesto

Adicionar seção **r3-b.3.4.5.5** registrando:

- correção de R3B21-T2 para a whitelist final de quatro parents;
- correção de R3A-T5 removendo `user_status_change_ops` do contrato de attempts;
- revisão de consistência das referências históricas no plano de testes;
- SQL byte a byte inalterado (`b7e46372…`);
- TypeScript byte a byte inalterado (`23411cdc…`);
- item 6 permanecendo parcial;
- nenhuma autorização de execução;
- nenhum avanço para r3-c.

Não reescrever o histórico das fatias anteriores; registrar claramente que esta fatia corrige expectativas de testes herdadas.

## 5. Hashes e empacotamento

- `admin-users-v18-manifest.sha256` mantém exatamente 19 linhas.
- Preservar a convenção autorreferente determinística (64 zeros → SHA-256 do arquivo normalizado → registro).
- Somente as 3 linhas dos arquivos alterados mudam; as demais 16 permanecem idênticas à r3-b.3.4.5.4.
- Gerar `/mnt/documents/admin-users-v18-review-r3-b.3.4.5.5.zip` com exatamente 19 arquivos.

## 6. Relatório final

Reportar:

- caminho do ZIP e SHA-256 externo completo;
- total de 19 arquivos;
- 3 arquivos alterados listados;
- 16 arquivos byte a byte inalterados;
- SQL SHA-256 = `b7e463729ec4c68af19683c8384b77b5d2bf9f74f9a5bc979facff6dcf5fba86`;
- TypeScript SHA-256 = `23411cdc0dc07faa31450012093c511c2c94883500e44a96a60227129cba7776`;
- nenhuma execução SQL/DDL/DML;
- §R intacto como último bloco executável;
- item 6 ainda parcial;
- nenhum avanço para r3-c.

Aguardar análise do usuário após entrega do ZIP.

## Fora do escopo

Nada em `src/`. Nada em TypeScript. Nada em SQL (`admin-users-migration-v18.sql` inalterado). Nenhuma migration real. Nenhuma execução. Nenhum outro arquivo de `docs/`. Nenhum avanço para r3-c.
