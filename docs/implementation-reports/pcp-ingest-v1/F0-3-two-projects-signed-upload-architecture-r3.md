# F0.3-r3 — Arquitetura consolidada: dois projetos Supabase com upload assinado (B2)

**Status:** somente planejamento. Nenhuma implementação autorizada.
F0.1, F0.2 e F1 **não foram iniciadas**. Nenhum código, SQL, migration,
bucket, secret ou robô foi alterado nesta rodada.

**Escopo desta baseline:** este documento é a **única baseline
autoritativa** da arquitetura de ingestão automática do relatório PCP
Connect no cenário de dois projetos Supabase distintos. Substitui, de
forma autossuficiente, as versões
`F0-3-two-projects-signed-upload-architecture.md`,
`F0-3-two-projects-signed-upload-architecture-r1.md` e
`F0-3-two-projects-signed-upload-architecture-r2.md`. Nenhuma leitura
das versões anteriores é exigida. Não há adendos, seções bis nem
cláusula de prevalência: quando algo contradizer versões anteriores,
**este documento prevalece por ser a baseline única**.

---

## §1 — Contexto: dois projetos Supabase distintos

- **PROJ-EXT** (`iaftmervxvhykkgclrff`): projeto Supabase externo ao GDT.
  Hoje o robô GitHub publica o relatório `dados_pcp.xlsx` neste projeto,
  no bucket `relatorios`. Nenhuma Edge Function do GDT roda aqui.
- **PROJ-GDT** (`fipyeknmajdkihuowrpk`): projeto Supabase do sistema GDT.
  É onde vivem o banco de negócio, RLS, RPCs administrativas
  (`rpc_admin_essential_change_role`, `disable_user`, `reactivate_user`)
  e onde a Edge Function `ingest-pcp` será deployada em F3.
- O bucket `relatorios` **não existe** no PROJ-GDT (verificado via
  consulta read-only a `storage.buckets` do PROJ-GDT).
- Nenhum acesso cruzado direto do PROJ-GDT ao Storage/DB do PROJ-EXT.
  Nenhuma federação de identidade entre os dois projetos.

**Consequência arquitetural:** para o GDT ingerir o relatório sem
depender de usuário logado, o arquivo precisa chegar ao Storage do
PROJ-GDT, e o gatilho de ingestão precisa ser autenticado por um
segredo compartilhado entre GDT e robô, não por sessão de usuário.

---

## §2 — Decisão B2: upload assinado orquestrado pelo GDT

### §2.1 Alternativas consideradas

- **Alternativa A — leitura cruzada:** GDT lê do bucket do PROJ-EXT
  usando `service_role` do PROJ-EXT armazenado no PROJ-GDT.
  **Rejeitada:** exige que o PROJ-GDT guarde um `service_role` de um
  projeto que não controla; superfície de ataque inaceitável.
- **Alternativa B — dupla publicação com service_role no GitHub:** robô
  publica em PROJ-EXT e PROJ-GDT usando duas `service_role` keys.
  **Rejeitada:** coloca uma `service_role` do PROJ-GDT no ambiente do
  GitHub Actions; mesmo com escopo restrito, é uma chave de bypass total
  de RLS fora do domínio do GDT.
- **Alternativa B2 — upload assinado orquestrado pelo GDT (esta baseline).**
  Robô continua publicando no PROJ-EXT normalmente. Para o PROJ-GDT, o
  robô chama uma Edge Function pública autenticada por HMAC, que **emite
  um signed upload token** de escopo mínimo (um único path, um único
  bucket privado) e conduz um fluxo `/prepare` → upload → `/commit`.
  GitHub nunca recebe `service_role` do PROJ-GDT.

### §2.2 Comparação B × B2

| Critério | B (dupla publicação com service_role) | B2 (upload assinado) |
|---|---|---|
| Segredo do PROJ-GDT no GitHub | `service_role` (bypass RLS total) | HMAC de escopo restrito |
| Escopo do que o GitHub pode escrever | qualquer objeto/qualquer bucket | um path por token, emitido pelo GDT |
| Revogação de acesso | rotacionar `service_role` (impacto amplo) | rotacionar HMAC (impacto restrito à ingestão) |
| Auditabilidade da entrega | log genérico de Storage | linha `pcp_ingestions` + `pcp_ingestion_attempts` + logs estruturados |
| Idempotência e concorrência | fica a cargo do consumidor | modelada explicitamente em `/prepare`/`/commit` e no lease de processamento |
| Superfície pública exposta | nenhuma nova, mas com chave forte no GitHub | uma Edge Function pública com HMAC |
| Complexidade operacional | baixa no code, alta no risco | maior no code, risco contido |

**Decisão:** manter B2.

---

## §3 — Fluxo prepare / upload / commit

