# F1 — Plano Técnico Final (documental, r1)

Status: **PLANO FINAL PARA REVISÃO — SOMENTE DOCUMENTAL**  
Autorização de execução: **NÃO CONCEDIDA**  
Pré-requisitos vinculantes: `F0-4-pre-f1-architectural-decisions-r1.md`
(decisões D1, D2, D3 em sua revisão r1).

Substitui integralmente `F1-technical-plan-r0-draft.md`. Esta revisão
r1 recoloca a F1 no escopo estrito de **banco de dados** e adota
governança simplificada em dois blocos: **F1-DOC** (este plano e seus
anexos, ainda não aplicados) e **F1-EXEC** (aplicação e testes,
somente após nova autorização explícita).

Nenhum SQL, migration, código de produção, Edge Function, endpoint,
workflow, scanner, bucket, secret, integração de robô ou deploy é
autorizado por este documento.

---

## 1. Objetivo da F1

Especificar, em ambiente do projeto GDT, o **modelo de dados** e as
**RPCs internas** necessários para sustentar o pipeline PCP
`/prepare → upload assinado → /commit`, incorporando as decisões
arquiteturais D1–D3 (r1), e deixá-lo pronto para autorização
posterior de aplicação e testes (F1-EXEC).

### Dentro do escopo desta F1

- Modelo de `pcp_ingestions`.
- Modelo de `pcp_ingestion_attempts`.
- Ajustes mínimos em `import_batches`.
- Estados e transições da tentativa e do agregado.
- Índices e constraints (incluindo unicidade e parciais).
- Persistência apenas de hashes: `reservation_token_hash`,
  `processing_lease_token_hash` (ou representação segura equivalente).
- RPCs internas necessárias para as fases de `prepare`, `lease` e
  finalização.
- RPC transacional de finalização (D1).
- RLS, `GRANT`s e revogações.
- Contratos de entrada e saída das RPCs.
- Idempotência e concorrência.
- Plano de testes SQL.
- Rollback documental.
- SQL em **rascunho** somente após autorização posterior.

### Fora do escopo desta F1

- Edge Function (`ingest-pcp` ou equivalente).
- Arquivos em `supabase/functions/**`.
- Endpoints externos `/lease/*` (claim/renew/takeover/finalize são
  mecanismos **internos** da Edge Function e das RPCs; **não** são
  API pública consumida pelo robô).
- Workflow GitHub e sua reexecução.
- Scanner executável (`.github/scripts/scan-artifact-secrets.sh`).
- Bucket de Storage e políticas de Storage.
- Secrets e sua gestão.
- Integração do robô F5.
- Alterações em PROJ-EXT.
- Qualquer deploy.
- Teste ponta a ponta PROJ-EXT → PROJ-GDT.
- Tabelas operacionais de destino além das referências mínimas já
  existentes (não haverá criação/alteração de tabelas de negócio
  agregadas nesta F1).

### Contrato externo (referência de contexto, não entregável F1)

Somente estes endpoints serão externos no futuro, quando a Edge
Function for autorizada em fatia posterior:

- `POST /prepare`
- `POST /commit`

`claim`, `renew`, `takeover` e `finalize` do processing lease são
mecanismos **internos** e ficam encapsulados nas RPCs desta F1 e na
Edge Function futura.

## 2. Baseline consumida

- `F0-1-parser-equivalence-real-fixture.md` — equivalência do parser.
- `F0-2-local-signed-upload-poc.md` — fluxo B2 comprovado local
  (classificação: COMPATÍVEL COM AJUSTES).
- `F0-3-two-projects-signed-upload-architecture-r3.md` — arquitetura
  de dois projetos, contratos externos e formato de `internal_path`.
- `F0-4-pre-f1-architectural-decisions-r1.md` — decisões D1, D2, D3
  (revisão r1, vinculantes).

## 3. Modelo de dados

Descrição documental. Nenhum SQL é entregue nesta rodada; o SQL em
**rascunho** só será produzido após autorização posterior dentro da
própria F1-DOC.

