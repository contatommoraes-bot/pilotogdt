# F1 — Plano Técnico Final (documental, r2)

Status: **PLANO FINAL PARA REVISÃO — SOMENTE DOCUMENTAL**  
Autorização de execução: **NÃO CONCEDIDA**  
Pré-requisitos vinculantes: `F0-4-pre-f1-architectural-decisions-r1.md`
(decisões D1, D2, D3 em sua revisão r1, **APROVADA e imutável**).

Esta revisão **r2 substitui integralmente `F1-technical-plan-r1-final.md`**
e é autossuficiente. Não há versões intermediárias entre r1 e r2. A r2
recoloca a modelagem sobre a baseline `F0-3-two-projects-signed-upload-
architecture-r3` (identidade primária de conteúdo por `source + sha256`)
e endurece tokens de lease, finalização idempotente, autoria de sistema
para `import_batches`, `integrity_facts` e ACL.

Nenhum SQL, migration, código de produção, Edge Function, endpoint,
workflow, scanner, bucket, secret, integração de robô ou deploy é
autorizado por este documento. A F1-EXEC **não** foi iniciada.

---

## 1. Objetivo da F1

Especificar, em ambiente do projeto GDT, o **modelo de dados** e as
**RPCs internas** necessários para sustentar o pipeline PCP
`/prepare → upload assinado → /commit`, incorporando as decisões
arquiteturais D1–D3 (r1) e a identidade de conteúdo da F0.3-r3, e
deixá-lo pronto para autorização posterior de aplicação e testes
(F1-EXEC).

### Dentro do escopo desta F1

- Modelo de `pcp_ingestions` (agregado por conteúdo).
- Modelo de `pcp_ingestion_attempts` (tentativa por execução).
- Ajustes mínimos em `import_batches`, incluindo autoria de sistema.
- Estados e transições da tentativa e do agregado.
- Índices e constraints (unicidade determinística e parciais).
- Persistência apenas de hashes de tokens: `reservation_token_hash`,
  `processing_lease_token_hash`.
- RPCs internas de `prepare`, `lease_*` e `finalize`.
- RPC transacional de finalização (D1).
- RLS, `GRANT`/`REVOKE` e `search_path` fixo.
- Contratos de entrada e saída das RPCs.
- Whitelist fechada para `integrity_facts`.
- Idempotência e concorrência.
- Plano de testes SQL.
- Rollback documental (incluindo FK circular).
- SQL em **rascunho** somente após autorização posterior dentro de
  F1-DOC.

### Fora do escopo desta F1

- Edge Function (`ingest-pcp` ou equivalente).
- Arquivos em `supabase/functions/**`.
- Endpoints externos além dos já previstos (`POST /prepare`,
  `POST /commit`); `claim/renew/takeover/finalize` são mecanismos
  **internos**.
- Workflow GitHub e sua reexecução.
- Scanner executável (`.github/scripts/scan-artifact-secrets.sh`).
- Bucket de Storage e políticas de Storage.
- Secrets e sua gestão.
- Integração do robô F5.
- Alterações em PROJ-EXT.
- Qualquer deploy.
- Teste ponta a ponta PROJ-EXT → PROJ-GDT.
- Tabelas operacionais de destino além das referências mínimas já
  existentes.

## 2. Baseline consumida

- `F0-1-parser-equivalence-real-fixture.md` — equivalência do parser.
- `F0-2-local-signed-upload-poc.md` — fluxo B2 comprovado local
  (classificação: COMPATÍVEL COM AJUSTES).
- `F0-3-two-projects-signed-upload-architecture-r3.md` — arquitetura
  de dois projetos, contratos externos, formato de `internal_path`
  e **identidade primária de conteúdo por `source + sha256`**.
- `F0-4-pre-f1-architectural-decisions-r1.md` — decisões D1, D2, D3
  (r1, vinculantes e imutáveis).

## 3. Modelo de dados

Descrição documental. Nenhum SQL é entregue nesta rodada; o SQL em
**rascunho** só será produzido após autorização posterior dentro da
própria F1-DOC.

### 3.1 `pcp_ingestions` — identidade de conteúdo (F0.3-r3)

