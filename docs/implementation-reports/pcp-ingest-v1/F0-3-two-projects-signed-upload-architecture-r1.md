# F0.3-r1 — Revisão arquitetural: dois projetos com upload assinado (B2)

**Status:** somente planejamento. Nenhuma implementação autorizada. F0.2
(prova real de deploy) e F1 permanecem não iniciadas. Nenhum SQL, bucket,
secret ou robô foi alterado.

**Base:** `F0-3-two-projects-signed-upload-architecture.md`.
Este r1 aplica correções pontuais aos pontos §4, §5, §6, §7, §12, §15 e
adiciona §16 (controles de abuso) e §17 (rotação de HMAC).
Onde este r1 conflitar com o F0.3 original, **prevalece o r1**.

---

## §4-bis — Validade real do signed upload token

Corrige a afirmação anterior de TTL configurável de 5–10 min.

- `storage.from(bucket).createSignedUploadUrl(path)` gera token válido por
  **2 horas**, conforme contrato oficial atual do Supabase Storage. Esse
  valor **não deve ser tratado como configurável** sem prova empírica em
  F0.2.
- Introduzir dois prazos distintos, controlados pelo PROJ-GDT:
  - `upload_token_validity` = **2 h** (imposto pelo Storage; observado, não
    configurado).
  - `reservation_commit_deadline` = **5 min** (imposto pela Edge Function
    no registro `pcp_ingestions`).
- Regras derivadas:
  - Após `reservation_commit_deadline`, `/commit` é recusado com
    `reservation_expired`, mesmo que o token de upload ainda esteja
    tecnicamente válido no Storage.
  - O token pode continuar produzindo **objeto tardio** até 2 h após
    `/prepare`. Esse objeto é classificado como `orphaned` (§5-bis).
  - Limpeza de `orphaned` só é considerada após
    `upload_token_validity + margem de segurança` (ex.: 2 h + 30 min), e
    **nunca no fluxo quente** — sempre por rotina auditável fora de
    `/prepare` e `/commit`.
  - `createSignedUploadUrl` deve ser chamado com `upsert: false`.

## §3-bis — Contrato exato do upload

Substitui o genérico "PUT upload_url".

Forma preferencial (a confirmar em F0.2 via SDK oficial):

```ts
await supabase
  .storage
  .from("relatorios")
  .uploadToSignedUrl(internal_path, upload_token, buffer, {
    contentType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  });
```

- `internal_path` e `upload_token` vêm exclusivamente da resposta de
  `/prepare` (§3-ter).
- O bucket `relatorios` no PROJ-GDT deve **já existir** no momento da
  chamada — F3 cria; F0.2 assume presença.
- `createSignedUploadUrl` é chamado com `upsert: false`.
- `uploadToSignedUrl` não expõe controle de `upsert`; reupload sobre objeto
  existente deve **falhar** por conta do `upsert: false` da emissão do
  token.
- F0.2 deve registrar: forma exata do retorno do SDK
  (`{ data, error }` ou throw), código HTTP em caso de conflito, e
  comportamento observado ao reenviar bytes idênticos.

## §3-ter — Path construído pelo servidor

O robô **não escolhe** `storage_path`.

`/prepare` recebe apenas metadados:

- `reference_date` (YYYY-MM-DD)
- `extracted_at` (ISO-8601 UTC)
- `row_count` (int)
- `size_bytes` (int, ≤ 10 MB — §16)
- `sha256` (64 hex)
- `github_run_id` (string)

A Edge Function valida os campos e **constrói ela mesma**:

```
pcp/YYYY-MM-DD/YYYY-MM-DDTHH-mm-ss-<hash12>.xlsx
```

onde `<hash12>` = primeiros 12 hex de `sha256`, e `YYYY-MM-DDTHH-mm-ss`
vem de `extracted_at` normalizado para UTC.

`/prepare` retorna:

- `ingestion_id` (UUID interno)
- `reservation_token` (opaco, curto, ligado a `ingestion_id`)
- `internal_path` (construído pelo servidor)
- `upload_token` (do Storage)
- `token_valid_until` (agora + 2 h, observado)
- `commit_deadline` (agora + 5 min)

`/commit` aceita **apenas** `ingestion_id` (e re-envia `sha256` e
`size_bytes` para verificação). `internal_path` **nunca** é aceito do
chamador; a Edge Function relê da linha `pcp_ingestions`. Qualquer path
informado livremente é ignorado (ou rejeitado como `unexpected_field`).