```
GitHub Actions (robô)                Edge Function ingest-pcp         Supabase Storage (PROJ-GDT)
       |                                     |                                    |
       | (1) publica em PROJ-EXT normalmente |                                    |
       |------------------------------------>|  (não envolve o PROJ-GDT)          |
       |                                     |                                    |
       | (2) POST /prepare (HMAC)            |                                    |
       |------------------------------------>|                                    |
       |                                     | valida HMAC, shape, tamanho,       |
       |                                     | idempotência; reserva ingestion +  |
       |                                     | attempt; rotaciona reservation_    |
       |                                     |   token_hash e version;            |
       |                                     | createSignedUploadUrl(upsert:false)|
       |                                     |----------------------------------->|
       |                                     |                       upload_token |
       |                                     |<-----------------------------------|
       |          200 { ingestion_id,                                            |
       |               ingestion_attempt_id,                                     |
       |               reservation_token,                                        |
       |               reservation_token_version,                                |
       |               internal_path,                                            |
       |               upload_token,                                             |
       |               token_valid_until,                                        |
       |               commit_deadline }                                         |
       |<------------------------------------|                                    |
       |                                     |                                    |
       | (3) uploadToSignedUrl(              |                                    |
       |       internal_path, upload_token,  |                                    |
       |       buffer)                       |                                    |
       |------------------------------------------------------------------------->|
       |                                     |                          201/200   |
       |<-------------------------------------------------------------------------|
       |                                     |                                    |
       | (4) POST /commit (HMAC) {           |                                    |
       |     ingestion_attempt_id,           |                                    |
       |     reservation_token,              |                                    |
       |     reservation_token_version,      |                                    |
       |     sha256, size_bytes,             |                                    |
       |     github_run_id }                 |                                    |
       |------------------------------------>|                                    |
       |                                     | valida HMAC; casa                  |
       |                                     |   hash(reservation_token) ==       |
       |                                     |   reservation_token_hash vigente   |
       |                                     |   e reservation_token_version;     |
       |                                     | reivindica processing_lease;       |
       |                                     | download do objeto e SHA local;    |
       |                                     | reserved -> uploaded ->            |
       |                                     |   processing -> succeeded          |
       |          200 { status }             |                                    |
       |<------------------------------------|                                    |
```

Elementos-chave:

- Robô **não escolhe** `internal_path`. O path é construído pelo servidor
  a partir de metadados validados (§4.2).
- `createSignedUploadUrl` é chamado com `upsert:false`. Se o path já
  existir, o fluxo entra na verificação de conflito (§9 e §10).
- `uploadToSignedUrl` **não** aceita controle de `upsert`; o
  comportamento vem do token emitido em `createSignedUploadUrl`.
- Nenhum byte do XLSX trafega pelos corpos de `/prepare` ou `/commit`.

---

## §4 — Contrato dos endpoints

### §4.1 Endpoints

- `POST /prepare` — reserva a ingestão + tentativa e devolve o material
  necessário para o upload.
- `POST /commit` — declara upload concluído; a Edge Function verifica e
  dispara o pipeline de negócio sob lease de processamento (§8).

Métodos diferentes de `POST` em qualquer dos dois: `405 unsupported_method`.
`Content-Type` diferente de `application/json`: `415 unsupported_content_type`.

### §4.2 Requisição `/prepare`

Headers obrigatórios:

- `x-ingest-key-id: <string curta, ex. "k1">`
- `x-ingest-timestamp: <ISO-8601 UTC>`
- `x-ingest-signature: <hex de 64 chars>`

Body JSON (limite total: 8 KB):

- `source` (string, atualmente `"pcp-connect"`)
- `reference_date` (`YYYY-MM-DD`)
- `extracted_at` (ISO-8601 UTC)
- `row_count` (int, ≥ 0)
- `size_bytes` (int, > 0, ≤ 10 MB)
- `sha256` (64 hex)
- `github_run_id` (string)

A Edge Function valida shape, tamanho e HMAC (§5) **antes** de qualquer
escrita. Somente após todas as validações a linha `pcp_ingestions` e a
linha `pcp_ingestion_attempts` correspondente são criadas (§7). O
`internal_path` é construído pelo servidor:

```
pcp/<reference_date>/<extracted_at_normalizado>-<hash12>-<attempt_suffix>.xlsx
```

onde:

- `reference_date` = `YYYY-MM-DD`
- `extracted_at_normalizado` = `YYYY-MM-DDTHH-mm-ss` em UTC
- `hash12` = primeiros 12 hex de `sha256`
- `attempt_suffix` = identificador curto (6–8 chars) derivado de
  `ingestion_attempt_id`, garantindo unicidade mesmo com colisões de
  segundo e de hash truncado

### §4.3 Resposta `/prepare` (200)

```
{
  "ingestion_id":                "<uuid>",
  "ingestion_attempt_id":        "<uuid>",
  "reservation_token":           "<opaco, entregue uma única vez>",
  "reservation_token_version":   <int>,
  "internal_path":               "pcp/YYYY-MM-DD/...-<attempt_suffix>.xlsx",
  "upload_token":                "<token do Storage, não persistido>",
  "token_valid_until":           "<agora + 2h>",
  "commit_deadline":             "<agora + 5min>"
}
```

**Higiene dos tokens (obrigatória, contrato):**

- `reservation_token` e `upload_token` aparecem **exclusivamente** no
  corpo da resposta 200 de `/prepare`.
- **Nunca** aparecem em logs, em métricas, em respostas de erro, em
  respostas de `/commit`, em `stat`/HEAD, em cabeçalhos ou em qualquer
  outra rota.
- **Nunca** são persistidos em texto puro em nenhuma tabela.
- `upload_token` **nunca** é persistido em lugar algum. Vive apenas na
  resposta 200 de `/prepare` e na memória do robô até o `uploadToSignedUrl`.
  A Edge Function guarda no máximo `last_upload_token_issued_at` e
  `token_may_remain_valid_until` (§4.6), sem qualquer parte do token.