Uma linha em `pcp_ingestions` representa **um conteúdo lógico único**
identificado pelo par `(source, sha256)`. É o agregado por conteúdo;
uma ingestão pode ter múltiplas tentativas ao longo do tempo.

Campos mínimos (nomes indicativos):

- `id` — PK (uuid).
- `source` — `text`, `NOT NULL`, fixado server-side em `'pcp-connect'`
  nesta versão. `CHECK (source = 'pcp-connect')`.
- `sha256` — `bytea`, `NOT NULL`. SHA-256 do conteúdo canônico.
- `size_bytes` — `bigint`, `NOT NULL`, `> 0`.
- `row_count` — `int`, `NOT NULL`, `>= 0`.
- `reference_date` — `date`, `NOT NULL`.
- `current_attempt_id` — FK para `pcp_ingestion_attempts(id)`,
  `NULL` até a primeira tentativa; ver §10 (FK circular).
- `status` — enum agregado
  (`pending`, `in_progress`, `succeeded`, `failed`).
- `last_terminal_status` — enum de tentativa
  (`succeeded`, `failed_retryable`, `failed_terminal`, `expired`,
  `orphaned`), `NULL` enquanto não houver terminal.
- `first_prepared_at`, `last_activity_at`, `terminal_at` — timestamps.
- `derived_idempotency_key` — `text`, **derivado server-side** de
  `source || sha256`; é apenas metadado secundário, nunca chave
  primária de negócio nem entrada do cliente.
- `created_at`, `updated_at` — padrão do projeto, com trigger de
  `updated_at`.

Constraints e regras:

- `UNIQUE (source, sha256)` — **chave de identidade de conteúdo**.
  Impede duplicar o mesmo conteúdo, independentemente de qualquer
  chave escolhida pelo cliente.
- **Proibido** aceitar `idempotency_key` do cliente como identidade
  primária. Se um valor derivado for exposto, é apenas metadado.
- `reference_date` e `extracted_at` fazem parte do conteúdo lógico
  (`extracted_at` é atributo da tentativa; ver §3.2).
- Reenvio com mesmo `(source, sha256)`: a RPC de `prepare` **não**
  cria nova ingestão; reutiliza a existente (ver §4.1).

### 3.2 `pcp_ingestion_attempts` — identidade de tentativa

Uma linha por tentativa concreta de materializar a ingestão (upload
assinado + commit). Tokens **nunca** são armazenados em texto.

Campos mínimos:

- `id` — PK (uuid).
- `ingestion_id` — FK para `pcp_ingestions(id)`, `NOT NULL`.
- `github_run_id` — `text`, `NOT NULL`. Identidade externa da execução
  do robô F5 no CI.
- `extracted_at` — `timestamptz`, `NOT NULL`. Atributo da tentativa
  (janela de extração da fonte).
- `attempt_number` — `int`, `NOT NULL`, sequencial por
  `ingestion_id`.
- `internal_path` — `text`, `NOT NULL`. Construído server-side
  conforme F0.3-r3.
- `reservation_token_hash` — `bytea`. Hash do `reservation_token`;
  nunca o token em texto.
- `reservation_token_version` — `int`, `NOT NULL`.
- `commit_deadline` — `timestamptz`. Prazo do `commit`.
- `last_upload_token_issued_at` — `timestamptz`.
- `token_may_remain_valid_until` — `timestamptz`. Marca defensiva
  para janelas em que um token já rotacionado ainda pode estar
  ativo no Storage.
- `processing_lease_token_hash` — `bytea`. `NULL` enquanto não
  houver lease ativo.
- `processing_lease_version` — `int`.
- `processing_lease_holder` — identificador opaco do titular
  (ex.: id de worker). Nunca dados sensíveis.
- `processing_lease_expires_at` — `timestamptz`.
- `import_batch_id` — FK para `import_batches(id)`, `NULL` até o
  vínculo (ver §3.3).
- `status` — enum de tentativa (ver §3.4).
- `rows_read`, `rows_inserted`, `rows_ignored`, `rows_errored` —
  contadores finais, preenchidos apenas na finalização.
- `finalization_payload_digest` — `bytea`. Digest canônico do
  payload de finalização, **calculado server-side** pela RPC
  `pcp_finalize`; nunca aceito do chamador como autoridade
  (ver §6).
