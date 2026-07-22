# F0.2 — POC local do fluxo B2 (signed upload) — r2

> Status: **HOTFIX r2 APLICADO — aguardando nova execução manual no GitHub Actions**
> Baseline arquitetural: `F0-3-two-projects-signed-upload-architecture-r3.md`
> Escopo: local e descartável. F1 e fases posteriores permanecem **NÃO autorizadas**.
> Correção derivada da revisão do contrato de `internal_path`.

## 0. Causa raiz da r1 (revisada)

A revisão da r1 apontou que a resposta 200 de `/prepare` retornava um
`internal_path` no formato `pcp-connect/<idempotency_key>.xlsx`, divergente
da baseline **F0.3-r3**, que exige:

```
pcp/<reference_date>/<extracted_at_normalizado>-<hash12>-<attempt_suffix>.xlsx
```

Onde:

- `reference_date` = `YYYY-MM-DD` recebido do cliente e validado no
  servidor (regex + `new Date` sanity check);
- `extracted_at_normalizado` = ISO datetime recebido do cliente, coagido
  para UTC no servidor e reformatado como `YYYY-MM-DDTHH-mm-ss`;
- `hash12` = primeiros 12 caracteres do `expected_sha256`;
- `attempt_suffix` = primeiros 8 caracteres (sem hifens) do
  `ingestion_attempt_id` gerado no servidor.

`source` permanece fixado server-side como `pcp-connect` e é gravado na
tabela `pcp_ingestions`, **mas não** participa do path. Nada vindo de
cabeçalhos, variáveis de ambiente do runner (`GITHUB_RUN_ID`), nomes de
job ou PII participa do path.

## 1. Correção aplicada (somente arquivos isolados da F0.2)

1. `harness-f02/supabase/migrations/20260101000000_f02_poc_schema.sql`
   - `pcp_ingestions` ganhou `idempotency_key text not null unique`,
     `reference_date date not null` e `extracted_at timestamptz not
     null`. A busca por linha existente agora usa
     `idempotency_key`, porque `internal_path` deixou de ser conhecido
     antes do `attempt_id` existir.
   - `internal_path` continua `not null`; é construído e persistido na
     mesma inserção da attempt (mesma transação lógica do handler).
2. `harness-f02/supabase/functions/ingest-pcp/index.ts`
   - Validadores dedicados: `normalizeReferenceDate`,
     `normalizeExtractedAt`, `normalizeExpectedSha`. Requests
     malformadas caem antes de qualquer escrita, com códigos
     `bad_reference_date`, `bad_extracted_at`, `bad_expected_sha256`.
   - `buildInternalPath(referenceDate, extractedAtNorm, expectedSha,
     attemptId)` — determinístico, sem qualquer leitura de env, headers
     ou random além do `attemptId`.
   - `attemptId` é pré-gerado via `crypto.randomUUID()` **antes** do
     insert para que o path seja calculado uma única vez.
   - `signed_upload_url` continua sendo devolvido como **campo auxiliar**;
     `internal_path` e `upload_token` seguem obrigatórios e independentes.
   - `handleReset` foi ajustado para varrer o novo prefixo `pcp/` (por
     data) em vez do antigo `pcp-connect/`.
3. `harness-f02/scripts/run_f02_tests.ts`
   - Payload `preparePayload()` centraliza `reference_date`,
     `extracted_at`, `expected_sha256`. Cenários herdam automaticamente.
   - Novas asserções da r2:
     - `/prepare internal_path matches baseline format` (regex
       `^pcp/\d{4}-\d{2}-\d{2}/\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-[0-9a-f]{12}-[0-9a-f]{8}\.xlsx$`);
     - `internal_path` começa com `pcp/` e **não** com `pcp-connect/`;
     - segmento de `reference_date` bate com o enviado;
     - segmento de `extracted_at` normalizado bate com o enviado;
     - `hash12` bate com `expected_sha256.slice(0,12)`;
     - `attempt_suffix` bate com `ingestion_attempt_id.replace('-','').slice(0,8)`;
     - `internal_path` não contém `GITHUB_RUN_ID` quando presente;
     - `signed_upload_url` é apenas auxiliar (coexiste com
       `internal_path` e `upload_token`).
   - Novos probes de validação server-side: `/prepare` rejeita
     `reference_date` ausente, `extracted_at` malformado e
     `expected_sha256` ausente.
   - Replay agora também confirma que `internal_path` **permanece o
     mesmo** entre `p1` e `p2` (o path é imutável para o mesmo
     `ingestion_attempt_id`).
   - `isPreparedOk()` foi endurecido para exigir todos os 8 campos
     obrigatórios (`ingestion_id`, `ingestion_attempt_id`,
     `reservation_token`, `reservation_token_version`, `internal_path`,
     `upload_token`, `token_valid_until`, `commit_deadline`).