- `reservation_token` é persistido **somente como hash forte**
  (`reservation_token_hash`, SHA-256 ou equivalente), acompanhado de
  `reservation_token_version` (§4.5).
- Erros em qualquer ponto do fluxo **jamais** ecoam token, hash, secret
  ou assinatura.

Regras adicionais:

- `token_valid_until` reflete o TTL observado do Storage (**2 horas**,
  fixo pelo Supabase; **não** é configurável pelo GDT sem prova empírica
  em F0.2).
- `commit_deadline` é imposto pela Edge Function (**5 minutos** por
  padrão), independente do TTL do Storage.

### §4.4 Requisição `/commit`

Headers idênticos aos de `/prepare` (mesmo HMAC).

Body JSON:

- `ingestion_attempt_id`
- `reservation_token`
- `reservation_token_version`
- `sha256`
- `size_bytes`
- `github_run_id`

O servidor:

1. Valida HMAC, shape e limites (mesmas regras de `/prepare`).
2. Carrega a linha `pcp_ingestion_attempts` por `ingestion_attempt_id`
   e a `pcp_ingestions` associada.
3. Compara `reservation_token_version` recebido com o valor vigente na
   tentativa. Divergente → `403 stale_token_version` (não altera estado).
4. Calcula `hash(reservation_token)` recebido e compara, em tempo
   constante, com `reservation_token_hash` vigente.
   - Divergente, ausente ou malformado → `403 reservation_token_invalid`
     (não altera estado).
5. Verifica `commit_deadline`. Estourado → `409 reservation_expired`.
6. Reivindica `processing_lease` da tentativa (§8). Se outra execução
   detiver lease válido → `409 already_processing` (não altera estado).
7. Faz download do objeto em `internal_path` e recalcula SHA-256 sobre
   os bytes baixados. HEAD/stat **não** substitui: apenas o download +
   hash comprovam integridade.
8. Compara SHA calculado com `sha256` reservado. Divergente →
   `409 hash_mismatch` (terminal para a tentativa; §7).
9. Compara `size_bytes` recebido com tamanho declarado na reserva.
   Divergente → `409 content_metadata_conflict` (terminal para a
   tentativa).
10. Transita estados `reserved` → `uploaded` → `processing` → `succeeded`
    dentro do pipeline (§6, §8), sempre sob o mesmo `processing_lease`.

### §4.5 `/prepare` idempotente e rotação segura do reservation_token

Regra geral: **cada resposta 200 de `/prepare` emite um novo
`reservation_token`** para a tentativa vigente daquela ingestão. Isso
protege o robô contra perda ambígua da primeira resposta (por exemplo,
timeout de rede após o servidor ter respondido), sem multiplicar
reservas ativas.

Comportamento por estado da tentativa mais recente da ingestão:

- Tentativa em `reserved` (upload ainda não confirmado):
  1. Gera **novo** `reservation_token` em memória.
  2. Calcula `new_hash = hash(new_reservation_token)`.
  3. Incrementa `reservation_token_version` (`v := v + 1`).
  4. **Atualiza atomicamente** `reservation_token_hash = new_hash` e
     `reservation_token_version = v` na linha da tentativa, dentro da
     mesma transação que também renova `last_upload_token_issued_at` e
     estende `token_may_remain_valid_until = now() + 2h`.
  5. Emite **novo** `upload_token` do Storage para o **mesmo**
     `internal_path`.
  6. Devolve `reservation_token`, `reservation_token_version`,
     `upload_token`, `token_valid_until`, `commit_deadline` e o mesmo
     `ingestion_id`/`ingestion_attempt_id`/`internal_path`.
  7. Após a rotação, `reservation_token` e `reservation_token_version`
     **antigos** deixam de ser aceitos por `/commit`
     (`403 stale_token_version`).

- Tentativa em `uploaded` ou `processing`:
  - **Não** rotaciona `reservation_token` nem `reservation_token_version`.
  - Retorna resposta idempotente do estado atual, **sem** emitir novo
    `upload_token` e **sem** expor `reservation_token`.
  - Corpo típico: `200 { ingestion_id, ingestion_attempt_id, status:
    "already_processing", commit_deadline, token_valid_until }`.

- Tentativa em `succeeded`:
  - **Não** rotaciona nada.
  - Retorna `200 { status: "already_succeeded", ingestion_id, ... }`.

- Tentativa em `failed_retryable` ou `expired`:
  - Pode ser criada uma **nova tentativa** para a mesma ingestão desde
    que o `/prepare` chegue com um `github_run_id` **diferente** e
    dentro dos limites de §11. A nova tentativa nasce em `reserved`
    com sua própria `reservation_token_version = 1`.

- Tentativa em `failed_terminal` ou ingestão com `succeeded_attempt_id`
  fixado no mesmo `sha256`:
  - `/prepare` não abre nova tentativa; retorna resposta idempotente
    correspondente (`409 failed_terminal` ou `200 duplicate`, conforme
    §6/§7).