- `error_code` — `text` (enum de códigos internos neutros).
- `error_message` — `text` neutra; não pode conter SHA, path,
  token, cabeçalhos internos ou PII.
- `started_at`, `finished_at` — timestamps de execução.
- Auditoria de integridade (D2):
  - `integrity_cause` — enum textual restrito
    (`integrity_mismatch`, `unknown`, e valores adicionais fixados
    no rascunho SQL).
  - `integrity_facts` — `jsonb`; ver §8 (whitelist fechada).
  - `integrity_detected_at` — `timestamptz`.
- `created_at`, `updated_at` — padrão, com trigger de `updated_at`.

Unicidade determinística de tentativa:

- `UNIQUE (ingestion_id, github_run_id)` — **identidade
  determinística da tentativa**. Reenvio do mesmo `github_run_id`
  para a mesma ingestão nunca cria duas tentativas.
- `UNIQUE (ingestion_id, attempt_number)` — mantém histórico
  ordenado.

### 3.3 `import_batches` — ajustes mínimos e ator de sistema (§7)

Ajustes estritamente necessários:

- Adicionar `pcp_ingestion_attempt_id` — FK para
  `pcp_ingestion_attempts(id)`, `NULL` para lotes não-PCP.
- `import_by` — mantido. Passa a aceitar o valor especial
  `SYSTEM_PCP_INGEST` (uuid fixo reservado, registrado em tabela
  de atores de sistema) para lotes originados por ingestão
  automática; nenhum `auth.uid()` humano é falsificado.
- `actor_type` — nova coluna `text`, `NOT NULL DEFAULT 'human'`,
  `CHECK (actor_type IN ('human','system'))`.
- Status permitidos em `import_batches` restritos exclusivamente a:
  `running`, `success`, `error`.
  Semânticas `failed_retryable`/`failed_terminal` **não** existem
  em `import_batches`; vivem apenas na tentativa PCP (§3.4).
- Nenhuma outra alteração de colunas existentes.
- RLS existente preservada; adicionar política que restringe
  escrita PCP às RPCs `SECURITY DEFINER` desta F1.

### 3.4 Estados e transições da tentativa

Enum canônico (baseline F0.3-r3, adotado sem renomeação):

- `reserved` — após `prepare`, aguardando upload.
- `uploaded` — upload assinado confirmado.
- `processing` — lease ativo, commit em execução.
- `succeeded` — terminal, sucesso.
- `failed_retryable` — terminal, mas nova tentativa é permitida
  com **novo** `github_run_id`.
- `failed_terminal` — terminal, sem retry automático.
- `expired` — reserva/lease expirou sem conclusão; nova tentativa
  permitida com novo `github_run_id`.
- `orphaned` — reconciliação detectou tentativa cujo estado real
  no Storage/lease diverge do banco; classificação explícita para
  varredura, sem reabertura da tentativa.

Diagrama:

```text
reserved ──► uploaded ──► processing ──► succeeded
    │           │              │
    │           │              ├──► failed_retryable
    │           │              ├──► failed_terminal
    │           │              └──► expired
    │           └──► expired
    └──► expired
    (qualquer não-terminal) ──► orphaned  (via reconciliação)
```

Regras:

- `succeeded`, `failed_retryable`, `failed_terminal`, `expired` e
  `orphaned` são **terminais**.
- **Nenhuma** transição sai de estado terminal. Uma tentativa
  terminal nunca é reaberta.
- `succeeded` do mesmo conteúdo em nova execução deve resolver
  como **duplicate** no `prepare` (§4.1), sem criar nova
  tentativa.
- `failed_terminal` **não** habilita retry automático.
- `failed_retryable` ou `expired` habilitam nova tentativa
  **somente** com `github_run_id` distinto do já registrado.

### 3.5 Estados e transições do agregado

- `pending` — nenhuma tentativa iniciada.
- `in_progress` — existe tentativa corrente não-terminal.
- `succeeded` — última tentativa terminal é `succeeded`.
- `failed` — última tentativa terminal é `failed_terminal`, ou
  `failed_retryable`/`expired` com política de retry esgotada
  (política a fixar no rascunho SQL). `orphaned` não é considerado
  resultado final de negócio; exige reconciliação.

### 3.6 Índices e constraints

