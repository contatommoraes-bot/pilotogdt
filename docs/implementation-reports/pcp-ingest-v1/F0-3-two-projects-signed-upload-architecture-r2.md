# F0.3-r2 — Arquitetura consolidada: dois projetos Supabase com upload assinado (B2)

**Status:** somente planejamento. Nenhuma implementação autorizada.
F0.1, F0.2 e F1 **não foram iniciadas**. Nenhum código, SQL, migration,
bucket, secret ou robô foi alterado.

**Escopo desta baseline:** este documento é a **única baseline
autoritativa** da arquitetura de ingestão automática do relatório PCP
Connect no cenário de dois projetos Supabase distintos. Substitui, de
forma autossuficiente, as versões `F0-3-two-projects-signed-upload-architecture.md`
e `F0-3-two-projects-signed-upload-architecture-r1.md`. Nenhuma leitura
das versões anteriores é exigida.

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
| Segredo do PROJ-GDT no GitHub | `service_role` (bypass RLS total) | HMAC de escopo único |
| Escopo do que o GitHub pode escrever | qualquer objeto/qualquer bucket | um path emitido pelo GDT |
| Revogação de acesso | rotacionar `service_role` (impacto amplo) | rotacionar HMAC (impacto restrito à ingestão) |
| Auditabilidade da entrega | log genérico de Storage | linha `pcp_ingestions` + logs estruturados |
| Idempotência e concorrência | fica a cargo do consumidor | modelada explicitamente no `/prepare`/`/commit` |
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
       |                                     | idempotência; reserva ingestion;   |
       |                                     | createSignedUploadUrl(upsert:false)|
       |                                     |----------------------------------->|
       |                                     |                       upload_token |
       |                                     |<-----------------------------------|
       |          200 { ingestion_id,        |                                    |
       |               reservation_token,    |                                    |
       |               internal_path,        |                                    |
       |               upload_token,         |                                    |
       |               token_valid_until,    |                                    |
       |               commit_deadline }     |                                    |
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
       |     ingestion_id, reservation_token,|                                    |
       |     sha256, size_bytes,             |                                    |
       |     github_run_id }                 |                                    |
       |------------------------------------>|                                    |
       |                                     | valida HMAC, hash(reservation_token|
       |                                     |   ) == reservation_token_hash,     |
       |                                     | download do objeto, recalcula SHA, |
       |                                     | compara com sha256 reservado;      |
       |                                     | transita reserved -> uploaded ->   |
       |                                     |   processing -> succeeded          |
       |          200 { status }             |                                    |
       |<------------------------------------|                                    |