4. Contrato HMAC inalterado. Assinatura continua computada como
   `${ts}.${rawBody}` sobre os mesmos bytes enviados ao `fetch`.

## 2. Como executar

1. Abrir `GitHub → Actions → F0.2 Local POC → Run workflow`.
2. Manter o branch atual e clicar **Run workflow**.
3. Aguardar a conclusão e baixar o artifact `f0-2-local-poc-report`.

Execução em runner efêmero (`ubuntu-24.04`). Nenhum projeto real
(PROJ-GDT, PROJ-EXT) é acessado; nenhum secret real é usado. Workflow
**exclusivamente** `workflow_dispatch`, sem gatilhos por push/PR,
com permissões mínimas (`contents: read`).

## 3. Isolamento

Sem alteração em relação à r1: diretório `/tmp/f02-supabase-poc`, bucket
`relatorios` privado criado pelo próprio harness, `HMAC_SECRET` fixo de
POC, fixture sintética em memória (nenhum XLSX real, nenhuma PII).

## 4. Provas exercitadas (r2)

Além da cobertura anterior, a r2 adiciona:

- **Formato canônico do path**: regex completa da baseline F0.3-r3.
- **Server-only path**: cliente não influencia prefixo (`pcp/` fixo).
- **Segmentos rastreáveis**: `reference_date`, `extracted_at`
  normalizado, `hash12` e `attempt_suffix` conferidos individualmente.
- **Ausência de PII/runner metadata**: `GITHUB_RUN_ID`, quando presente
  no ambiente, não aparece no path.
- **`signed_upload_url` é auxiliar**: `internal_path` e `upload_token`
  seguem retornados independentemente.
- **Imutabilidade do path em replay**: `p2.body.internal_path ===
  p1.body.internal_path` para o mesmo `ingestion_attempt_id`.
- **Rejeição estrutural**: `bad_reference_date`, `bad_extracted_at` e
  `bad_expected_sha256` retornam 400 antes de qualquer escrita.

Todas as provas anteriores (HMAC, replay, upload assinado, /commit,
lease, dedup por SHA, estados terminais) permanecem cobertas.

## 5. Cleanup e sanitização

Sem alteração em relação à r1: `supabase stop --no-backup` em
`if: always()`, remoção de `/tmp/f02-supabase-poc` e `/tmp/bundle.js`,
`sed` que redige `SERVICE_ROLE_KEY`, `ANON_KEY`, `Bearer`,
`reservation_token`, `upload_token` e `lease_token` no artifact.

## 6. Escopo desta correção

- Alterados **somente** arquivos dentro de
  `docs/implementation-reports/pcp-ingest-v1/harness-f02/` mais este
  relatório e o `F0-2-artifacts.sha256`.
- **Nenhum** arquivo de produção foi tocado (`src/**`, migrações reais
  do projeto, workflows do robô).
- Nenhum projeto Supabase remoto (PROJ-GDT, PROJ-EXT) foi acessado
  durante a preparação da correção.
- F1 e fases posteriores continuam **não iniciadas** e não autorizadas.

## 7. Próximo passo

Aguardar nova execução manual do workflow `F0.2 Local POC` no GitHub
Actions. Após a execução, o artifact deve ser lido para registrar a
conclusão de compatibilidade (`COMPATÍVEL` / `COMPATÍVEL COM AJUSTES` /
`INCOMPATÍVEL`) nesta mesma seção.