- `pcp_ingestions`:
  - `UNIQUE (source, sha256)` — identidade de conteúdo.
  - Índice em `status`, `last_activity_at`.
  - Índice em `reference_date`.
- `pcp_ingestion_attempts`:
  - `UNIQUE (ingestion_id, github_run_id)` — identidade
    determinística de tentativa.
  - `UNIQUE (ingestion_id, attempt_number)`.
  - Índice parcial `UNIQUE (ingestion_id) WHERE status IN
    ('reserved','uploaded','processing')` para impedir múltiplas
    tentativas ativas por ingestão.
  - Índice em `status`, `processing_lease_expires_at`.
  - Índice em `internal_path`.

## 4. RPCs internas

Todas `SECURITY DEFINER`, `LANGUAGE plpgsql`, com `SET search_path =
public, pg_temp` fixo no corpo. Consumidas exclusivamente pela Edge
Function (futura) ou por jobs internos. Não são endpoints externos.

### 4.1 `pcp_prepare(...)`

Entrada (contrato lógico):

- `p_sha256 bytea`
- `p_size_bytes bigint`
- `p_row_count int`
- `p_reference_date date`
- `p_extracted_at timestamptz`
- `p_github_run_id text`
- `p_reservation_token_hash bytea`
- `p_reservation_ttl interval`

`source` é fixado server-side como `'pcp-connect'` (nunca aceito do
chamador).

Saída:

- `ingestion_id`, `attempt_id`, `attempt_number`,
  `reservation_token_version`, `commit_deadline`, `internal_path`,
  `resolution` (`created` | `replayed` | `duplicate`).

Semântica:

1. Localiza `pcp_ingestions` por `(source='pcp-connect', sha256)`.
2. Se não existe: cria a ingestão. Cria a primeira tentativa com
   o `github_run_id` recebido; retorna `resolution='created'`.
3. Se existe e a última tentativa é `succeeded`: retorna
   `resolution='duplicate'` **sem** criar nova tentativa.
4. Se existe uma tentativa **corrente `reserved`** com o **mesmo
   `github_run_id`** — **replay**:
   - reutiliza a mesma tentativa;
   - incrementa `reservation_token_version`;
   - substitui `reservation_token_hash` atomicamente;
   - renova `commit_deadline`;
   - registra `last_upload_token_issued_at = now()`;
   - estende `token_may_remain_valid_until` conforme política de
     rotação;
   - retorna `resolution='replayed'`.
5. Se existe tentativa corrente ativa (`reserved`/`uploaded`/
   `processing`) com `github_run_id` **distinto**: rejeita com
   `attempt_in_progress` (não cria tentativa concorrente).
6. Se a última tentativa é `failed_retryable`/`expired`/`orphaned`
   e `p_github_run_id` é novo: cria nova tentativa
   (`attempt_number + 1`); retorna `resolution='created'`.
7. Se a última tentativa é `failed_terminal`: rejeita com
   `terminal_failure` (sem retry automático).

Nenhum token bruto é aceito ou persistido; apenas o hash é
recebido, e este nunca é retornado.

### 4.2 `pcp_lease_claim`, `pcp_lease_renew`, `pcp_lease_takeover`

**Regra vinculante:** essas RPCs **não** recebem o hash persistido
como credencial. O chamador apresenta o **token bruto/opaco em
memória**; a RPC:

1. Aplica hash criptográfico forte com **separação de domínio**
   (`HMAC-SHA256(key = domain_salt, msg = token_bytes)` ou
   equivalente), onde `domain_salt` é distinto para
   `reservation_token` e `processing_lease_token`.
2. Compara o hash calculado com o `processing_lease_token_hash`
   persistido em **tempo constante** (evita timing side-channel).
3. Nunca retorna, registra ou loga o token bruto.
4. Persiste **apenas** o hash. O hash armazenado **não** funciona
   como bearer token: para aceitá-lo seria necessário que o
   chamador o apresentasse já hasheado, o que a RPC rejeita
   explicitamente (o parâmetro é sempre o token bruto).

Entrada comum:

- `p_attempt_id uuid`
- `p_lease_token bytea` (bruto, em memória)
- `p_lease_ttl interval`
- `p_holder text`

Semânticas específicas:

- `claim`: só sobre `reserved`/`uploaded` sem lease vigente ou
  com lease expirado. Gera nova versão; persiste apenas o hash
  do novo token.
- `renew`: exige que o hash do token apresentado bata com o
  persistido e que a versão/titularidade coincidam.
- `takeover`: só permitido após expiração comprovada
  (`processing_lease_expires_at < now()`); incrementa
  `processing_lease_version`.

Saída: nova versão, nova expiração e `holder`; **nunca** token.

### 4.3 `pcp_finalize(...)` — RPC transacional D1 com digest server-side

Entrada:

- `p_attempt_id uuid`
- `p_processing_lease_token bytea` (bruto, em memória)
- `p_result` — enum terminal (`succeeded`, `failed_retryable`,
  `failed_terminal`, `expired`)
- `p_counters` — record/JSON com `rows_read`, `rows_inserted`,
  `rows_ignored`, `rows_errored`
- `p_integrity` — opcional, `record` com `cause`, `facts jsonb`,
  `detected_at`; obrigatório quando o resultado indica falha de
  integridade

`orphaned` **não** é aceito como resultado de `pcp_finalize`; é
atribuído apenas por RPC de reconciliação separada, fora desta
finalização.

O chamador **não** informa `payload_digest`. A RPC calcula
internamente o **digest canônico** do payload de finalização:

```text
canonical_finalization_payload =
  attempt_id ||
  p_result ||
  canonical_json(p_counters) ||
  canonical_json(p_integrity)   -- {} quando ausente
finalization_payload_digest = SHA-256(canonical_finalization_payload)
```

Comportamento transacional (única transação):

1. `SELECT ... FOR UPDATE` da tentativa por `p_attempt_id`.
2. Se a tentativa **não é terminal**:
   1. Valida lease: hash forte com separação de domínio,
      comparação em tempo constante, versão, titularidade e
      `processing_lease_expires_at > now()`.
   2. Valida `p_result` contra a máquina de estados (§3.4).
   3. Valida `p_counters` (não negativos, coerência mínima).
   4. Se `p_integrity` presente: valida chaves contra a whitelist
      fechada (§8); rejeita chaves ou tipos não autorizados.
   5. Persiste `finalization_payload_digest` calculado
      server-side, identidade do lease
      (`processing_lease_version` e hash vigente),
      `p_result`, contadores.
   6. Atualiza `import_batches` vinculado (status `success` ou
      `error` conforme mapeamento; ver §7).
   7. Atualiza agregado em `pcp_ingestions` (`current_attempt_id`,
      `status`, `last_terminal_status`, `terminal_at`,
      `last_activity_at`).
   8. Se falha de integridade: grava `integrity_cause`,
      `integrity_facts` (após filtro de whitelist) e
      `integrity_detected_at`.
3. Se a tentativa **já é terminal** (replay):
   1. Autentica a identidade da finalização: recomputa o digest
      canônico com os dados apresentados e compara com o
      `finalization_payload_digest` persistido; compara também
      `p_result` e contadores.
   2. Se todos batem: retorna o resultado terminal existente
      **sem mutação**. O replay idêntico **não** falha só porque
      o lease original expirou depois da conclusão — a autoridade
      é o digest persistido, não o lease.
   3. Se algo diverge: retorna `idempotent_conflict`, sem
      mutação e sem reabrir a transação.

Erros de contrato retornados pela RPC (internos):

- `lease_invalid`
- `lease_expired`
- `state_invalid`
- `counters_invalid`
- `integrity_facts_rejected`
- `idempotent_conflict`

Regra:

> **Ou todas as alterações são confirmadas juntas, ou nenhuma é
> persistida.**

### 4.4 Mapeamento para o contrato externo D2

Quando a Edge Function (futura) receber `failed_integrity` (ou o
valor terminal equivalente para violação de integridade) da RPC
`pcp_finalize`, deverá responder ao cliente externo com:

- HTTP `409`.
- `error: "content_integrity_conflict"`.
- Mensagem neutra fixada em D2.
- Nenhum campo expondo SHA, path, token, cabeçalhos internos ou
  detalhes de Storage.

`idempotent_conflict` é interno à RPC e **não** vaza para o contrato
externo; seu tratamento na Edge Function será fixado na fatia
correspondente, fora desta F1.