### 3.1 `pcp_ingestions` (agregado)

Representa uma ingestão lógica (uma "unidade PCP" identificada por
idempotência de negócio). Uma ingestão pode ter múltiplas tentativas.

Campos mínimos (nomes indicativos):

- `id` — PK.
- `idempotency_key` — `text`, `NOT NULL`, `UNIQUE`. Origem: cliente
  (robô F5). Escopo global.
- `reference_date` — `date`, `NOT NULL`.
- `extracted_at` — `timestamptz`, `NOT NULL`.
- `current_attempt_id` — FK para `pcp_ingestion_attempts(id)`,
  `NULL` até a primeira tentativa.
- `status` — enum agregado
  (`pending`, `in_progress`, `succeeded`, `failed`).
- `last_terminal_status` — enum de tentativa
  (`succeeded`, `failed_*`), `NULL` enquanto não houver terminal.
- `first_prepared_at`, `last_activity_at`, `terminal_at` — timestamps.
- `created_at`, `updated_at` — padrão do projeto, com trigger de
  `updated_at`.

Regras:

- `idempotency_key` é a chave de reentrada de negócio. Reenvio de
  `prepare` com a mesma chave não cria nova ingestão.
- Transições agregadas são derivadas do estado da tentativa corrente
  e da última terminal.

### 3.2 `pcp_ingestion_attempts` (tentativa)

Representa uma tentativa de materializar a ingestão (um upload +
commit). Tokens **nunca** são armazenados em texto.

Campos mínimos:

- `id` — PK.
- `ingestion_id` — FK para `pcp_ingestions(id)`, `NOT NULL`.
- `attempt_number` — `int`, `NOT NULL`, sequencial por `ingestion_id`.
- `status` — enum de tentativa:
  - `prepared`
  - `uploading`
  - `committing`
  - `succeeded`
  - `failed_integrity`
  - `failed_lease_lost`
  - `failed_internal`
  - `failed_expired`
- `reservation_token_hash` — `bytea` ou `text` (hex/base64) do hash
  do `reservation_token`. Nunca o token em texto.
- `reservation_token_version` — `int`, `NOT NULL`.
- `reservation_expires_at` — `timestamptz`.
- `processing_lease_token_hash` — hash do lease vigente. `NULL`
  enquanto não houver lease ativo.
- `processing_lease_version` — `int`.
- `processing_lease_holder` — identificador opaco do titular do lease
  (ex.: id de worker); nunca dados sensíveis.
- `processing_lease_expires_at` — `timestamptz`.
- `internal_path` — `text`, `NOT NULL` a partir de `prepared`.
  Construído server-side conforme baseline F0.3-r3.
- `content_sha256_expected` — `bytea` ou `text`. Comparado com o
  cálculo do upload; nunca exposto ao cliente.
- `content_size_expected` — `bigint`.
- `rows_read`, `rows_inserted`, `rows_ignored`, `rows_errored` —
  contadores finais, preenchidos apenas na finalização.
- `finalization_payload_digest` — `bytea` do digest canônico do
  payload de finalização; usado para idempotência estrita (D1).
- Auditoria de integridade (D2):
  - `integrity_cause` — enum textual restrito
    (`integrity_mismatch`, `unknown`, e valores adicionais fixados
    no rascunho SQL; nunca `object_path_conflict`/`sha_mismatch`
    sem evidência determinística).
  - `integrity_facts` — `jsonb`; apenas fatos determinísticos.
    **Proibido** conter tokens, hashes de conteúdo ou paths
    internos.
  - `integrity_detected_at` — `timestamptz`.
- `terminal_at` — `timestamptz`.
- `created_at`, `updated_at` — padrão, com trigger de `updated_at`.

Regras:

- `reservation_token` e `processing_lease_token` **nunca** persistem
  em texto; apenas seus hashes.
- Auditoria D2 vive nestas colunas; **não** haverá tabela
  `pcp_integrity_audit` nesta versão.

