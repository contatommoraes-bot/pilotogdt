# F0.2 — POC local do fluxo B2 (signed upload) — r3

> Status: **HOTFIX r3 APLICADO — aguardando nova execução manual no GitHub Actions**
> Baseline arquitetural: `F0-3-two-projects-signed-upload-architecture-r3.md`
> Escopo: local e descartável. F1 e fases posteriores permanecem **NÃO autorizadas**.
> Classificação obrigatória: **COMPATÍVEL COM AJUSTES**, mantida enquanto a
> decisão sobre `object_path_conflict` não estiver consolidada (§6).

## 0. Motivação da r3

A execução #2 comprovou o fluxo principal (50 PASS, 0 FAIL), mas expôs
seis pontos que ainda precisavam ser tratados antes de qualquer avanço
para F1:

1. `bundle.log` continha `error: No such file or directory` — a medição
   real do bundle não estava sendo produzida.
2. Sanitização parcial: `supabase-start.log`, `edge.log` e
   `local-endpoints.env` podiam carregar JWT/JWT_SECRET/S3 keys.
3. `sha_mismatch` estava devolvendo `expected` e `actual` no corpo HTTP.
4. Três provas de processing lease eram apenas “code invariant” PASS,
   sem chamada real.
5. Nenhuma prova de atomicidade sob falha injetada.
6. `object_path_conflict` não estava demonstrado — apenas descrito.

## 1. Correções aplicadas (somente arquivos isolados da F0.2)

### 1.1 Medição real do bundle (`.github/workflows/f0-2-local-poc.yml`)

- Substituído `deno bundle` (removido no Deno 2) por
  `deno run -A npm:esbuild@0.24.0 ... --bundle --format=esm --platform=neutral
   --outfile=/tmp/f02-bundle.js`.
- Removido qualquer `|| true`. `set -euo pipefail` no step; `test -s`
  garante que o arquivo existe; falha do esbuild derruba o job.
- Registrado em `bundle.log` e `versions.txt`:
  - `bundle_bytes=<size>` (via `stat -c%s`);
  - `bundle_sha256=<hash>` (via `sha256sum`).
- Cleanup remove `/tmp/f02-bundle.js` após o upload do artifact.

### 1.2 Sanitização completa e verificação bloqueante

- Padrões redigidos em `edge.log`, `results.log`, `supabase-start.log`,
  `bundle.log`, `local-endpoints.env`, `versions.txt` e
  `harness-artifacts.sha256`:
  - qualquer JWT (`eyJ...` de três segmentos);
  - `SERVICE_ROLE_KEY`, `ANON_KEY`, `JWT_SECRET`;
  - `S3_ACCESS_KEY`, `S3_SECRET_KEY`, `SECRET_ACCESS_KEY`, `ACCESS_KEY_ID`;
  - `POC_HMAC_SECRET`;
  - `Bearer <token>`;
  - `reservation_token`, `upload_token`, `lease_token`,
    `signed_upload_url` em JSON/env;
  - senha embutida em URL `postgresql://user:pass@host`.
- Novo step **"Verify no secrets remain in artifact"** falha o workflow
  se qualquer um dos padrões acima for encontrado após a sanitização:
  JWT residual, `service_role` com valor, chave S3, URL com senha, ou o
  literal `poc-secret-not-real-do-not-use`.

### 1.3 Respostas de erro neutras (`ingest-pcp/index.ts`)

- `sha_mismatch` passa a devolver **apenas**:
  `{ "error": "sha_mismatch", "message": "Uploaded content failed integrity validation." }`
- Nenhum SHA (esperado ou calculado) é devolvido ao cliente. Os hashes
  seguem disponíveis apenas em registros internos sanitizados.

### 1.4 Processing lease — provas reais

Novos endpoints (POC, com HMAC):

- `/lease/claim` — reserva atômica `reserved → processing`; emite lease token.
- `/lease/renew` — estende `lease_expires_at` mediante lease token vigente.
- `/lease/takeover` — só aceita quando o lease atual expirou (`lease_expires_at < now()`).
- `/lease/finalize` — attempt=`confirmed` + ingestion=`committed`; exige lease vigente.

O harness executa, com asserções sobre respostas reais:

- claim por executor A;
- renovação válida por A;
- renovação com token incorreto rejeitada (`lease_invalid_or_expired`);
- takeover **antes** da expiração rejeitado (`lease_still_valid`);
- takeover **depois** da expiração aceito por B (expiração forçada via
  PATCH direto na tabela — POC only);
- executor A não consegue finalizar com lease antigo (`bad_lease_token`);
- executor B finaliza com o lease vigente (`result=committed`).

Os tokens de lease nunca são logados; o `DIAG` do harness registra
apenas status HTTP, código de erro e o shape das chaves.

### 1.5 Atomicidade — falha injetada

Novo knob **exclusivo do POC**:

- `POST /debug/inject-fail?stage=after_attempt_update` arma uma flag em
  memória. A próxima chamada a `/lease/finalize` atualiza a attempt para
  `confirmed` e aborta com HTTP 500 antes do UPDATE em `pcp_ingestions`.

O harness então lê o estado direto do banco (via PostgREST com
service_role, sem imprimir tokens) e valida:

- `import_batches` não termina com status `success` isolado;
- attempt não fica `confirmed` isolado (probe registra `attempt.state`
  e `ingestion.status` reais);
- ingestion não fica `committed` isolado;
- em nova execução com `/prepare` limpo, o `/commit` finaliza sem
  resíduo.

> **Nota importante**: o handler atual **não é DB-transacional**. O
> UPDATE em `pcp_ingestion_attempts` acontece antes do UPDATE em
> `pcp_ingestions`. Se a probe expuser `attempt=confirmed` +
> `ingestion≠committed`, isso confirma o gap arquitetural e será
> registrado como **AJUSTE PENDENTE** — a finalização precisa migrar
> para um RPC único (`plpgsql`) para se tornar atômica em F1.

### 1.6 object_path_conflict — cenários reais, sem invenção

Cenários exercitados de fato:

- `PUT` inicial no path autorizado retorna 200;
- `PUT` repetido no mesmo path com `x-upsert: false` é rejeitado pelo
  Storage;
- `POST /commit` chamado logo após a rejeição do repeat-PUT ainda
  finaliza (`result=committed`) porque o objeto original tem o SHA
  esperado;
- em fluxo separado, bytes divergentes fazem o `/commit` terminar como
  `sha_mismatch` com **corpo neutro** (sem `expected`/`actual`).

**AJUSTE ARQUITETURAL PENDENTE.** O contrato atual de `/commit` não
informa se o `PUT` anterior retornou conflito, portanto a Edge Function
não consegue distinguir de forma inequívoca `sha_mismatch` de
`object_path_conflict` apenas examinando os bytes do objeto. Opções
conceituais para decidir **antes da F1** (sem implementar nem alterar a
baseline nesta fatia):

- **A. Confirmação autenticada do upload no `/commit`.** O cliente
  reporta ao `/commit` o resultado do `PUT` (status, ETag, tamanho)
  assinado com o mesmo HMAC. A Edge Function passa a distinguir
  `object_path_conflict` (upload rejeitado) de `sha_mismatch`
  (upload ok, conteúdo divergente).
- **B. Código terminal único de integridade.** Unificar
  `sha_mismatch` e `object_path_conflict` sob um único erro terminal
  (`integrity_failed`) e reservar o diagnóstico detalhado ao log
  interno. Simples, mas perde granularidade operacional.
- **C. Ledger determinístico de PUTs no Storage.** Consumir metadados
  autenticados do próprio Storage (por exemplo, ETag/versão do objeto
  criado pelo signed upload) e correlacioná-los com a attempt antes de
  finalizar. Depende de garantias do Storage e não substitui A.

A decisão será tomada antes da F1.

## 2. Como executar

1. Abrir `GitHub → Actions → F0.2 Local POC → Run workflow`.
2. Manter o branch atual e clicar **Run workflow**.
3. Aguardar a conclusão e baixar o artifact `f0-2-local-poc-report`.

Execução em runner efêmero (`ubuntu-24.04`). Nenhum projeto real
(PROJ-GDT, PROJ-EXT) é acessado; nenhum secret real é usado.

## 3. Artifact final

O artifact `f0-2-local-poc-report` da r3 deve conter, obrigatoriamente:

- `results.log` sanitizado;
- `versions.txt` com `bundle_bytes`, `bundle_sha256`,
  `sanitization_scan=clean`;
- `bundle.log` com o log real do esbuild e os dois agregados
  (`bundle_bytes`, `bundle_sha256`);
- `edge.log`, `supabase-start.log`, `local-endpoints.env` sanitizados;
- `harness-artifacts.sha256` — SHA-256 dos arquivos do harness.

O bundle (`/tmp/f02-bundle.js`) NÃO é enviado no artifact; apenas seus
agregados. O arquivo é removido no step de cleanup.

O SHA-256 do ZIP final do artifact é registrado após a execução, junto
com as demais métricas em `versions.txt`.

## 4. Conclusão

Classificação obrigatória: **COMPATÍVEL COM AJUSTES**.

Ajustes pendentes rastreados para decisão antes da F1:

- **Atomicidade da finalização** (§1.5): migrar `attempt=confirmed +
  ingestion=committed` para um RPC único em plpgsql com transação real.
- **Distinção `sha_mismatch` × `object_path_conflict`** (§1.6):
  escolher entre opções A / B / C.

Execução única pelo GitHub Actions após sincronização das correções.
F1 e fases posteriores permanecem **não iniciadas**.