## 5. Idempotência e concorrência

- Identidade de conteúdo é `(source, sha256)`; qualquer
  `idempotency_key` derivada é apenas metadado.
- Identidade determinística de tentativa é
  `(ingestion_id, github_run_id)`.
- Replay de `prepare` sobre `reserved` com mesmo `github_run_id`
  reutiliza a tentativa, incrementa `reservation_token_version` e
  renova `commit_deadline`, sem criar duplicata.
- Índice parcial `UNIQUE` sobre tentativas ativas impede duas
  tentativas simultâneas por ingestão.
- Todas as RPCs de mutação usam `SELECT ... FOR UPDATE` na linha
  alvo antes de decidir e mutar.
- `pcp_finalize` é a única fonte da verdade para transição
  terminal; a Edge Function pode pré-validar lease, mas a decisão
  vinculante ocorre na RPC.
- Hashes de token: SHA-256 (ou HMAC-SHA256) sobre bytes canônicos
  com **separação de domínio** por tipo de token; tokens brutos
  existem somente em memória durante a chamada; comparação em
  **tempo constante**.

## 6. Finalização idempotente (detalhamento §4.3)

Reafirmações vinculantes:

- `finalization_payload_digest` é **sempre calculado server-side**.
  Qualquer parâmetro de digest recebido do chamador é **ignorado**
  como autoridade.
- Persistem-se: digest canônico server-side, identidade/versão do
  lease que concluiu, resultado terminal, contadores finais.
- Tentativa **não terminal**: exige lease vigente e válido; tudo em
  uma única transação.
- Tentativa **já terminal** (replay): autentica pela recomputação do
  digest; se idêntico, devolve o terminal existente; se divergente,
  retorna `idempotent_conflict`; replay idêntico **não** falha por
  lease original expirado após a conclusão.

## 7. `import_batches` e ator de sistema

Ingestões automáticas não possuem `auth.uid()` humano. A resolução
é documental e vinculante nesta F1:

- **Identidade de sistema controlada:** uuid fixo reservado
  `SYSTEM_PCP_INGEST` (registrado no rascunho SQL em tabela de
  atores de sistema, sem correspondência em `auth.users`).
- **Autoria/auditoria sem falsificação:** `import_by =
  SYSTEM_PCP_INGEST` e `actor_type = 'system'`; jamais reaproveitar
  o `auth.uid()` de um humano arbitrário.
- **Compatibilidade com `import_by` atual:** coluna preservada em
  tipo; apenas o conjunto de valores possíveis passa a incluir o
  uuid de sistema. Nenhum backfill destrutivo em linhas humanas
  existentes.
- **Vínculo tentativa ↔ lote:** `pcp_ingestion_attempts.import_batch_id`
  e `import_batches.pcp_ingestion_attempt_id` (ambos `NULL`-áveis)
  fecham o vínculo bidirecional.
- **Status permitidos em `import_batches`:** exclusivamente
  `running`, `success`, `error`. Nenhum `failed_retryable`,
  `failed_terminal`, `expired` ou `orphaned` em `import_batches`;
  essa classificação vive **apenas** na tentativa PCP (§3.4).
- **A decisão é da RPC**, não da Edge Function: `pcp_prepare` cria
  o `import_batches (running, actor_type='system', import_by=
  SYSTEM_PCP_INGEST)` vinculado à tentativa; `pcp_finalize`
  transiciona para `success` ou `error` na mesma transação.

## 8. `integrity_facts` — whitelist fechada

`integrity_facts jsonb` **só** aceita as seguintes chaves e tipos:

- `sha_expected_present` — `boolean`.
- `object_exists` — `boolean`.
- `reservation_token_version` — `integer`.
- `processing_lease_version` — `integer`.
- `size_matches` — `boolean`.
- `row_count_matches` — `boolean`.

A RPC `pcp_finalize` valida chave por chave e **rejeita** o payload
com `integrity_facts_rejected` se aparecer:

- qualquer chave fora da whitelist;
- valor com tipo distinto do esperado;
- texto livre arbitrário;
- token, secret, bearer, JWT ou hash de token;
- SHA de conteúdo (esperado ou calculado);
- `internal_path` ou qualquer path de Storage;
- PII (email, documento, telefone, nome, endereço).