### 3.3 `import_batches` (ajustes mínimos)

Ajustes estritamente necessários para vincular o lote à tentativa
PCP, sem redesenhar a tabela:

- Adicionar `pcp_ingestion_attempt_id` — FK para
  `pcp_ingestion_attempts(id)`, `NULL` para lotes não-PCP.
- Nenhuma outra alteração de colunas existentes.
- Grants e RLS existentes preservados, com política adicional
  restringindo escrita PCP às RPCs SECURITY DEFINER da F1.

### 3.4 Estados e transições da tentativa

```text
prepared ──► uploading ──► committing ──► succeeded
    │            │              │
    │            │              ├──► failed_integrity   (D2)
    │            │              ├──► failed_internal
    │            │              └──► failed_lease_lost
    │            └──► failed_lease_lost
    │            └──► failed_expired
    └──► failed_expired
```

- `succeeded` e `failed_*` são terminais.
- Nenhuma transição sai de estado terminal.
- Reingresso após terminal cria **nova** tentativa (novo
  `attempt_number`), nunca reabre a anterior.

### 3.5 Estados e transições do agregado

- `pending` — nenhuma tentativa iniciada além de `prepared` inicial.
- `in_progress` — existe tentativa corrente não-terminal.
- `succeeded` — última tentativa terminal é `succeeded`.
- `failed` — última tentativa terminal é `failed_*` **e** política
  de retry esgotada (política definida no rascunho SQL).

### 3.6 Índices e constraints

- `pcp_ingestions`:
  - `UNIQUE (idempotency_key)`.
  - Índice em `status`, `last_activity_at`.
- `pcp_ingestion_attempts`:
  - `UNIQUE (ingestion_id, attempt_number)`.
  - Índice parcial `UNIQUE (ingestion_id) WHERE status IN
    ('prepared','uploading','committing')` para impedir múltiplas
    tentativas ativas por ingestão.
  - Índice em `status`, `processing_lease_expires_at`.
  - Índice em `internal_path`.

### 3.7 RLS, GRANTs e revogações

- Ambas as tabelas: `ENABLE ROW LEVEL SECURITY`.
- **Nenhuma** política permissiva a `anon`.
- `authenticated`: sem acesso direto de escrita; leitura restrita
  ao mínimo necessário para telas administrativas internas
  (política a fixar no rascunho SQL).
- `service_role`: `GRANT ALL` para operação das RPCs e manutenção.
- Toda mutação PCP passa por RPCs `SECURITY DEFINER` desta F1;
  privilégios diretos de `INSERT/UPDATE/DELETE` a papéis não-service
  são **revogados** explicitamente após os `GRANT`s de baseline.

## 4. RPCs internas

Todas `SECURITY DEFINER`, `search_path` fixado, `LANGUAGE plpgsql`.
Consumidas exclusivamente pela Edge Function (futura) ou por jobs
internos. Não são endpoints externos.

### 4.1 `pcp_prepare(...)`

Entrada (contrato lógico):

- `p_idempotency_key text`
- `p_reference_date date`
- `p_extracted_at timestamptz`
- `p_content_sha256_expected bytea`
- `p_content_size_expected bigint`
- `p_reservation_token_hash bytea`
- `p_reservation_ttl interval`

Saída:

- `ingestion_id`, `attempt_id`, `attempt_number`,
  `reservation_token_version`, `reservation_expires_at`,
  `internal_path`.

Semântica:

- Reentrada com mesma `idempotency_key` em estado não-terminal
  retorna a tentativa corrente.
- Reentrada após terminal cria nova tentativa.
- Não recebe nem persiste token em texto.

### 4.2 `pcp_lease_claim(...)`, `pcp_lease_renew(...)`, `pcp_lease_takeover(...)`

Entrada comum: `p_attempt_id`, `p_lease_token_hash`,
`p_lease_ttl`, `p_holder`.

Semântica:

- `claim`: só sobre `prepared`/`uploading` sem lease vigente ou com
  lease expirado.