A atualização de `reservation_token_hash`, `reservation_token_version`,
`last_upload_token_issued_at` e `token_may_remain_valid_until` é
**serializada** com o estado da tentativa (por `SELECT ... FOR UPDATE`
ou atualização condicional equivalente em F1). Duas chamadas
concorrentes de `/prepare` para a mesma tentativa serializam; uma delas
observa `reservation_token_version` já incrementada e devolve a versão
vencedora, sem duplicar reservas.

### §4.6 Objetos órfãos e janela de segurança

- Um `upload_token` emitido pode continuar aceito pelo Storage até
  `token_may_remain_valid_until`, mesmo depois de `commit_deadline`.
- Objetos criados após `commit_deadline` são classificados como
  `orphaned` no estado da ingestão/tentativa (§6).
- Limpeza de objetos `orphaned` só pode ocorrer **depois** de
  `token_may_remain_valid_until + margem` (padrão sugerido: +30 min), e
  **sempre** fora do fluxo quente de `/prepare`/`/commit`, por rotina
  auditável separada.

### §4.7 Respostas de erro

Formato uniforme:

```
{ "error": "<codigo_snake_case>", "message": "<curto, neutro>" }
```

Regras:

- Nunca retornar stack trace, SQL, nomes de tabela/coluna, path interno
  além do já emitido para o próprio chamador, `upload_token`,
  `reservation_token`, `reservation_token_hash`, assinatura ou qualquer
  secret.
- Códigos HTTP: `400` shape, `401` HMAC/timestamp/key_id, `403`
  `reservation_token_invalid` / `stale_token_version`, `405` método,
  `409` estado/conflito, `413` tamanho, `415` content-type, `429` rate
  limit, `500` erro interno.

---

## §5 — HMAC

- Cabeçalhos obrigatórios:
  - `x-ingest-key-id` — obrigatório, identifica qual segredo assinou.
  - `x-ingest-timestamp` — ISO-8601 UTC. Janela aceita: ± 5 min do
    relógio do servidor.
  - `x-ingest-signature` — HMAC-SHA256 em hex (64 chars).
- Fórmula: `HMAC_SHA256(secret_do_key_id, timestamp + "." + rawBody)`,
  onde `rawBody` são os **bytes crus** recebidos antes de qualquer
  parsing JSON.
- Comparação:
  1. `x-ingest-signature` deve casar `[0-9a-f]{64}`; caso contrário
     `401 invalid_signature` sem prosseguir.
  2. Converter hex → `Uint8Array` de 32 bytes.
  3. Comparar sempre em tempo constante, **byte a byte, sobre buffers
     de mesmo tamanho** (`timingSafeEqual` do `node:crypto` no runtime
     Deno da Edge Function, ou equivalente Deno standard comprovado em
     F0.2). **Nunca** comparar assinaturas por `===` de string.
- Rotação:
  - A Edge Function mantém um mapa `{ key_id → secret }` com **um ou
    dois** segredos válidos simultaneamente.
  - Procedimento: gerar `new_secret` com `key_id = "kN"`; deploy com
    `{ old, new }`; GitHub atualiza segredo e passa a enviar
    `x-ingest-key-id: kN`; observar sucesso; deploy removendo `old`.
  - PROJ-GDT pode revogar unilateralmente removendo `old`; para não
    interromper a operação, o secret do robô deve ser atualizado antes.

### §5.1 Modelo de ameaça do HMAC

Correção explícita: **o HMAC, por si só, não restringe o chamador a um
único objeto**. Cada `signed upload token` autoriza um único `path`
específico; o HMAC autoriza apenas o chamador a **solicitar** chamadas
a `/prepare` e `/commit`.

Consequência: um HMAC comprometido pode, até ser revogado, solicitar
**múltiplos** tokens de upload para múltiplos paths gerados pelo
servidor. Mitigações obrigatórias:

- Rate limit por `key_id` (§11).
- Máximo de reservas simultâneas por `source` (§11).
- Máximo de tentativas por `github_run_id` (§11).
- Idempotência por conteúdo (`source + sha256`, §7).
- Alertas em `failed_retryable` recorrente e picos de `/prepare` (F6).
- Rotação rápida de `key_id` (§5).
- **Nenhuma `service_role` do PROJ-GDT é exposta ao GitHub**, em nenhuma
  hipótese; um HMAC comprometido permanece confinado ao domínio de
  ingestão.

Higiene: `secret`, `x-ingest-signature`, `reservation_token`,
`reservation_token_hash` e `upload_token` **nunca** são registrados em
logs, respostas ou métricas.

---

## §6 — Estados de tentativa (`pcp_ingestion_attempts`) e resultados de requisição

### §6.1 Estados formais da tentativa

- `reserved` — `/prepare` aceito; linha da tentativa criada; aguardando
  upload/commit.
- `uploaded` — `/commit` recebido, download efetuado, SHA conferido;
  antes de iniciar o pipeline de negócio.
- `processing` — pipeline de negócio em andamento (parser + gravação),
  sob `processing_lease` ativo.
- `succeeded` — pipeline concluído com sucesso e finalização atômica
  aplicada (§8.3).
- `failed_retryable` — falha classificada como transitória. Nova
  tentativa com novo `github_run_id` é permitida (§7).
- `failed_terminal` — falha classificada como permanente para este
  conteúdo. Nova tentativa **não** é permitida sem intervenção humana.