Ampliação da whitelist exige nova rodada F1-DOC autorizada.

## 9. RLS e ACL

Fixado nesta F1 (rascunho SQL redigido em rodada posterior de
F1-DOC deverá materializar exatamente estas regras):

- `pcp_ingestions` e `pcp_ingestion_attempts`:
  `ENABLE ROW LEVEL SECURITY`.
- **Nenhuma** policy para `anon`.
- `authenticated` **sem** leitura ou escrita direta nesta versão.
  Nenhuma policy `TO authenticated` para SELECT/INSERT/UPDATE/DELETE.
- Nenhum `INSERT/UPDATE/DELETE` direto por qualquer papel não
  `service_role`.
- `REVOKE EXECUTE` das RPCs `pcp_prepare`, `pcp_lease_*` e
  `pcp_finalize` de `PUBLIC`, `anon` e `authenticated`.
- `GRANT EXECUTE` das RPCs **apenas** para `service_role`.
- `search_path` fixo em todas as RPCs
  (`SET search_path = public, pg_temp`).
- `SECURITY DEFINER` com validação interna de todos os parâmetros
  antes de qualquer mutação.
- Leitura administrativa futura (telas internas de operação)
  dependerá de **autorização separada** e de RPCs de leitura
  específicas; **não** é escopo desta F1.

## 10. FK circular e rollback

Existe FK circular entre agregado e tentativa:

- `pcp_ingestions.current_attempt_id →
  pcp_ingestion_attempts.id`
- `pcp_ingestion_attempts.ingestion_id →
  pcp_ingestions.id`

Ordem de criação (F1-EXEC, quando autorizada):

1. `CREATE TABLE pcp_ingestions` sem a coluna
   `current_attempt_id` (ou com a coluna sem FK).
2. `CREATE TABLE pcp_ingestion_attempts` com FK para
   `pcp_ingestions`.
3. `ALTER TABLE pcp_ingestions ADD COLUMN current_attempt_id ...`
   **e** `ADD CONSTRAINT ... FOREIGN KEY (current_attempt_id)
   REFERENCES pcp_ingestion_attempts(id)`.

Ordem de rollback (F1-EXEC, quando autorizada):

1. `ALTER TABLE pcp_ingestions DROP CONSTRAINT` da FK
   `current_attempt_id`.
2. `ALTER TABLE pcp_ingestions DROP COLUMN current_attempt_id`.
3. `ALTER TABLE import_batches DROP CONSTRAINT` da FK
   `pcp_ingestion_attempt_id` e `DROP COLUMN`
   `pcp_ingestion_attempt_id`, `actor_type` (esta última somente
   se introduzida por esta F1; ver §3.3).
4. `DROP` das RPCs criadas.
5. `DROP` dos índices/constraints introduzidos em
   `pcp_ingestion_attempts` e `pcp_ingestions`.
6. `DROP TABLE pcp_ingestion_attempts`.
7. `DROP TABLE pcp_ingestions`.
8. Restaurar GRANTs conforme baseline anterior.

O rollback assume que **nenhuma** ingestão PCP real terá sido
processada em produção antes da autorização de F1-EXEC.

## 11. Plano de testes SQL

Testes serão redigidos junto com o rascunho SQL da F1-DOC, após
autorização, e cobrirão no mínimo:

1. **Prepare — identidade de conteúdo (F0.3-r3)**
   - Duas execuções com mesmo `sha256` e `source` não criam duas
     ingestões (`UNIQUE (source, sha256)` viola).
   - `idempotency_key` de cliente não é aceita como entrada;
     qualquer chave derivada é apenas metadado.
2. **Prepare — replay de `reserved`**
   - Mesmo `(ingestion_id, github_run_id)` reutiliza a tentativa,
     incrementa `reservation_token_version`, substitui o hash,
     renova `commit_deadline` e atualiza
     `last_upload_token_issued_at`/`token_may_remain_valid_until`.
   - Nenhuma tentativa duplicada é criada.
3. **Prepare — nova tentativa após terminal recuperável**
   - `failed_retryable` ou `expired` + novo `github_run_id` criam
     nova tentativa; mesmo `github_run_id` é rejeitado.
   - `succeeded` retorna `duplicate` sem nova tentativa.
   - `failed_terminal` rejeita com `terminal_failure`.