## §4-ter — Idempotência em dois níveis

Substitui a idempotência única anterior.

- **Identidade da ingestão (conteúdo):** `source + sha256`.
  - `source` é constante `pcp-connect` neste momento.
  - Ingestão `done` com o mesmo `sha256` retorna `duplicate` sem criar
    nova reserva nem novo objeto.
- **Identidade da tentativa (execução):** `github_run_id + sha256`.
  - Reserva ativa com a mesma tupla → devolve a **mesma** reserva enquanto
    válida (mesmo `ingestion_id`, mesmo `internal_path`, mesmo
    `upload_token` reaproveitado se ainda válido; caso contrário nova
    emissão dentro da mesma linha).
  - Mesma tupla com metadados divergentes (`size_bytes`, `row_count`,
    `reference_date`, `extracted_at`) → `409 reservation_mismatch`.
  - Mesmo `sha256` com **novo** `github_run_id`, após tentativa anterior
    ter entrado em `failed_retryable` (§5-bis), gera **nova tentativa**
    controlada, sob os limites de §16.
- `github_run_id` **não** é identidade de conteúdo; nunca substitui
  `sha256`.

## §5-bis — Estados e retry

Substitui a coluna "failed" única de §5.

Renomear/desdobrar:

| Estado antigo | Estado r1 | Retry automático permitido? |
|---|---|---|
| `failed` | `failed_retryable` | sim (nova tentativa com novo `github_run_id`) |
| `failed` | `failed_terminal` | não |

Classificação:

- **Retryable:** timeout de rede, 5xx transitório do Storage, indisponibilidade
  temporária do banco, erro de conexão.
- **Terminal:** `hash_mismatch`, `reservation_mismatch`, `invalid_path`,
  `invalid_signature`, `payload_too_large`, `invalid_shape`.

Demais estados de §5 (`reserved`, `uploaded_uncommitted`, `uploaded`,
`processing`, `done`, `orphaned`, `expired`) permanecem como no F0.3
original, com a ressalva de §4-bis quanto ao critério de `orphaned`.

## §4-quater — Comparação HMAC no Deno

Substitui a menção genérica a `crypto.timingSafeEqual`.

Contrato a comprovar em F0.2 (uma das duas formas, escolhida pela
disponibilidade real no runtime da Edge Function):

```ts
// Opção A — Node compat no runtime Deno da Edge Function
import { timingSafeEqual } from "node:crypto";

// Opção B — API padrão Web/Deno
// comparação byte-a-byte de tempo constante sobre Uint8Array de tamanho igual
```

Regras obrigatórias, independentes da opção:

1. Cabeçalho `x-ingest-signature` deve ser hex puro; qualquer caractere
   fora de `[0-9a-f]` → `401 invalid_signature`.
2. Converter hex → `Uint8Array`. Comprimento esperado: 32 bytes
   (HMAC-SHA256).
3. Se o tamanho recebido ≠ 32 bytes → `401 invalid_signature` sem
   comparar.
4. Comparar apenas buffers de mesmo tamanho, em tempo constante.
5. **Nunca** comparar assinaturas por `===` de string.
6. HMAC é calculado sobre `x-ingest-timestamp + "." + rawBody` (bytes
   crus do corpo, antes de qualquer parsing), como no F0.3 original.

## §17 — Rotação do HMAC

Substitui "rotação unilateral" de §4.

- Cabeçalho novo obrigatório: `x-ingest-key-id` (string curta, ex.:
  `k1`, `k2`).
- A Edge Function mantém um **mapa** `{ key_id → secret }` com **um ou
  dois** segredos válidos simultaneamente durante a janela de rotação.
- Procedimento de rotação:
  1. PROJ-GDT gera `new_secret` e registra `key_id = "kN"`.
  2. Deploy da Edge Function aceitando `{ old, new }`.
  3. GitHub atualiza o secret do robô e passa a assinar com `new` +
     `x-ingest-key-id: kN`.
  4. Observar execuções bem-sucedidas com o novo `key_id`.
  5. Deploy removendo `old` do mapa.
- PROJ-GDT pode **revogar unilateralmente** (remover `old` do mapa a
  qualquer momento), mas **continuidade operacional** exige que o secret
  do GitHub seja atualizado antes da revogação, sob pena de todas as
  chamadas do robô falharem em `/prepare`.

## §16 — Controles de abuso

Novo. Aplicáveis a `/prepare` e `/commit`.