- `expired` — `commit_deadline` estourado sem `/commit` bem-sucedido.
- `orphaned` — objeto no Storage sem tentativa comprovada (upload
  tardio após `commit_deadline`, upload sem `/commit` correspondente
  ou reserva cancelada com objeto remanescente).

Classificação de falha:

- **Retryable:** timeout de rede, 5xx transitório do Storage,
  indisponibilidade momentânea do banco, erro de conexão, perda de
  `processing_lease` sem finalização.
- **Terminal:** `hash_mismatch`, `content_metadata_conflict`,
  `object_path_conflict` com SHA divergente, XLSX estruturalmente
  inválido após upload confirmado.

### §6.2 Resultados pré-reserva (não criam ingestão nem tentativa)

Os resultados abaixo ocorrem **antes** da criação de qualquer linha e
**não** geram estado em `pcp_ingestions` ou `pcp_ingestion_attempts`:

- `invalid_signature`
- `invalid_timestamp`
- `invalid_key_id`
- `invalid_shape`
- `payload_too_large`
- `rate_limited`
- `unsupported_method`
- `unsupported_content_type`

Ficam somente em **logs estruturados** ou, se aprovado em F1, em uma
tabela separada `pcp_ingestion_requests` dedicada a requisições
rejeitadas antes da reserva. Nunca poluem as tabelas de ingestões e
tentativas.

### §6.3 Resultados de chamada que não matam a reserva

Os resultados abaixo são respostas específicas ao chamador e **não**
alteram o estado da tentativa; a reserva continua válida enquanto o
`commit_deadline` não estourar e a versão vigente do token não for
substituída por outra rotação:

- `reservation_token_invalid` — hash/token não confere com o vigente.
- `stale_token_version` — versão apresentada não é a vigente.
- `already_processing` — outra execução detém `processing_lease`.
- `duplicate` — mesma ingestão em `succeeded` para o mesmo `sha256`.
- `already_succeeded` — tentativa idêntica já concluída com sucesso.

### §6.4 Erros que **alteram** estado da tentativa

Somente erros associados à tentativa real e comprovados **após** upload
podem transitar a tentativa para estado terminal:

- `hash_mismatch` — SHA baixado difere do reservado.
- `object_path_conflict` com SHA divergente — colisão real de conteúdo.
- XLSX estruturalmente inválido após upload confirmado — parser
  rejeita conteúdo com erro terminal.
- Estouro de `commit_deadline` sem `/commit` bem-sucedido → `expired`.

---

## §7 — Identidade, entidades e idempotência

### §7.1 Duas entidades conceituais

Este planejamento formaliza duas entidades distintas. O DDL real vai
para F1; aqui é apenas desenho conceitual, **sem aplicar SQL**.

**`public.pcp_ingestions` — uma linha por conteúdo.**

- Identidade: `UNIQUE(source, sha256)`.
- Metadados imutáveis do conteúdo:
  - `size_bytes`
  - `row_count`
  - `reference_date`
- Estado agregado da ingestão (derivado das tentativas):
  `pending | in_progress | succeeded | failed_retryable | failed_terminal`.
- Timestamps: `created_at`, `updated_at`, `succeeded_at` (opcional).
- `successful_attempt_id` (opcional): ponteiro para a tentativa que
  concluiu com sucesso.

**`public.pcp_ingestion_attempts` — uma linha por tentativa.**

- `ingestion_id` FK → `public.pcp_ingestions.id`.
- `github_run_id`.
- `extracted_at`.
- `internal_path`.
- `reservation_token_hash` (nunca em texto puro).
- `reservation_token_version` (int, incrementa a cada rotação de §4.5).
- `commit_deadline`.
- `last_upload_token_issued_at`.
- `token_may_remain_valid_until`.
- `state` (§6.1).
- `error_code` (código curto, snake_case).
- `error_message` (mensagem neutra; sem PII, sem secret, sem token,
  sem hash).
- `import_batch_id` (FK para `import_batches` quando pipeline avança).
- `processing_lease_token` (opaco; identifica o detentor atual do lease).
- `processing_lease_expires_at`.
- `started_at`.
- `finished_at`.

Identidades:

- **Identidade do conteúdo:** `source + sha256`.
- **Identidade da tentativa:** `ingestion_id + github_run_id`, ou
  restrição equivalente formalmente definida em F1 (por exemplo,
  UNIQUE parcial sobre `(ingestion_id, github_run_id)` restrita a
  estados não terminais). O detalhe final do índice é decidido em F1.

### §7.2 Regras de idempotência

- Mesmo `source + sha256` já em `succeeded` → `200 duplicate`; nenhuma
  nova reserva, nenhum novo upload, nenhuma nova tentativa.
- Mesmo `source + sha256` com **algum** metadado imutável divergente
  (`size_bytes`, `row_count`, `reference_date`) →
  `409 content_metadata_conflict` (terminal para esta tentativa; não
  altera a ingestão existente).
- Mesma tupla `(ingestion_id, github_run_id)` com tentativa em
  `reserved` → devolve a mesma tentativa, aplicando §4.5 (rotação de
  `reservation_token`/`version`).
- Mesmo `sha256` com **novo** `github_run_id`, após tentativa anterior
  ter entrado em `failed_retryable` ou `expired` → **nova tentativa**
  controlada, respeitando os limites de §11.