4. **Concorrência de tentativa ativa**
   - Índice parcial `UNIQUE` impede duas tentativas simultâneas
     não-terminais para a mesma ingestão.
5. **Lease**
   - `claim` proibido com lease vigente não expirado.
   - `renew` rejeita token cujo hash calculado (com separação de
     domínio) não bate, ou versão/titularidade divergentes.
   - `takeover` só após expiração; incrementa versão.
   - Nenhuma RPC de lease aceita hash como credencial.
6. **Finalize — feliz**
   - Sucesso persiste contadores, terminal, agregado e batch numa
     única transação; `finalization_payload_digest` é calculado
     server-side.
7. **Finalize — idempotência estrita (D1)**
   - Replay com mesmo `p_result` e `p_counters` retorna terminal
     existente sem mutação, mesmo com lease original já expirado
     após a conclusão.
8. **Finalize — `idempotent_conflict`**
   - Replay com `p_result` ou contadores divergentes retorna
     `idempotent_conflict` e **não** muta.
9. **Finalize — atomicidade**
   - Falha injetada em qualquer passo interno provoca `ROLLBACK`
     completo; nenhum campo terminal persiste.
10. **Finalize — integridade (D2)**
    - Falha de integridade grava `integrity_cause`,
      `integrity_facts` e `integrity_detected_at`.
    - `integrity_facts` só aceita chaves da whitelist (§8);
      qualquer chave/tipo fora da whitelist retorna
      `integrity_facts_rejected` sem mutação.
11. **Segredo de tokens**
    - Nenhuma coluna de qualquer tabela desta F1 contém o token
      em texto após `prepare`, `claim`, `renew`, `takeover` ou
      `finalize`.
    - Reutilização do hash persistido como parâmetro das RPCs de
      lease é rejeitada.
12. **Import batches — ator de sistema**
    - Lotes criados pela ingestão automática têm `actor_type =
      'system'` e `import_by = SYSTEM_PCP_INGEST`; nunca um uuid
      de `auth.users`.
    - Status transiciona apenas entre `running`, `success` e
      `error`.
13. **RLS/GRANT**
    - `anon` e `authenticated` sem privilégio de leitura ou
      escrita direta.
    - `EXECUTE` das RPCs revogado de `PUBLIC`/`anon`/
      `authenticated` e concedido apenas a `service_role`.
    - `search_path` fixado em todas as RPCs.

## 12. Governança simplificada

A F1 permanece com dois blocos:

### F1-DOC (esta rodada e seus anexos futuros)

- Plano final (este documento, r2).
- Descrição do schema.
- Contratos das RPCs.
- Proposta SQL em rascunho (a ser produzida em rodada posterior,
  ainda dentro de F1-DOC, mediante autorização explícita).
- Plano de testes SQL.
- Rollback documental (incluindo FK circular).
- **Nada aplicado.**

### F1-EXEC

- Aplicação real das migrations desta F1.
- Execução dos testes SQL.
- Somente após **nova autorização explícita**.

## 13. Restrições reafirmadas

- Nenhum SQL executado.
- Nenhuma migration criada nem aplicada.
- Nenhum código de produção alterado.
- Nenhum arquivo em `supabase/functions/**` criado ou alterado.
- Nenhum endpoint externo definido além dos já previstos
  (`POST /prepare`, `POST /commit`), e nenhuma implementação
  autorizada.
- Nenhum workflow habilitado; nenhum scanner entregue.
- F0.2 **não** reexecutada.
- F1-EXEC **não** iniciada e **não** autorizada.

## 14. Rastreabilidade

- Origem: correção documental final F1-r2, sob decisões D1/D2/D3
  da baseline r1 (imutável).
- Substitui integralmente `F1-technical-plan-r1-final.md`.
- Não existem versões intermediárias entre r1 e r2.
- Alinhamento com F0.3-r3: identidade primária de conteúdo por
  `(source, sha256)`; identidade determinística de tentativa por
  `(ingestion_id, github_run_id)`.
- Deve ser referenciada por: rascunho SQL F1-DOC (quando
  autorizado), testes SQL F1, plano de rollback F1 e qualquer
  revisão futura relacionada.
