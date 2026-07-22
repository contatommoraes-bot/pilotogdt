# F0.4 — Decisões arquiteturais consolidadas pré-F1

Status: **APROVADO como diretriz oficial**  
Escopo: baseline arquitetural para planejamento da F1  
Autorização: esta baseline **não autoriza** implementação, SQL, migration
ou início da F1.

Estas três decisões são vinculantes para qualquer artefato F1 subsequente
(plano, contratos, migrations, Edge Function, RPCs, testes).

---

## D1 — Finalização transacional em RPC PostgreSQL

A finalização de uma ingestão PCP deverá ser realizada por uma **única
RPC transacional** executada no PostgreSQL. A Edge Function `/commit`
(ou equivalente) invocará essa RPC e não poderá executar as etapas de
finalização por múltiplas chamadas independentes.

Dentro da mesma transação, a RPC deverá:

1. Validar o `processing_lease` vigente (token, versão, expiração e
   titularidade do attempt).
2. Finalizar o registro em `import_batches` associado à tentativa.
3. Atualizar os contadores da tentativa (`pcp_ingestion_attempts`:
   linhas lidas, inseridas, ignoradas, com erro etc.).
4. Marcar `pcp_ingestion_attempts` como `succeeded` ou como o estado
   de falha correspondente (`failed_*`) segundo a máquina de estados.
5. Atualizar o estado agregado em `pcp_ingestions` (última tentativa,
   status agregado, timestamps).

Regra obrigatória:

> **Ou todas as alterações são confirmadas juntas, ou nenhuma é
> persistida.**

Consequências para F1:

- Não será aceita finalização composta por múltiplas chamadas
  independentes da Edge Function.
- A Edge Function nunca escreverá diretamente em
  `pcp_ingestion_attempts` ou `pcp_ingestions` durante a finalização;
  toda mutação de fechamento passa pela RPC.
- Falhas parciais internas (ex.: erro ao atualizar contadores) devem
  provocar `ROLLBACK` completo. A resposta ao chamador deve refletir
  esse rollback (nenhum estado terminal registrado indevidamente).
- Idempotência: a RPC deverá ser idempotente quando invocada com o
  mesmo `attempt_id` + `reservation_token` já finalizados, retornando
  o resultado terminal previamente persistido sem reabrir a transação.

---

## D2 — Conflito de integridade: código externo neutro

O contrato externo **não deverá** tentar diferenciar
`object_path_conflict` de `sha_mismatch` quando essa distinção não
puder ser comprovada de forma determinística no ponto de decisão.

Contrato externo obrigatório:

- **Código de erro:** `content_integrity_conflict`
- **Mensagem sugerida:** `"The uploaded content failed integrity validation."`
- **HTTP status:** conforme convenção já adotada para falhas de
  validação de conteúdo (a definir no Plano F1, mantendo consistência
  com os demais erros neutros).

A resposta **não poderá** expor:

- SHA esperado;
- SHA calculado;
- `internal_path` / path interno de Storage;
- tokens (`upload_token`, `reservation_token`, lease token);
- detalhes de Storage (bucket, provider, cabeçalhos internos).

Auditoria interna:

- Poderá registrar apenas os fatos determinísticos disponíveis no
  momento da falha (ex.: `sha_expected_present=true`,
  `object_exists=true`, `attempt_id`, `reservation_token_version`).
- Quando a causa exata **não puder** ser comprovada, registrar
  `cause = 'unknown'` ou `cause = 'integrity_mismatch'`.
- **Proibido** inferir ou registrar `object_path_conflict` sem
  evidência determinística. Da mesma forma, `sha_mismatch` só pode
  ser registrado internamente quando os dois SHAs foram efetivamente
  comparados no fluxo.

---

## D3 — Sanitização do workflow em modo *fail closed*

A publicação de artifacts em qualquer workflow relacionado ao
pipeline PCP deverá operar em **modo fail closed**.

Antes de qualquer `upload-artifact`, o workflow deverá varrer
**todos** os arquivos destinados ao artifact em busca de:

- senhas;
- tokens (incluindo `service_role`, `anon`, `upload_token`, lease
  tokens, tokens de CI);
- JWTs;
- chaves (privadas, de API, HMAC);
- URLs com credencial embutida (`https://user:pass@…`);
- quaisquer outros secrets conhecidos do ambiente.

Caso qualquer ocorrência seja encontrada, o workflow deverá:

1. **Impedir** a publicação do artifact (nenhum upload, nem parcial).
2. **Encerrar a etapa com erro** (exit code não-zero).
3. **Manter o cleanup obrigatório** de diretórios temporários,
   containers e stack local, independentemente da falha.
4. **Nunca** publicar parcialmente o diretório contaminado (não é
   permitido "publicar o que sobrar" após remoção seletiva).

Abrangência da sanitização:

- Logs de execução agregados no diretório de relatório.
- Arquivos de ambiente (`.env*`, `versions.txt`, etc.).
- Relatórios Markdown e JSON gerados pelo harness.
- Saídas de comandos (`deno info`, `deno bundle`, `supabase status`,
  etc.).
- Arquivos agregados (bundles, dumps, exports) incluídos no artifact.

Regra operacional:

> A ausência de secrets é **pré-condição** para o upload, não uma
> verificação posterior.

---

## Rastreabilidade

- Origem: mensagem de decisão consolidada pré-F1 (esta rodada).
- Substitui / consolida as pendências registradas no fechamento da
  F0.2 (`F0-2-local-signed-upload-poc.md`, seção de pendências
  obrigatórias antes da F1).
- Deve ser referenciada por: Plano Técnico F1, contratos de API F1,
  migrations F1, testes F1 e qualquer revisão de workflow relacionada.

## Escopo do que **não** foi feito nesta rodada

- Nenhum código de produção alterado.
- Nenhum SQL ou migration criado.
- Nenhuma alteração em Edge Function, harness ou workflow.
- F0.2 não reexecutada.
- F1 **não** iniciada e **não** autorizada.