- Ingestão com tentativa em `failed_terminal` → nova tentativa **não**
  é aberta sem intervenção humana.

`github_run_id` **não** é identidade de conteúdo; nunca substitui
`sha256`.

---

## §8 — Concorrência: duas leases distintas

Este planejamento separa formalmente **duas** leases, com propósitos
diferentes e independentes.

### §8.1 Reserva de upload (lease de emissão)

Objetivo: dar ao robô uma janela finita para completar upload + commit
sem manter locks longos.

- Campos: `commit_deadline`, `reservation_token_hash`,
  `reservation_token_version`.
- Cria/atualiza em `/prepare` (§4.5).
- Consome em `/commit`: `/commit` só é aceito se o token apresentado
  casar o hash **e** a versão vigentes.
- Estourar `commit_deadline` transita a tentativa para `expired` (§6.1)
  e libera a criação de nova tentativa (se `github_run_id` mudar) sem
  overlap ativo.

### §8.2 Lease de processamento

Objetivo: garantir que apenas **uma** execução por vez conduza o
pipeline de uma tentativa, mesmo que o `/commit` seja reentrado.

- Campos: `processing_lease_token`, `processing_lease_expires_at`.
- **Claim atômico:** quando o `/commit` chega e a tentativa está apta
  a entrar em `processing`, a Edge Function grava
  `processing_lease_token = <novo opaco>` e
  `processing_lease_expires_at = now() + T_lease` **em uma única
  atualização condicional** (por exemplo,
  `UPDATE ... WHERE processing_lease_expires_at IS NULL OR now() >
  processing_lease_expires_at`). Perdedores recebem
  `409 already_processing`.
- **Renovação:** o detentor do lease renova periodicamente
  `processing_lease_expires_at` durante o pipeline, sempre com
  `WHERE processing_lease_token = <meu_token>`. Falha em renovar =
  perda de lease.
- **Takeover:** só é permitido **depois** de `processing_lease_expires_at`
  ter estourado. O novo detentor grava um novo `processing_lease_token`
  (não reutiliza o anterior).
- **Finalização:** qualquer transição terminal (para `succeeded`,
  `failed_retryable` ou `failed_terminal`) exige o `processing_lease_token`
  **vigente**. Uma execução antiga cujo lease expirou **nunca** pode
  finalizar uma tentativa que foi assumida por outra execução; sua
  finalização é rejeitada por atualização condicional.
- **Perda de lease:** perder o lease durante o pipeline **interrompe
  imediatamente** a execução em curso e **impede** declaração de
  sucesso. O caso vira `failed_retryable` sob responsabilidade do
  próximo detentor (via reconciliação, §8.4), nunca sob responsabilidade
  do executor que perdeu o lease.

### §8.3 Finalização atômica

Uma finalização de sucesso é executada como **uma única transação** que:

1. Valida `processing_lease_token` vigente (`WHERE
   processing_lease_token = :meu`).
2. Fecha a linha correspondente em `import_batches` como `success`
   (contadores, `finished_at`).
3. Grava contadores/estatísticas na tentativa (linhas processadas,
   duração, etc.).
4. Marca `pcp_ingestion_attempts.state = 'succeeded'`, com
   `finished_at`, `error_code = NULL`, `error_message = NULL`.
5. Atualiza `pcp_ingestions` (`successful_attempt_id`,
   `state = 'succeeded'`, `succeeded_at`).
6. Consolida timestamps.

Se **qualquer** passo falhar, **nenhuma** dessas mudanças terminais
pode ser confirmada parcialmente. A transação inteira aborta; a
tentativa permanece em `processing` até renovação/expiração de lease e
recai em reconciliação (§8.4).

Finalizações de falha (`failed_retryable`, `failed_terminal`) seguem a
mesma regra: exigem `processing_lease_token` vigente e são aplicadas
atomicamente sobre `pcp_ingestion_attempts` e, quando cabível, sobre
`import_batches` (marcando o batch como `failed` com código
apropriado).

### §8.4 Reconciliação

Rotina periódica (F6/F7) trata os seguintes cenários sem depender do
executor original:

- **Tentativa em `processing` com lease expirado, sem
  `import_batch_id`:** libera a tentativa, marca `failed_retryable`
  (código `lease_lost_before_batch`). Nenhuma linha de negócio foi
  inserida.
- **Tentativa em `processing`, `import_batch_id` presente, `import_batches`
  ainda `running`:** reivindica novo `processing_lease_token` (após
  expiração), fecha o batch como `failed_retryable`
  (`lease_lost_during_batch`) e transita a tentativa para
  `failed_retryable`. **Nunca** declara sucesso a partir da reconciliação.
- **Linhas do pipeline já inseridas antes de queda:** o retry protegido
  por `attendance_hash` (mantido no pipeline atual) garante idempotência
  de linha; a nova tentativa aceita reprocessar sem duplicar registros
  de negócio.
- **Tentativa em `reserved` com `commit_deadline` estourado:**
  transita para `expired`. Objetos remanescentes ficam sujeitos ao
  fluxo `orphaned` (§4.6).
- **Objeto no Storage sem tentativa correspondente após
  `token_may_remain_valid_until + margem`:** classifica como
  `orphaned` para limpeza auditável (§4.6).

