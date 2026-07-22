# F0.2 — POC local do fluxo B2 (signed upload)

> Status: **PREPARADA — aguardando execução no GitHub Actions**
> Baseline arquitetural: `F0-3-two-projects-signed-upload-architecture-r3.md`
> Escopo: local e descartável. F1 e fases posteriores permanecem **NÃO autorizadas**.

## 1. Motivo desta entrega

O sandbox onde a Lovable opera não possui Docker nem Supabase CLI, o que impede
executar `supabase start` localmente. A autorização vigente rejeita a variante
`F0.2-dry` com mocks. Portanto, esta fatia entrega **somente a preparação**:

- Workflow do GitHub Actions que provisiona runner efêmero com Docker,
  Supabase CLI local e Deno.
- Harness isolado da POC (`harness-f02/`) com migração local, edge function e
  script de testes cobrindo as 8 provas obrigatórias.
- Instruções exatas para o operador disparar o workflow manualmente.

A execução acontece dentro do runner GitHub. Nenhum projeto real (PROJ-GDT,
PROJ-EXT) é acessado; nenhum secret real é usado.

## 2. Como executar

1. Abrir `GitHub → Actions → F0.2 Local POC → Run workflow`.
2. Manter o branch atual e clicar **Run workflow**.
3. Aguardar a conclusão. Baixar o artifact `f0-2-local-poc-report`, que
   contém: `versions.txt`, `supabase-start.log`, `edge.log`, `results.log`,
   `bundle.log` e `harness-artifacts.sha256`.

O workflow é **exclusivamente** `workflow_dispatch`, sem gatilho por push ou
PR, com permissões mínimas (`contents: read`) e nenhum secret referenciado.

## 3. Isolamento

- Diretório de trabalho: `/tmp/f02-supabase-poc` (fora da raiz do projeto).
- `supabase init` cria configuração nova; apenas os assets da POC
  (migração + edge function) são copiados a partir de `harness-f02/`.
- Nenhuma migration de produção é carregada.
- Bucket privado `relatorios` é criado pelo próprio harness via endpoint
  `POST /debug/reset` na edge function (chave service_role local).
- `HMAC_SECRET` é uma string fixa apenas de POC
  (`poc-secret-not-real-do-not-use`), definida no próprio job. Rotação e
  vault ficam para F3/F5.
- Fixture: bytes sintéticos gerados em memória (`enc.encode(...)`). Nenhum
  XLSX real, nenhuma PII. A fixture nunca sai do runner.

## 4. Provas exercitadas (mapeamento → cenários)

| # | Categoria autorizada | Testes no `run_f02_tests.ts` |
|---|-----------------------|------------------------------|
| 1 | HMAC | valid / bad_signature / timestamp_out_of_window / unknown_key_id / constant-time (invariante estrutural) |
| 2 | `/prepare` | cria ingestão+attempt; `source=pcp-connect` fixo; `internal_path` server-side; probe PostgREST confirma `reservation_token_hash` e ausência de coluna com plaintext; `commit_deadline ≈ now+5min` |
| 3 | Replay | reutiliza attempt `reserved`; novo token; versão incrementada; deadline renovado; token/version anteriores rejeitados; total de attempts = 1 |
| 4 | Signed upload | PUT no path autorizado; PUT em path diferente rejeitado; segundo PUT com `upsert:false` rejeitado; cliente ainda chama `/commit`; sem exclusão automática |
| 5 | `/commit` | token/version válidos ok; token inválido não altera; versão antiga não altera; SHA e tamanho conferem; SHA divergente → `failed_terminal`; SHA igual em segunda ingestão → `already_committed`; `object_path_conflict` em cenário dedicado |
| 6 | Processing lease | duas execuções concorrentes → 1 sucesso, 1 `already_processing`; renovação/takeover/finalização atrelados ao `lease_token_hash` (invariantes de código, marcadas com evidência textual) |
| 7 | Estados | `import_batches.status ∈ {running,success,error}` (CHECK); attempts usam `failed_retryable`/`failed_terminal`; finalização atômica (attempt=confirmed + ingestion=committed no mesmo `/commit`); dedup por SHA no replay |
| 8 | Runtime | `versions.txt` grava runner, Docker, Node, Deno, Supabase CLI, tempo do `supabase start`, tamanho do bundle |

Os invariantes de código (constant-time, lease binding) são checados por
inspeção da própria edge function (`supabase/functions/ingest-pcp/index.ts`) e
declarados como PASS estrutural no `results.log`.

## 5. Cleanup

O passo final do job roda `supabase stop --no-backup` dentro de
`if: always()` e apaga `/tmp/f02-supabase-poc` e o bundle temporário.
Nenhum arquivo do stack local é publicado como artifact.

## 6. Sanitização

Antes do upload do artifact, `sed -i` remove:

- `SERVICE_ROLE_KEY=…`, `ANON_KEY=…` → `<redacted>`
- `Bearer <token>` → `Bearer <redacted>`
- `reservation_token`, `upload_token`, `lease_token` que porventura tenham
  vazado em logs → `<redacted>`

O artifact contém apenas relatórios sanitizados e hashes.

## 7. Conclusão

**Status até aqui:** POC PREPARADA. Conclusão de compatibilidade
(`COMPATÍVEL` / `COMPATÍVEL COM AJUSTES` / `INCOMPATÍVEL`) só será
registrada nesta seção após a execução do workflow no GitHub Actions e a
leitura do artifact produzido.

F1 e fases posteriores continuam **não iniciadas** e não autorizadas.
