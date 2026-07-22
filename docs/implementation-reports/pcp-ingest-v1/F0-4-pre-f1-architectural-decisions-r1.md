# F0.4-r1 — Decisões arquiteturais consolidadas pré-F1

Status: **APROVADO como diretriz oficial (revisão r1)**  
Escopo: baseline arquitetural vinculante para o planejamento da F1.  
Autorização: esta baseline **não autoriza** implementação, SQL, migration,
deploy ou início da execução da F1.

Substitui integralmente `F0-4-pre-f1-architectural-decisions.md` (r0).
Qualquer artefato F1 subsequente (plano, contratos, migrations, RPCs,
Edge Function, workflow, testes) deve referenciar esta revisão.

---

## D1 — Finalização transacional em RPC PostgreSQL

A finalização de uma ingestão PCP deverá ser realizada por uma **única
RPC transacional** executada no PostgreSQL. A Edge Function nunca
executará a finalização por múltiplas chamadas independentes e nunca
escreverá diretamente em `pcp_ingestion_attempts` ou `pcp_ingestions`
durante a finalização — toda mutação de fechamento passa pela RPC.

### Identidade da finalização

A RPC **não** usará `reservation_token` como identidade da finalização.
A primeira finalização de uma tentativa deverá receber, no mínimo:

- `attempt_id`;
- `processing_lease_token` (ou material equivalente validável cujo
  hash esteja persistido na linha de `pcp_ingestion_attempts`);
- resultado terminal proposto (`succeeded` ou variante `failed_*`);
- contadores apresentados (linhas lidas, inseridas, ignoradas, com
  erro etc.) e/ou digest do payload de finalização.

Antes de qualquer mutação a RPC deverá:

1. Localizar a tentativa por `attempt_id` sob `SELECT ... FOR UPDATE`.
2. Validar hash, versão, titularidade e expiração do
   `processing_lease` vigente contra o material recebido.
3. Validar o resultado proposto contra a máquina de estados.
4. Validar os contadores/digest apresentados.

### Mutação transacional

Dentro da mesma transação, após as validações, a RPC deverá:

1. Finalizar o registro em `import_batches` associado à tentativa.
2. Atualizar os contadores em `pcp_ingestion_attempts`.
3. Marcar `pcp_ingestion_attempts` como `succeeded` ou como o estado
   de falha correspondente (`failed_*`) segundo a máquina de estados.
4. Atualizar o estado agregado em `pcp_ingestions` (última tentativa,
   status agregado, timestamps).

Regra obrigatória:

> **Ou todas as alterações são confirmadas juntas, ou nenhuma é
> persistida.**

Falhas parciais internas (ex.: erro ao atualizar contadores) devem
provocar `ROLLBACK` completo, e a resposta ao chamador deve refletir
o rollback (nenhum estado terminal registrado indevidamente).

### Segredo dos tokens

**Nenhum token será persistido em texto puro.** As colunas em
`pcp_ingestion_attempts` guardarão apenas hashes (por exemplo
`reservation_token_hash`, `processing_lease_token_hash`) mais os
metadados necessários (versão, expiração, titularidade). O valor bruto
existe somente em memória durante a chamada; a validação é feita por
comparação de hash.

### Idempotência

Repetição de uma finalização já persistida — com **mesmo** `attempt_id`,
**mesmo** lease/finalization identity, **mesmo** resultado terminal e
**mesmos** contadores (ou mesmo digest do payload) — deverá retornar o
resultado terminal já persistido, **sem nova mutação e sem reabrir a
transação**.

Repetição com payload divergente para a mesma finalização (mesmo
`attempt_id` já terminal, mas resultado ou contadores/digest
diferentes) deverá retornar:

```
idempotent_conflict
```

Este código é interno ao contrato da RPC e não deve ser confundido com
`content_integrity_conflict` (D2).

### Escopo da validação de lease

A **RPC é a fonte da verdade** para a validação do lease. A Edge
Function poderá apenas pré-validar (falha rápida em casos óbvios). A
decisão final e a mutação dependem exclusivamente da revalidação
transacional dentro da RPC.

---

## D2 — Conflito de integridade: código externo neutro

O contrato externo **não deverá** tentar diferenciar
`object_path_conflict` de `sha_mismatch` no ponto de decisão. Toda
falha de integridade de conteúdo é reportada de forma neutra.

Contrato externo obrigatório:

- **HTTP status:** `409 Conflict`.
- **error:** `content_integrity_conflict`.
- **Mensagem sugerida:** `"The uploaded content failed integrity validation."`
- **Semântica:** falha terminal do lote; o robô F5 **não** deve
  aplicar retry cego automático.

