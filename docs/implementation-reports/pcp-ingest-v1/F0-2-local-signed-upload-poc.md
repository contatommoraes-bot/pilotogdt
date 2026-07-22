# F0.2 — POC local do fluxo B2 (signed upload) — r1

> Status: **CORRIGIDA — aguardando nova execução manual no GitHub Actions**
> Baseline arquitetural: `F0-3-two-projects-signed-upload-architecture-r3.md`
> Escopo: local e descartável. F1 e fases posteriores permanecem **NÃO autorizadas**.
> Correção derivada da primeira execução real do workflow.

## 0. Causa raiz da primeira execução (sanitizada)

Sintoma observado no `results.log`:

- HMAC negativos (`bad_signature`, `timestamp_out_of_window`, `unknown_key_id`)
  → PASS.
- `HMAC valid signature accepted` → FAIL.
- Todas as provas dependentes de `/prepare` → FAIL.
- Encerramento do harness com
  `TypeError: Cannot read properties of undefined (reading 'path')` em
  `p2.body.upload.path` / `p2.body.upload.token`.

Causa raiz: o cliente supabase-js dentro da edge function foi criado com
`db: { schema: "poc" }`. Isso força o header `Accept-Profile: poc` em toda
chamada ao PostgREST. O stack padrão do Supabase CLI **só expõe** os
schemas `public` e `graphql_public` (variável de ambiente
`PGRST_DB_SCHEMAS`), então cada `insert`/`select` na tabela `poc.*`
retornava `PGRST106 — The schema must be one of the following: public,
graphql_public`. A edge function então respondia 500 sem os campos do
contrato de upload, o que fazia `p2.body.upload` ser `undefined` e
produzia o `TypeError` na primeira leitura de `.path`.

Diagnóstico do primeiro `/prepare` válido, sanitizado (nunca inclui token,
assinatura, service_role ou anon key):

| campo                | valor observado                                                                 |
| -------------------- | ------------------------------------------------------------------------------- |
| status HTTP          | `500`                                                                            |
| `error`              | `ingestion_insert_failed`                                                        |
| mensagem neutra      | falha na inserção via PostgREST em schema não exposto                            |
| chaves no JSON       | `{ error: string, detail: string }`                                              |
| log da edge function | erro do PostgREST citando o schema `poc` fora da lista exposta (mensagem apenas) |

Nenhum log de reservation_token, upload_token, lease_token, HMAC,
service_role ou anon key foi produzido nesta fase — a request nunca chegou
ao ramo que emite esses valores.

## 1. Correção aplicada (somente arquivos isolados da F0.2)

1. `harness-f02/supabase/migrations/20260101000000_f02_poc_schema.sql`
   - Tabelas movidas para o schema `public` (o único exposto pelo
     PostgREST local do Supabase CLI). Índice único parcial preservado.
   - `GRANT` para `service_role` documentado no próprio migration.
   - Bloco `drop table if exists ... cascade` incluído no topo para
     idempotência dentro do runner efêmero.
2. `harness-f02/supabase/functions/ingest-pcp/index.ts`
   - Removido `db: { schema: "poc" }` do cliente supabase-js.
   - Corrigido nome da API (`createSignedUploadUrl`, minúsculo `u`).
   - Resposta de `/prepare` alinhada ao contrato **F0.3-r3 plano**:
     `ingestion_id`, `ingestion_attempt_id`, `reservation_token`,
     `reservation_token_version`, `internal_path`, `upload_token`,
     `signed_upload_url`, `token_valid_until`, `commit_deadline`.
   - `/commit` aceita `ingestion_attempt_id` (canônico); mantém
     `attempt_id` apenas como fallback interno.
   - Erros específicos por caminho: `ingestion_insert_failed`,
     `attempt_insert_failed`, `signed_upload_failed`. Nenhuma resposta de
     erro fabrica token.