Nenhum estado terminal (`succeeded`, `failed_terminal`, `orphaned`)
pode voltar para estado anterior por reconciliação.

---

## §9 — Objeto já existente e integridade

Cenário: no momento do `uploadToSignedUrl`, o objeto em `internal_path`
já existe (por exemplo, tentativa anterior que subiu bytes mas não
completou `/commit`).

Comportamento contratual do robô:

1. Se `uploadToSignedUrl` retornar **sucesso**, o robô prossegue e
   chama `/commit` normalmente.
2. Se `uploadToSignedUrl` retornar **conflito de objeto existente** (o
   `createSignedUploadUrl` foi emitido com `upsert:false`), o robô
   **também** chama `/commit` normalmente, sem tentar sobrescrever nem
   apagar.
3. `/commit` sempre baixa o objeto do path e recalcula SHA-256 local
   (não confia em HEAD/stat isolado).
4. **SHA igual ao reservado** → reaproveitamento idempotente: a
   tentativa segue para `uploaded` → `processing` → `succeeded`
   normalmente.
5. **SHA divergente** → `409 object_path_conflict` (terminal para esta
   tentativa; §6.4). **Nenhuma sobrescrita.** **Nenhuma exclusão
   automática.** O objeto pré-existente é preservado e o operador
   humano decide (F6/F7).

`attempt_suffix` no path (§4.2) reduz colisões acidentais mesmo em
cenários de timestamps próximos e prefixo `hash12` coincidente.

---

## §10 — Contrato do Storage (para F0.2 e F3)

Fatos a tratar como contrato:

- `createSignedUploadUrl(path, { upsert: false })` — controla `upsert`
  no **momento da emissão** do token.
- `uploadToSignedUrl(path, token, buffer, opts)` — **não** aceita
  controle de `upsert`; o comportamento vem do token.
- Token de upload emitido por `createSignedUploadUrl` é atualmente
  válido por **2 horas**; esse valor é imposto pelo Supabase Storage e
  observado pelo cliente, não configurado.
- `commit_deadline` (5 min) é **independente** do TTL do token.
- O bucket `relatorios` no PROJ-GDT deve **já existir** no momento da
  chamada. F3 cria; F0.2 assume presença apenas em ambiente local
  descartável (§13).
- Path é construído exclusivamente pelo servidor (§4.2).
- HEAD/stat não comprova SHA; somente download + hash.

---

## §11 — Controles de abuso e limites

Aplicáveis a `/prepare` e `/commit`:

- Corpos de `/prepare` e `/commit` limitados a **8 KB** cada.
- `size_bytes` do XLSX declarado em `/prepare`: máximo **10 MB**;
  excedente → `413 payload_too_large` **antes** de qualquer escrita.
- Rate limit por `key_id` em janela deslizante (valor de partida
  sugerido: 60 chamadas / 10 min; valor final em F3).
- Máximo de reservas simultâneas em `reserved` por `source`: pequeno
  (sugerido: 3).
- Máximo de tentativas por `github_run_id`: pequeno (sugerido: 5) para
  cortar loops de retry defeituoso do robô.
- Reserva **nunca** é criada antes de todas as validações (HMAC,
  timestamp, key_id, shape, tamanho, limites, idempotência). Rejeição =
  zero linhas gravadas.
- Respostas de erro seguem §4.7. Logs contêm apenas hashes e IDs
  (`ingestion_id`, `ingestion_attempt_id`, `github_run_id`, `sha256`,
  `key_id`); **nunca** `upload_token`, `reservation_token`,
  `reservation_token_hash`, assinatura ou bytes do XLSX.

---

## §12 — Path histórico e privacidade

- Prefixo `pcp/<reference_date>/` mantém agrupamento cronológico
  navegável.
- Sufixo `<extracted_at>-<hash12>-<attempt_suffix>.xlsx` garante
  unicidade, rastreio da tentativa e discriminação entre tentativas
  com o mesmo hash truncado.
- Nenhum campo de PII entra no path. `github_run_id` não entra no path
  (fica apenas no banco/log).
- Bucket `relatorios` do PROJ-GDT é **privado**; não há URLs públicas
  emitidas para o robô. Todo acesso do robô é via signed upload token.

---

## §13 — F0.2: prova local e descartável

F0.2 ocorre **antes** da criação do bucket remoto em F3. Regras:

- Rodar exclusivamente com **Supabase CLI local** (`supabase start`).
- Criar apenas **bucket local temporário** `relatorios`.
- Ambiente **descartável**; destruir ao final (`supabase stop --no-backup`).
- **Nenhuma** conexão de escrita com PROJ-GDT.
- **Nenhuma** conexão de escrita com PROJ-EXT.
- **Nenhum** secret real. HMAC e chaves usadas em F0.2 são **somente de
  teste**, gerados localmente e descartados.
- Fixtures são sintéticas ou anonimizadas; nenhuma PII real.
- Produzir relatório com: comandos executados, versões (`deno --version`,
  `supabase --version`), respostas HTTP observadas, SHA-256 dos artefatos
  de teste, comportamento observado de `createSignedUploadUrl`/
  `uploadToSignedUrl`, forma exata do erro em conflito de path,
  comportamento observado de rotação de `reservation_token_version`,
  claim/renovação/takeover de `processing_lease`, medição do bundle
  Deno.