```

Elementos-chave:

- Robô **não escolhe** `internal_path`. O path é construído pelo servidor
  a partir de metadados validados (§4.2).
- `createSignedUploadUrl` é chamado com `upsert:false`. Se o path já
  existir, o fluxo entra na verificação de conflito (§9).
- `uploadToSignedUrl` **não** aceita controle de `upsert`; o
  comportamento vem do token emitido em `createSignedUploadUrl`.
- Nenhum byte do XLSX trafega pelos corpos de `/prepare` ou `/commit`.

---

## §4 — Contrato dos endpoints

### §4.1 Endpoints

- `POST /prepare` — reserva a ingestão e devolve o material necessário
  para o upload.
- `POST /commit` — declara upload concluído; a Edge Function verifica e
  dispara o pipeline de negócio.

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
escrita. Somente após todas as validações a linha `pcp_ingestions` é
criada. O `internal_path` é construído pelo servidor:

```
pcp/<reference_date>/<extracted_at_normalizado>-<hash12>-<attempt_id>.xlsx
```

onde:

- `reference_date` = `YYYY-MM-DD`
- `extracted_at_normalizado` = `YYYY-MM-DDTHH-mm-ss` em UTC
- `hash12` = primeiros 12 hex de `sha256`
- `attempt_id` = identificador curto (6–8 chars) gerado pelo servidor,
  garantindo unicidade mesmo com colisões de segundo e de hash truncado

### §4.3 Resposta `/prepare` (200)

```
{
  "ingestion_id":        "<uuid>",
  "reservation_token":   "<opaco, entregue uma única vez>",
  "internal_path":       "pcp/YYYY-MM-DD/...-<attempt_id>.xlsx",
  "upload_token":        "<token do Storage, não persistido>",
  "token_valid_until":   "<agora + 2h>",
  "commit_deadline":     "<agora + 5min>"
}
```

Regras:

- `reservation_token` é **entregue apenas em texto puro nesta resposta**.
  A Edge Function persiste **somente** `reservation_token_hash`
  (hash forte, ex.: SHA-256 do token) na linha `pcp_ingestions`.
- `upload_token` **nunca** é persistido no banco nem registrado em logs.
  Ele fica apenas com o robô, no tempo estritamente necessário para o
  upload. A Edge Function guarda no máximo `last_upload_token_issued_at`
  e `token_may_remain_valid_until` (§4.6).
- `token_valid_until` reflete o TTL observado do Storage (**2 horas**,
  fixo pelo Supabase; **não** é configurável pelo GDT sem prova empírica
  em F0.2).
- `commit_deadline` é imposto pela Edge Function (**5 minutos** por
  padrão), independente do TTL do Storage.

### §4.4 Requisição `/commit`

Headers idênticos aos de `/prepare` (mesmo HMAC).

Body JSON:

- `ingestion_id`
- `reservation_token`
- `sha256`
- `size_bytes`
- `github_run_id`

O servidor:

1. Valida HMAC, shape e limites (mesmas regras de `/prepare`).
2. Carrega a linha `pcp_ingestions` por `ingestion_id`.
3. Calcula `hash(reservation_token)` recebido e compara, em tempo
   constante, com `reservation_token_hash` persistido.
   - Divergente, ausente ou malformado → `403 reservation_token_invalid`.
4. Verifica `commit_deadline`. Estourado → `409 reservation_expired`.
5. Faz download do objeto em `internal_path` e recalcula SHA-256 sobre
   os bytes baixados. HEAD/stat **não** substitui: apenas o download +
   hash comprovam integridade.
6. Compara SHA calculado com `sha256` reservado. Divergente →
   `409 hash_mismatch` (terminal).
7. Compara `size_bytes` recebido com tamanho declarado na reserva.
   Divergente → `409 content_metadata_conflict` (terminal).
8. Transita estados `reserved` → `uploaded` → `processing` → `succeeded`
   dentro do pipeline (§6).

### §4.5 `/prepare` idempotente (reemissão de upload_token)

Chamada de `/prepare` com mesma tupla identificadora e reserva ainda em
estado `reserved`:

- Retorna o **mesmo** `ingestion_id` e o **mesmo** `internal_path`.
- Emite um **novo** `upload_token` para o **mesmo** `internal_path`
  (o token anterior segue tecnicamente válido no Storage; não há como
  revogá-lo individualmente).
- Registra `last_upload_token_issued_at = now()` e atualiza
  `token_may_remain_valid_until = now() + 2h`.
- **Não** re-emite `reservation_token`; se o robô perdeu o token, é caso
  para nova tentativa com novo `github_run_id` após expiração natural, e
  não para reemissão.

### §4.6 Objetos órfãos e janela de segurança

- Um `upload_token` emitido pode continuar aceito pelo Storage até
  `token_may_remain_valid_until`, mesmo depois de `commit_deadline`.
- Objetos criados após `commit_deadline` são classificados como
  `orphaned` no estado da ingestão (§6).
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
  `reservation_token`, assinatura ou qualquer secret.
- Códigos HTTP: `400` shape, `401` HMAC/timestamp/key_id, `403`
  reservation_token_invalid, `405` método, `409` estado/conflito, `413`
  tamanho, `415` content-type, `429` rate limit, `500` erro interno.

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
  3. Comparar sempre em tempo constante, byte a byte, buffers de mesmo
     tamanho (`timingSafeEqual` do `node:crypto` no runtime Deno da Edge
     Function, ou equivalente comprovado em F0.2).
  4. **Nunca** comparar assinaturas por `===` de string.
- Rotação:
  - A Edge Function mantém um mapa `{ key_id → secret }` com **um ou
    dois** segredos válidos simultaneamente.
  - Procedimento: gerar `new_secret` com `key_id = "kN"`; deploy com
    `{ old, new }`; GitHub atualiza segredo e passa a enviar
    `x-ingest-key-id: kN`; observar sucesso; deploy removendo `old`.
  - PROJ-GDT pode revogar unilateralmente removendo `old`; para não
    interromper a operação, o secret do robô deve ser atualizado antes.
- Higiene: `secret`, `x-ingest-signature`, `reservation_token` e
  `upload_token` **nunca** são registrados em logs, respostas ou métricas.

---

## §6 — Estados de `pcp_ingestions`

Estados formais:

- `reserved` — `/prepare` aceito; linha criada; aguardando upload/commit.
- `uploaded` — `/commit` recebido, download efetuado, SHA conferido;
  antes de iniciar o pipeline de negócio.
- `processing` — pipeline de negócio em andamento (parser + gravação).
- `succeeded` — pipeline concluído com sucesso.
- `failed_retryable` — falha classificada como transitória. Nova
  tentativa com novo `github_run_id` é permitida (§7).
- `failed_terminal` — falha classificada como permanente para este
  conteúdo. Nova tentativa **não** é permitida sem intervenção humana.
- `expired` — `commit_deadline` estourado sem `/commit` bem-sucedido.
- `orphaned` — objeto no Storage sem ingestão comprovada (upload tardio
  após `commit_deadline`, ou upload sem `/commit` correspondente).

Classificação de falha:

- **Retryable:** timeout de rede, 5xx transitório do Storage,
  indisponibilidade momentânea do banco, erro de conexão.
- **Terminal:** `hash_mismatch`, `content_metadata_conflict`,
  `object_path_conflict`, `reservation_token_invalid`,
  `invalid_signature`, `payload_too_large`, `invalid_shape`.

### §6.1 Resultados pré-reserva (não criam `pcp_ingestions`)

Os resultados abaixo ocorrem **antes** da criação da linha de reserva e
**não** geram estado em `pcp_ingestions`:

- `invalid_signature`
- `invalid_timestamp`
- `invalid_key_id`
- `invalid_shape`
- `payload_too_large`
- `rate_limited`
- `unsupported_method`
- `unsupported_content_type`

Esses resultados ficam somente em **logs estruturados** ou, se aprovado
em F1, em uma tabela separada `pcp_ingestion_requests` dedicada a
requisições rejeitadas antes da reserva. Nunca poluem a tabela de
ingestões efetivas.

---

## §7 — Identidade e idempotência

### §7.1 Identidade do conteúdo

- **Identidade do conteúdo:** `source + sha256`.
- Metadados imutáveis associados ao conteúdo:
  - `size_bytes`
  - `row_count`
  - `reference_date`

Se um `/prepare` ou `/commit` chegar com o mesmo `sha256` e algum desses
metadados **divergente** de uma ingestão pré-existente do mesmo `source`
→ `409 content_metadata_conflict` (terminal para esta tentativa; não
sobrescreve nada).

### §7.2 Identidade da tentativa

- **Identidade da tentativa (execução):** `github_run_id + sha256`.
- Metadados da tentativa (podem variar entre tentativas do mesmo conteúdo):
  - `github_run_id`
  - `extracted_at`
  - `key_id`
  - timestamps da chamada (`x-ingest-timestamp`, `created_at` da linha)

Regras:

- Ingestão em `succeeded` com o mesmo `sha256` → `200 duplicate`, sem
  criar nova reserva nem novo objeto.
- Reserva em `reserved` com a **mesma** tupla `(github_run_id, sha256)`
  → devolve a **mesma** reserva enquanto válida, aplicando §4.5.
- Mesma tupla `(github_run_id, sha256)` com metadados de conteúdo
  divergentes → `409 content_metadata_conflict`.
- Mesmo `sha256` com **novo** `github_run_id`, após tentativa anterior
  ter entrado em `failed_retryable` ou `expired` → **nova tentativa**
  controlada, respeitando os limites de §11.

`github_run_id` **não** é identidade de conteúdo; nunca substitui
`sha256`.

---

## §8 — Concorrência e lease renovável

- A reserva funciona como um **lease** com `commit_deadline`.
- Não existe advisory lock longo cobrindo toda a janela de upload.
  O controle é feito pela linha `pcp_ingestions` + `reservation_token_hash`.
- Duas chamadas concorrentes de `/prepare` com a mesma tupla
  identificadora resolvem por `INSERT ... ON CONFLICT DO NOTHING` (ou
  equivalente estrutural em F1), garantindo uma única reserva ativa; a
  perdedora recebe a mesma resposta idempotente (§4.5).
- Duas chamadas concorrentes de `/commit` para a mesma ingestão são
  serializadas por atualização condicional de estado
  (`UPDATE ... WHERE state = 'reserved'`); a segunda observa o estado já
  transitado e retorna resposta idempotente.
- Nenhum estado terminal (`succeeded`, `failed_terminal`, `orphaned`)
  pode voltar para estado anterior.

---

## §9 — Integridade e conflito de objeto no Storage

- `createSignedUploadUrl(internal_path, { upsert: false })`.
- Se, no momento do upload, o objeto em `internal_path` já existir:
  1. Executar `stat` para obter metadados básicos.
  2. Fazer **download controlado** do objeto (limitado ao teto de
     10 MB) e recalcular SHA-256.
  3. Se o SHA calculado for **igual** ao `sha256` reservado, permitir
     **reaproveitamento controlado** do objeto: a Edge Function segue
     para o `/commit` como se o upload tivesse ocorrido nesta tentativa.
  4. Se o SHA for **divergente** → `409 object_path_conflict`. Não
     sobrescrever. Não apagar automaticamente. Registrar como
     `orphaned` a inspeção humana.
- HEAD/stat isolado **não** comprova SHA. Apenas download + hash local
  comprovam integridade.
- O `attempt_id` incluído no path (§4.2) reduz colisões acidentais
  mesmo em cenários de timestamps próximos e prefixo `hash12` coincidente.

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
  (`ingestion_id`, `github_run_id`, `sha256`, `key_id`); nunca
  `upload_token`, `reservation_token`, assinatura ou bytes do XLSX.

---

## §12 — Path histórico e privacidade

- Prefixo `pcp/<reference_date>/` mantém agrupamento cronológico
  navegável.
- Sufixo `<extracted_at>-<hash12>-<attempt_id>.xlsx` garante unicidade,
  rastreio da tentativa e discriminação entre tentativas com o mesmo
  hash truncado.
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
  medição do bundle Deno.
- **Nenhum deploy remoto.** Nenhum toque em `service_role` de qualquer
  projeto real.

---

## §14 — Fases

- **F0** — auditoria e prova de compatibilidade Deno + equivalência
  Node/Deno (concluída, documental).
- **F0.1** — equivalência com o importador manual atual usando fixture
  real sanitizada (não iniciada; não autorizada).
- **F0.2** — POC local descartável do fluxo prepare/upload/commit
  (não iniciada; não autorizada).
- **F1** — modelo SQL: tabela `pcp_ingestions`, colunas de estado,
  índices, RLS mínima, opcionalmente `pcp_ingestion_requests` para §6.1.
  (não iniciada; não autorizada).
- **F2** — Edge Function `ingest-pcp` (código, validações HMAC, endpoints).
- **F3** — infra remota: criação do bucket `relatorios` no PROJ-GDT,
  configuração de `[functions.ingest-pcp] verify_jwt = false`,
  publicação dos secrets HMAC.
- **F4** — integração com o pipeline atual (`parse-connect-xlsx.ts`
  compartilhado, adaptadores server-side).
- **F5** — alteração no robô GitHub: adicionar chamada
  `/prepare` → `uploadToSignedUrl` → `/commit` **após** a publicação
  bem-sucedida no PROJ-EXT.
- **F6** — observabilidade: métricas de estados, alertas de
  `failed_retryable` recorrente, painel de `orphaned`.
- **F7** — rotina auditável de limpeza de `orphaned` após
  `token_may_remain_valid_until + margem`.
- **F8** — rollout, monitoramento em janela reduzida, corte definitivo
  do fluxo manual quando estável.

---

## §15 — Riscos

- Token de upload de 2 h aceito pelo Storage após revogação do HMAC:
  mitigado por `commit_deadline` curto e classificação `orphaned`
  (§4.6, §16).
- Objeto pré-existente com SHA divergente: bloqueado por
  `object_path_conflict`; nenhuma sobrescrita automática (§9).
- Retry defeituoso do robô: contido por limites de §11.
- Rotação de HMAC mal coordenada: janela de dois segredos ativos evita
  janela cega (§5).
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
   dado de negócio afetado.
3. **Reverter alteração no robô (F5)** — remove a segunda chamada,
   voltando ao estado atual (apenas PROJ-EXT). Nenhuma dependência dura
   é introduzida no PROJ-EXT pelo B2.

Em todos os casos, os dados já ingeridos com sucesso permanecem
intactos.

---

## §17 — Encerramento

Somente este documento de planejamento foi criado nesta rodada. Nenhum
arquivo de produção, código executável, SQL, migration, bucket, secret
ou robô foi alterado.

**Recomendação:** manter B2 conforme descrito nesta baseline r2.

**F0.1** (equivalência com o importador manual) **não foi iniciada** e
**não está autorizada**.

**F0.2** (POC local do fluxo assinado) **não foi iniciada** e **não
está autorizada**.

**F1** (modelo SQL) **não foi iniciada** e **não está autorizada**.

Nenhuma fase posterior iniciada.