3. `harness-f02/scripts/run_f02_tests.ts`
   - Todas as leituras usam campos planos:
     `p*.body.internal_path` e `p*.body.upload_token`
     (nenhuma referência a `.upload.path` / `.upload.token`).
   - Guard `isPreparedOk()` valida status 200 + shape completo antes de
     acessar qualquer campo dependente; cenários dependentes são marcados
     como `SKIP` quando o `/prepare` não retorna 200+shape.
   - Diagnóstico `DIAG` imprime apenas `status`, `error` e a **forma** do
     JSON (chaves e tipos), com `reservation_token`, `upload_token`,
     `lease_token`, `signed_upload_url`, `authorization` e `apikey`
     redigidos em `<redacted>`.
   - `main()` envolvido em `try/catch` que captura `HARNESS_FATAL` e
     encerra ordeiramente; nenhum `TypeError` não tratado.
   - Comparações de igualdade em replay validam explicitamente que
     `ingestion_attempt_id` é string não vazia antes de comparar
     (`undefined === undefined` não pode passar).
   - `Deno.exit(2)` quando qualquer cenário terminou em `SKIP`, para o
     workflow diferenciar “fatal” de “bloqueado”.
4. Assinatura HMAC (invariante estrutural, confirmada por revisão):
   `raw = JSON.stringify(body)` é calculado **uma vez**; a mesma variável
   `raw` alimenta `hmac(\`${ts}.${raw}\`)` e o `body` do `fetch`. Não há
   segunda serialização entre assinar e enviar.

## 2. Como executar

1. Abrir `GitHub → Actions → F0.2 Local POC → Run workflow`.
2. Manter o branch atual e clicar **Run workflow**.
3. Aguardar a conclusão e baixar o artifact `f0-2-local-poc-report`.

A execução acontece em runner efêmero (`ubuntu-24.04`). Nenhum projeto
real (PROJ-GDT, PROJ-EXT) é acessado; nenhum secret real é usado. O
workflow é **exclusivamente** `workflow_dispatch`, sem gatilhos por
push/PR, com permissões mínimas (`contents: read`).

## 3. Isolamento

- Diretório de trabalho: `/tmp/f02-supabase-poc` (fora da raiz do projeto).
- `supabase init` cria configuração nova; apenas assets da POC são copiados
  de `harness-f02/`.
- Nenhuma migration de produção é carregada.
- Bucket privado `relatorios` criado pelo próprio harness via
  `POST /debug/reset`.
- `HMAC_SECRET` fixo de POC (`poc-secret-not-real-do-not-use`), definido
  apenas no job.
- Fixture: bytes sintéticos em memória (`enc.encode(...)`). Nenhum XLSX
  real, nenhuma PII.

## 4. Provas exercitadas

Cobertura idêntica à revisão anterior; as afirmações que dependem de
`/prepare` agora são condicionadas ao shape retornado e passam a
`SKIP/BLOCKED` sem derrubar o processo quando aplicável.

## 5. Cleanup e sanitização

Sem alteração em relação ao pacote anterior: `supabase stop --no-backup`
em `if: always()`, remoção de `/tmp/f02-supabase-poc` e `/tmp/bundle.js`,
`sed` que redige `SERVICE_ROLE_KEY`, `ANON_KEY`, `Bearer`,
`reservation_token`, `upload_token` e `lease_token` no artifact.

## 6. Escopo desta correção

- Alterados **somente** arquivos dentro de
  `docs/implementation-reports/pcp-ingest-v1/harness-f02/`.
- **Nenhum** arquivo de produção foi tocado (`src/**`, `supabase/**`
  reais, migrações do projeto, workflows do robô).
- Nenhum projeto Supabase remoto (PROJ-GDT, PROJ-EXT) foi acessado
  durante a preparação da correção.
- F1 e fases posteriores continuam **não iniciadas** e não autorizadas.

## 7. Próximo passo

Aguardar nova execução manual do workflow `F0.2 Local POC` no GitHub
Actions. Após a execução, o artifact deve ser lido para registrar a
conclusão de compatibilidade (`COMPATÍVEL` / `COMPATÍVEL COM AJUSTES` /
`INCOMPATÍVEL`) nesta mesma seção.