- `renew`: exige hash/versão/titularidade do lease vigente.
- `takeover`: só permitido após expiração comprovada; incrementa
  `processing_lease_version`.
- Saída: nova versão e expiração; nunca o token.

### 4.3 `pcp_finalize(...)` — RPC transacional D1

Entrada:

- `p_attempt_id uuid`
- `p_processing_lease_token bytea` (material bruto **em memória**;
  a RPC calcula o hash e compara com `processing_lease_token_hash`
  persistido)
- `p_result` — enum terminal (`succeeded` ou `failed_*`)
- `p_counters` — record/JSON com `rows_read`, `rows_inserted`,
  `rows_ignored`, `rows_errored`
- `p_payload_digest bytea` — digest canônico do payload de
  finalização (usado quando `p_counters` sozinho não basta)
- `p_integrity` — opcional, `record` com `cause`, `facts jsonb`,
  `detected_at`; obrigatório quando `p_result = failed_integrity`

Comportamento transacional (única transação):

1. `SELECT ... FOR UPDATE` da tentativa por `p_attempt_id`.
2. Valida hash/versão/titularidade/expiração do
   `processing_lease_token` contra o hash persistido.
3. Se a tentativa já é terminal:
   - Se `(attempt_id, lease identity, p_result, p_counters/
     p_payload_digest)` batem com o terminal persistido: retorna
     o resultado terminal existente **sem mutação**.
   - Caso contrário: retorna `idempotent_conflict`.
4. Valida `p_result` contra a máquina de estados.
5. Valida `p_counters` (não negativos, coerência mínima).
6. Atualiza `import_batches` vinculado.
7. Atualiza contadores em `pcp_ingestion_attempts`.
8. Marca `status` terminal e `terminal_at`.
9. Se `p_result = failed_integrity`, grava `integrity_cause`,
   `integrity_facts`, `integrity_detected_at`. **Proibido**
   gravar tokens, hashes de conteúdo ou paths internos em
   `integrity_facts`.
10. Atualiza agregado em `pcp_ingestions`
    (`current_attempt_id`, `status`, `last_terminal_status`,
    `terminal_at`, `last_activity_at`).

Erros de contrato retornados pela RPC (internos, não são o contrato
externo D2):

- `lease_invalid`
- `lease_expired`
- `state_invalid`
- `counters_invalid`
- `idempotent_conflict`

Regra:

> **Ou todas as alterações são confirmadas juntas, ou nenhuma é
> persistida.**

### 4.4 Mapeamento para o contrato externo D2

Quando a Edge Function (futura) receber `failed_integrity` da RPC
`pcp_finalize`, deverá responder ao cliente externo com:

- HTTP `409`.
- `error: "content_integrity_conflict"`.
- Mensagem neutra fixada em D2.
- Nenhum campo expondo SHA, path, token ou detalhes de Storage.

`idempotent_conflict` é interno à RPC e **não** vaza para o contrato
externo; seu tratamento na Edge Function será fixado na fatia
correspondente, fora desta F1.

## 5. Idempotência e concorrência

- Reentrada de `prepare` com mesma `idempotency_key` em estado
  não-terminal: retorna tentativa corrente, sem criar nova linha.
- Reentrada de `prepare` após terminal: cria nova tentativa
  (`attempt_number + 1`), preservando o histórico.
- Índice parcial `UNIQUE` sobre tentativas ativas impede corrida de
  duas tentativas simultâneas para a mesma ingestão.
- Todas as RPCs de mutação usam `SELECT ... FOR UPDATE` na linha
  alvo antes de decidir e mutar.
- `pcp_finalize` é a única fonte da verdade para transição terminal;
  a Edge Function pode pré-validar lease, mas a decisão vinculante
  ocorre dentro da RPC.
- Hashes de token usam função criptográfica forte (SHA-256 sobre
  bytes canônicos + salt/domínio); tokens brutos existem somente em
  memória durante a chamada.

## 6. Plano de testes SQL