- **Rate limit** por `key_id` e por janela deslizante (ex.: 60 chamadas /
  10 min; valor final em F3).
- **Máximo de reservas ativas** simultâneas por `source`: pequeno (ex.: 3).
- **Máximo de tentativas** por `github_run_id`: pequeno (ex.: 5), para
  cortar loops de retry defeituoso do robô.
- **Tamanho máximo do XLSX declarado** em `/prepare`: **10 MB**.
  `size_bytes > 10 * 1024 * 1024` → `413 payload_too_large` **antes** de
  qualquer escrita.
- **Corpos** de `/prepare` e `/commit` limitados a **8 KB** (o XLSX
  trafega pelo signed upload, não pelo body). Excedente → `413`.
- **Reserva não é criada antes** de todas as validações (HMAC, timestamp,
  shape, tamanho, limites, idempotência). Rejeição = zero linhas
  gravadas.
- **Respostas de erro** contêm apenas código e mensagem curta e neutra;
  **nunca** stack trace, SQL, nomes de tabela, nomes de coluna, path
  interno, token de upload, assinatura, ou qualquer secret.
- **Logs** contêm hashes e IDs (`ingestion_id`, `github_run_id`,
  `sha256`, `key_id`); **nunca** o `upload_token`, a assinatura completa
  do request, nem bytes do XLSX.

## §12-bis — Rollback (correção)

Substitui a afirmação de §12 do F0.3 original quanto ao efeito de
invalidar o HMAC.

- Revogar/rotacionar o HMAC **bloqueia novas** chamadas assinadas
  (`/prepare` e `/commit` passam a falhar).
- **Não invalida** tokens de upload já emitidos pelo Storage: eles podem
  continuar aceitos pelo Storage até o fim de `upload_token_validity`
  (2 h).
- Consequência: durante essa janela, uploads tardios ainda podem gerar
  objeto no bucket do PROJ-GDT.
- Esses objetos **não** são processados sem `/commit` válido; são
  classificados como `orphaned` e tratados pela rotina de limpeza fora do
  fluxo quente (§4-bis).
- Os três níveis de rollback do F0.3 original (invalidar HMAC, desligar
  Edge Function, reverter robô) permanecem válidos com essa ressalva.

## §15-bis — Encerramento (correção)

Substitui a fórmula "Nenhum arquivo foi alterado" onde ela aparecer.

> Somente este documento de planejamento foi criado/alterado. Nenhum
> arquivo de produção, código executável, SQL, bucket, secret ou robô
> foi alterado.

**Recomendação:** manter B2, com as correções deste r1.

**F0.1** (equivalência com o importador manual) **continua pendente**.

**F0.2** (prova real de deploy e POC do fluxo assinado) **não foi
iniciada** e **não está autorizada**.

**F1 continua não autorizada.** Depende de F0.1 e F0.2.

**Nenhuma fase posterior iniciada.**

---

## Diff exclusivo (resumo textual)

Comparado a `F0-3-two-projects-signed-upload-architecture.md`:

- §4 (Autenticação): comparação HMAC detalhada (§4-quater) e rotação
  (§17) substituem o parágrafo genérico sobre `timingSafeEqual` e
  "rotação unilateral".
- §3 (fluxo): contrato de upload passa a ser `uploadToSignedUrl` com
  `upsert:false` no `createSignedUploadUrl` (§3-bis); path construído
  pelo servidor, não pelo robô (§3-ter); resposta de `/prepare` inclui
  `ingestion_id`, `reservation_token`, `internal_path`, `upload_token`,
  `token_valid_until`, `commit_deadline`.
- §5 (estados): `failed` desdobrado em `failed_retryable` /
  `failed_terminal` (§5-bis); política de retry explicitada.
- §6 (expiração): TTL passa a ser dois prazos distintos —
  `upload_token_validity` = 2 h (observado do Storage) e
  `reservation_commit_deadline` = 5 min (imposto pela Edge Function)
  (§4-bis).
- §12 (rollback): ressalva de que revogar HMAC **não** invalida tokens
  de upload já emitidos (§12-bis).
- §15 (encerramento): fórmula de fechamento ampliada (§15-bis).
- **Novo §16:** controles de abuso (rate limit, limites de tamanho,
  higiene de resposta e log).
- **Novo §17:** procedimento de rotação de HMAC com `x-ingest-key-id`.

Nenhuma outra seção do F0.3 original é alterada por este r1.