A resposta **não poderá** expor, em nenhum campo:

- SHA esperado ou calculado;
- `internal_path` / path interno de Storage;
- tokens (`upload_token`, `reservation_token`, `processing_lease_token`,
  qualquer material derivado);
- detalhes de Storage (bucket, provider, cabeçalhos internos).

### Auditoria interna

A auditoria dos fatos determinísticos vive em colunas na própria
`pcp_ingestion_attempts` (não haverá tabela `pcp_integrity_audit`
nesta versão):

- `integrity_cause` — enum textual restrito
  (`'integrity_mismatch'`, `'unknown'`, e demais valores que a F1-DOC
  fixar; **proibido** registrar `object_path_conflict` sem evidência
  determinística e `sha_mismatch` sem comparação efetiva dos dois
  SHAs no fluxo).
- `integrity_facts` — `jsonb` contendo apenas fatos determinísticos
  disponíveis no ponto de decisão (ex.: `sha_expected_present=true`,
  `object_exists=true`, `reservation_token_version=N`).
  **Proibido** gravar tokens, hashes de conteúdo ou paths internos
  neste campo.
- `integrity_detected_at` — `timestamptz`.

Essas colunas não podem ser retornadas ao cliente.

---

## D3 — Sanitização do workflow em modo *fail closed*

A publicação de artifacts em qualquer workflow relacionado ao pipeline
PCP deverá operar em **modo fail closed**.

Antes de qualquer `upload-artifact`, o workflow deverá varrer
**todos** os arquivos destinados ao artifact em busca de:

- senhas;
- tokens (incluindo `service_role`, `anon`, `upload_token`,
  `reservation_token`, `processing_lease_token`, tokens de CI);
- JWTs;
- chaves privadas, chaves de API, chaves HMAC;
- URLs com credencial embutida em **qualquer esquema**, incluindo mas
  não limitado a:
  - `https://user:pass@…`
  - `http://user:pass@…`
  - `postgresql://user:pass@…`
  - `postgres://user:pass@…`
  - `mysql://user:pass@…`, `redis://user:pass@…`,
    `amqp://user:pass@…`, `mongodb://user:pass@…` e demais URIs
    que sigam a forma `scheme://user:pass@host…`;
- quaisquer outros secrets conhecidos do ambiente.

Caso qualquer ocorrência seja encontrada, o workflow deverá:

1. **Impedir** a publicação do artifact (nenhum upload, nem parcial).
2. **Encerrar a etapa com erro** (exit code não-zero).
3. **Manter o cleanup obrigatório** de diretórios temporários,
   containers e stack local, independentemente da falha.
4. **Nunca** publicar parcialmente o diretório contaminado (não é
   permitido "publicar o que sobrar" após remoção seletiva).

Abrangência da sanitização: logs de execução, arquivos de ambiente
(`.env*`, `versions.txt`, `deno-info.log`, `bundle.log`), relatórios
Markdown e JSON gerados pelo harness, saídas de comandos
(`deno info`, `deno bundle`, `supabase status`, etc.) e quaisquer
arquivos agregados incluídos no artifact.

### Local canônico do scanner

O scanner executável **futuro** deverá viver em:

```
.github/scripts/scan-artifact-secrets.sh
```

com testes próprios versionados no mesmo repositório. Esta baseline
descreve apenas o contrato; o script executável **não** é entregue
por esta revisão nem pela F1-DOC. Sua implementação e testes serão
autorizados em fatia posterior.

Regra operacional:

> A ausência de secrets é **pré-condição** para o upload, não uma
> verificação posterior.

---

## Rastreabilidade

- Origem: decisão consolidada pré-F1 (rodada r1).
- Substitui integralmente `F0-4-pre-f1-architectural-decisions.md`
  (r0), incorporando os refinamentos aprovados sobre identidade da
  finalização, hashes de token, HTTP status neutro, cobertura ampliada
  de URIs com credencial e local canônico do scanner.
- Deve ser referenciada por: `F1-technical-plan-r1-final.md`,
  contratos das RPCs da F1, migrations F1 (quando autorizadas),
  testes SQL F1, plano de rollback F1 e qualquer revisão futura de
  workflow relacionada.

## Escopo do que **não** está autorizado por esta revisão

- Nenhum código de produção alterado.
- Nenhum SQL ou migration criado ou aplicado.
- Nenhuma alteração em Edge Function, harness ou workflow.
- Nenhum scanner executável entregue.
- F0.2 não reexecutada.
- F1-EXEC **não** iniciada e **não** autorizada.