Testes serão redigidos junto com o rascunho SQL da F1-DOC, após
autorização, e cobrirão no mínimo:

1. **Prepare — idempotência de negócio**
   - Mesma `idempotency_key` em `pending`/`in_progress` não cria
     nova ingestão.
   - Mesma `idempotency_key` após terminal cria nova tentativa.
2. **Concorrência de prepare**
   - Duas execuções simultâneas com a mesma `idempotency_key`
     resultam em exatamente uma ingestão e uma tentativa ativa
     (índice parcial `UNIQUE`).
3. **Lease**
   - `claim` proibido com lease vigente não expirado.
   - `renew` rejeita hash/versão/titularidade divergentes.
   - `takeover` só após expiração; incrementa versão.
4. **Finalize — feliz**
   - Sucesso persiste contadores, terminal, agregado e batch numa
     única transação.
5. **Finalize — idempotência estrita (D1)**
   - Repetição com mesmo `attempt_id` + lease identity + resultado
     + contadores/digest retorna terminal existente sem mutação.
6. **Finalize — idempotent_conflict**
   - Repetição com payload divergente retorna
     `idempotent_conflict` e **não** muta.
7. **Finalize — atomicidade**
   - Falha injetada em qualquer passo interno provoca `ROLLBACK`
     completo; nenhum campo terminal persiste.
8. **Finalize — integridade (D2)**
   - `failed_integrity` grava `integrity_cause`, `integrity_facts`
     e `integrity_detected_at`.
   - `integrity_facts` nunca contém token, hash de conteúdo ou
     path interno (asserção sobre chaves permitidas).
9. **Segredo de tokens**
   - Nenhuma coluna de qualquer tabela desta F1 contém o token em
     texto após `prepare`, `claim`, `renew`, `takeover` ou
     `finalize`.
10. **RLS/GRANT**
    - `anon` e `authenticated` sem privilégio de escrita direta;
      chamadas externas a `INSERT/UPDATE/DELETE` são rejeitadas.
    - Todas as mutações válidas ocorrem via RPCs `SECURITY DEFINER`.

## 7. Rollback

Todo o rollback é `DROP`/`ALTER` reverso, aplicável somente à
F1-EXEC (quando autorizada). Documental nesta fatia:

- `DROP` das RPCs criadas.
- `DROP` dos índices e constraints introduzidos.
- `DROP` de `pcp_ingestion_attempts` e `pcp_ingestions` na ordem
  reversa das FKs.
- Em `import_batches`: `DROP` da coluna `pcp_ingestion_attempt_id`
  e das políticas RLS adicionadas por esta F1; nenhum outro campo
  é revertido, pois nada mais foi alterado.
- Revogar/re-conceder GRANTs conforme baseline anterior.

O rollback assume que **nenhuma** ingestão PCP real terá sido
processada em produção antes da autorização de F1-EXEC.

## 8. Governança simplificada

A F1 não é dividida em sete autorizações. Passa a ter dois blocos:

### F1-DOC (esta rodada e seus anexos futuros)

- Plano final (este documento).
- Descrição do schema.
- Contratos das RPCs.
- Proposta SQL em rascunho (a ser produzida em rodada posterior,
  ainda dentro de F1-DOC, mediante autorização explícita).
- Plano de testes SQL.
- Rollback documental.
- **Nada aplicado.**

### F1-EXEC

- Aplicação real das migrations desta F1.
- Execução dos testes SQL.
- Somente após **nova autorização explícita**.

## 9. Restrições reafirmadas

- Nenhum SQL executado.
- Nenhuma migration criada nem aplicada.
- Nenhum código de produção alterado.
- Nenhum arquivo em `supabase/functions/**` criado ou alterado.
- Nenhum endpoint externo definido além dos já previstos
  (`POST /prepare`, `POST /commit`), e nenhuma implementação
  autorizada.
- Nenhum workflow, scanner, bucket, secret ou integração de robô
  tocado.
- F0.2 não reexecutada.
- F1-EXEC **não iniciada e não autorizada**.