- **Nenhum deploy remoto.** Nenhum toque em `service_role` de qualquer
  projeto real.

---

## §14 — Fases

- **F0** — auditoria e prova de compatibilidade Deno + equivalência
  Node/Deno (concluída, documental).
- **F0.1** — equivalência com o importador manual atual usando fixture
  real sanitizada (não iniciada; não autorizada).
- **F0.2** — POC local descartável do fluxo prepare/upload/commit,
  incluindo rotação de `reservation_token_version` e ciclo de
  `processing_lease` (não iniciada; não autorizada).
- **F1** — modelo SQL: `pcp_ingestions`, `pcp_ingestion_attempts`,
  índices, restrições únicas, RLS mínima, opcionalmente
  `pcp_ingestion_requests` para §6.2. (não iniciada; não autorizada).
- **F2** — Edge Function `ingest-pcp` (código, validações HMAC,
  endpoints, rotação de token e lease).
- **F3** — infra remota: criação do bucket `relatorios` no PROJ-GDT,
  configuração de `[functions.ingest-pcp] verify_jwt = false`,
  publicação dos secrets HMAC.
- **F4** — integração com o pipeline atual (`parse-connect-xlsx.ts`
  compartilhado, adaptadores server-side).
- **F5** — alteração no robô GitHub: adicionar chamada
  `/prepare` → `uploadToSignedUrl` → `/commit` **após** a publicação
  bem-sucedida no PROJ-EXT.
- **F6** — observabilidade: métricas de estados de ingestão e
  tentativa, alertas de `failed_retryable` recorrente, painel de
  `orphaned`, alarme de perda de `processing_lease`.
- **F7** — rotina auditável de reconciliação (§8.4) e limpeza de
  `orphaned` após `token_may_remain_valid_until + margem`.
- **F8** — rollout e monitoramento em janela reduzida. A tela `/import`
  **permanece como contingência** após a homologação automática. Nesta
  baseline **não** é planejado corte definitivo do fluxo manual.
  Qualquer desativação futura do `/import` exige:
  - decisão separada, fora desta baseline;
  - autorização explícita;
  - período de estabilidade demonstrado por métricas de F6;
  - runbook de emergência escrito;
  - comprovação de equivalência operacional entre fluxo manual e
    automático.

---

## §15 — Riscos

- Token de upload de 2 h aceito pelo Storage após revogação do HMAC:
  mitigado por `commit_deadline` curto e classificação `orphaned`
  (§4.6, §16).
- Objeto pré-existente com SHA divergente: bloqueado por
  `object_path_conflict`; nenhuma sobrescrita automática (§9).
- HMAC comprometido: pode solicitar múltiplos tokens até revogação;
  contido por rate limit, máximo de reservas, idempotência, alertas e
  rotação rápida (§5.1, §11).
- Retry defeituoso do robô: contido por limites de §11 e por
  rotação de `reservation_token_version` (§4.5).
- Rotação de HMAC mal coordenada: janela de dois segredos ativos evita
  janela cega (§5).
- Perda silenciosa de `processing_lease`: mitigada por atualização
  condicional em toda finalização (§8.2, §8.3) e reconciliação (§8.4).
- Bundle Deno do parser XLSX grande (~13,4 MB observado em F0): impacta
  cold start; monitorar em F0.2 e F6.
- Bucket criado com política errada: F3 cobre; F0.2 usa apenas bucket
  local descartável.

---

## §16 — Rollback

Três níveis de rollback, do menos ao mais invasivo:

1. **Revogar/rotacionar HMAC** — remove `key_id` ativo no mapa da Edge
   Function. Bloqueia **novas** chamadas `/prepare` e `/commit`. **Não**
   invalida `upload_token` já emitidos pelo Storage: eles seguem aceitos
   até `token_may_remain_valid_until`. Uploads tardios nessa janela
   geram objetos que ficam sem `/commit` válido e são classificados como
   `orphaned` (§4.6, §6).
2. **Desligar a Edge Function** — remove o gatilho de ingestão sem tocar
   no banco. O robô continua publicando no PROJ-EXT normalmente. Nenhum
   dado de negócio afetado. A tela `/import` permanece disponível como
   contingência (§14).
3. **Reverter alteração no robô (F5)** — remove a segunda chamada,
   voltando ao estado atual (apenas PROJ-EXT). Nenhuma dependência dura
   é introduzida no PROJ-EXT pelo B2. A tela `/import` continua sendo
   o canal de ingestão.

Em todos os casos, os dados já ingeridos com sucesso permanecem
intactos.

---

## §17 — Encerramento

Somente este documento de planejamento foi criado nesta rodada. Nenhum
arquivo de produção, código executável, SQL, migration, bucket, secret
ou robô foi alterado.

**Recomendação:** manter B2 conforme descrito nesta baseline r3.

**F0.1** (equivalência com o importador manual) **não foi iniciada** e
**não está autorizada**.

**F0.2** (POC local do fluxo assinado, incluindo rotação de
`reservation_token_version` e ciclo de `processing_lease`) **não foi
iniciada** e **não está autorizada**.

**F1** (modelo SQL de `pcp_ingestions` + `pcp_ingestion_attempts`)
**não foi iniciada** e **não está autorizada**.

Nenhuma fase posterior iniciada.
