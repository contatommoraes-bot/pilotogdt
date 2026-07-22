# F0.3 — Revisão arquitetural: dois projetos com upload assinado (B2)

**Status:** somente planejamento. Nenhuma implementação autorizada. F1
continua bloqueada. Nenhum SQL, bucket, secret ou robô foi alterado. F0.2
(prova real de deploy) e F1 permanecem não iniciadas.

## 1. Contexto e motivo da revisão

O cenário confirmado permanece: dois projetos Supabase distintos.

- **PROJ-EXT** (`iaftmervxvhykkgclrff`) — hoje detém o bucket `relatorios`
  público onde o robô GitHub publica `dados_pcp.xlsx` e derivados.
  Consumidores legados existem fora do escopo do GDT.
- **PROJ-GDT** (`fipyeknmajdkihuowrpk`) — projeto do app GDT, onde vivem
  `raw_attendances`, `import_batches`, as RPCs de importação e onde a Edge
  Function `ingest-pcp` será implantada em F3.

A revisão anterior (F0.2) recomendou a **Alternativa B — dupla publicação
temporária**, na qual o robô receberia uma **segunda credencial** do
PROJ-GDT (idealmente escopada a Storage) para efetuar o segundo upload.

Essa parte específica foi **rejeitada**. Motivo:

- Não é seguro assumir que existe, na modalidade de chaves Supabase
  disponível ao operador, uma credencial nativamente restrita ao bucket
  `relatorios` do PROJ-GDT com verbo apenas `INSERT`. As chaves
  privilegiadas disponíveis (`service_role`, `sb_secret_*`) fazem bypass
  de RLS e concedem acesso amplo ao projeto.
- Colocar tal credencial como secret do repositório do robô eleva a
  superfície de ataque do PROJ-GDT ao nível de comprometimento do
  GitHub — inaceitável para o projeto que hospeda o app GDT.

O conceito de **dupla publicação** permanece aprovado. O que muda é o
**protocolo de escrita no PROJ-GDT**: o robô deixa de possuir credencial
permanente do PROJ-GDT e passa a obter um **token efêmero de upload
assinado**, emitido pela própria Edge Function após validação HMAC.

Adiante, essa variante é chamada **B2 — dupla publicação com upload
assinado**.

## 2. Comparação B (original) × B2 (revisada)

| Aspecto | B (rejeitada) | B2 (recomendada) |
|---|---|---|
| Credencial do PROJ-GDT no GitHub | Segunda chave permanente (`service_role`/`sb_secret_*`) escopada só a Storage — não garantida | **Nenhuma.** Apenas `INGEST_HMAC_SECRET` + URL da Edge Function |
| Superfície se GitHub for comprometido | Acesso amplo ao PROJ-GDT (bypass de RLS) | Capacidade de assinar `prepare`/`commit` e obter tokens de upload efêmeros restritos a `pcp/YYYY-MM-DD/…` |
| Quem autoriza cada upload | O detentor da chave | A Edge Function do PROJ-GDT, por chamada, após HMAC + validações |
| Escopo do token de upload | Genérico (bucket/projeto) | **Um objeto específico**, com expiração curta |
| Rotação | Depende do provedor da chave | `INGEST_HMAC_SECRET` rotacionado unilateralmente pelo PROJ-GDT |
| Rollback | Remover segundo upload do robô | Desligar Edge Function ou invalidar HMAC — ambos sem alterar o robô |
| Isolamento entre projetos | Bom (sem credencial cruzada) | Ótimo (sem credencial permanente do PROJ-GDT no GitHub) |
| Consumidores legados do PROJ-EXT | Preservados | Preservados |
| Complexidade do robô | +1 upload | +1 chamada `prepare`, +1 upload assinado, +1 chamada `commit` |
| Complexidade da Edge Function | Média | Alta (dois endpoints, estado de ingestão persistente, emissão de token) |

Conclusão: B2 remove o único ponto que tornava B inaceitável — a
credencial permanente do PROJ-GDT no GitHub — ao custo de uma máquina de
estados de ingestão explícita no PROJ-GDT (que já seria necessária em F1
para lease/claim, portanto o custo é marginal).

## 3. Visão geral do fluxo prepare → upload → commit

```text
GitHub Actions (robô)                Edge Function ingest-pcp (PROJ-GDT)          Storage PROJ-GDT
─────────────────────                ─────────────────────────────────            ─────────────────
[1] gera dados_pcp.xlsx (buffer)
    calcula sha256 uma única vez
[2] upload em PROJ-EXT (legado)
    (comportamento atual, inalterado)
[3] POST /prepare  ───────────────►  valida HMAC + timestamp + tamanho
    body: metadados                  valida shape do path histórico
    (sha256, size, ref_date,         cria linha em pcp_ingestions
     extracted_at, row_count,        estado: 'reserved'
     storage_path, github_run_id)    emite signed upload URL / token
                                     escopo: pcp/YYYY-MM-DD/<nome hist>.xlsx
                                     TTL curto (ex.: 5 min)
                                     ◄─────── { upload_url, token, expires_at, ingestion_id }
[4] PUT upload_url  ───────────────────────────────────────────────────────────►  gravação no path exato
    (mesmo buffer XLSX)                                                            (não expõe outros paths)
[5] POST /commit   ───────────────►  valida HMAC
    body:                            carrega pcp_ingestions por ingestion_id
    (ingestion_id, sha256,           confirma sha/path/run_id da reserva
     size_bytes, github_run_id)      stat/download do objeto no PROJ-GDT
                                     recalcula sha256 sobre bytes baixados
                                     rejeita divergência → 409 hash_mismatch
                                     escreve/atualiza latest.json (opcional)
                                     transição: 'reserved' → 'uploaded' →
                                     claim/lease → 'processing' → 'done'
                                     inicia pipeline de importação
                                     ◄─────── { status, batch_id?, warnings }
```

Nunca há acesso cruzado. A Edge Function só lê o Storage do próprio
PROJ-GDT. O robô nunca detém credencial permanente do PROJ-GDT.

## 4. Autenticação

- **Segredo compartilhado:** `INGEST_HMAC_SECRET` (32 bytes aleatórios,
  gerado no PROJ-GDT, guardado como secret do repositório do robô e como
  variável de ambiente da Edge Function). Rotacionável unilateralmente
  pelo PROJ-GDT.
- **Cabeçalhos obrigatórios em `/prepare` e `/commit`:**
  - `x-ingest-timestamp` — inteiro Unix em segundos, UTC.
  - `x-ingest-signature` — `hex(HMAC-SHA256(secret, timestamp + "." + rawBody))`.
- **Janela anti-replay:** timestamp deve estar dentro de ±300 s do relógio
  do servidor; timestamps fora da janela → `401`.
- **Nonce/idempotência lógica:** `github_run_id` + `sha256` compõem chave
  de idempotência para `prepare`. Reenvio idêntico dentro da mesma janela
  retorna a mesma reserva; reenvio com metadados diferentes → `409`.
- **Comparação de assinatura:** constante-tempo (`crypto.timingSafeEqual`).
- **Sem JWT do usuário.** A Edge Function será deployada com
  `verify_jwt = false` no `supabase/config.toml`. A autenticação real vem
  do HMAC — desligar JWT **não** significa endpoint aberto.
- **Restrições de método/tamanho:** `POST` apenas; `Content-Type:
  application/json`; corpo ≤ 8 KB em `/prepare` e `/commit` (o XLSX vai
  pelo signed upload, não pelo body). Payloads maiores → `413`.

O signed upload URL emitido em `/prepare` é gerado pela Edge Function via
`storage.from('relatorios').createSignedUploadUrl(path)` (chamada
`service_role` do PROJ-GDT confinada ao runtime da Edge Function, jamais
exposta ao GitHub). O token retornado é válido por tempo curto e por
**um caminho exato**, não por bucket.

## 5. Estados de ingestão

Tabela `pcp_ingestions` (modelagem definitiva vai para F1; aqui apenas os
estados necessários ao protocolo):

| Estado | Como se entra | Como se sai |
|---|---|---|
| `reserved` | `/prepare` validado, signed URL emitida | `uploaded` após `/commit` OK; `expired` se TTL esgotar sem `/commit`; `orphaned` se objeto existe mas `/commit` nunca chega |
| `uploaded_uncommitted` | Detectado por auditoria: objeto presente no path reservado mas sem `/commit` recebido | Fluxo humano decide: promover a `uploaded` (novo `/commit` com mesmo SHA) ou marcar `orphaned` |
| `uploaded` | `/commit` OK: SHA/tamanho conferidos | `processing` após lease adquirido |
| `processing` | Lease/claim adquirido pelo pipeline | `done`, `failed` ou `expired_lease` |
| `done` | Pipeline concluído com sucesso | terminal |
| `failed` | Pipeline falhou irrecuperavelmente | terminal; auditável |
| `orphaned` | Objeto existe sem reserva vinculada consistente | terminal; sujeito a limpeza controlada |
| `expired` | TTL da reserva expirou sem upload | terminal |

**Regra crítica:** falhas em qualquer etapa **não** disparam remoção
automática de objetos. Objetos ficam em `uploaded_uncommitted` /
`orphaned` até decisão manual de retenção. Isso preserva evidência
forense e evita rollback destrutivo automático.

## 6. Expiração e concorrência

- **TTL do signed upload URL:** curto (padrão sugerido 5 min; máximo
  10 min). Alinhar ao limite do Storage do Supabase e documentar em F1.
- **TTL da reserva `reserved`:** igual ao TTL do signed URL; após esse
  prazo, a linha transita para `expired` por job leve (ou lazy, na
  próxima chamada `/prepare` para a mesma chave lógica).
- **Concorrência entre execuções do robô:**
  - Chave de idempotência (`github_run_id` + `sha256`) impede que duas
    execuções concorrentes gerem duas reservas para o mesmo artefato.
  - Chave semântica (`reference_date` + `storage_path`) evita colisão
    silenciosa entre execuções para a mesma data. Duas reservas ativas
    para a mesma `reference_date` só são permitidas se o SHA divergir
    (nova versão legítima do relatório) e o path final também divergir
    (nome histórico com timestamp + `hash12` já garante unicidade).
- **Concorrência de ingestão (lease/claim):** herda o desenho já
  planejado em F1 (claim atômico + lease renovável). Não há advisory
  lock de longa duração.

## 7. Falhas — comportamento explícito

| Cenário | Ação da Edge Function | Ação do robô | Estado final |
|---|---|---|---|
| HMAC inválido em `/prepare` | `401`; nada persiste | aborta; alerta | — |
| `/prepare` OK, upload falha no PUT | — (sem `/commit`) | pode tentar novo `/prepare` na próxima execução | `reserved` → `expired` |
| Upload OK, `/commit` nunca chega | detecta como `uploaded_uncommitted` na auditoria | idem | `uploaded_uncommitted` |
| `/commit` chega, SHA diverge do baixado | `409 hash_mismatch`; reserva marcada `failed` | não retenta o mesmo artefato | `failed` |
| `/commit` chega, `github_run_id`/`storage_path`/`sha256` divergem da reserva | `409 reservation_mismatch` | aborta | `failed` |
| PROJ-EXT falha, PROJ-GDT ainda não foi acionado | robô aborta antes de `/prepare` | — | — |
| PROJ-EXT ok, `/prepare` falha por infra | robô aborta; alerta | — | — |
| Pipeline falha após `processing` | transiciona para `failed`; preserva batch parcial marcado como erro | — | `failed` |

O gatilho de ingestão continua sendo o **sucesso em PROJ-GDT**
(especificamente, o `/commit` bem-sucedido). PROJ-EXT nunca dispara nada
no PROJ-GDT.

## 8. Caminho dos arquivos no PROJ-GDT

- **Objeto histórico (mantido):**
  `pcp/YYYY-MM-DD/YYYY-MM-DDTHH-mm-ss-<hash12>.xlsx`
  Mesmo formato adotado pelo robô hoje no PROJ-EXT. Imutável por
  convenção; unicidade dada por timestamp + `hash12` (primeiros 12 hex do
  SHA-256).
- **NÃO usar** `pcp/YYYY-MM-DD/dados_pcp.xlsx` como objeto histórico.
  Caminho mutável introduz ambiguidade e conflita com evidência forense.
- **`latest.json`:** opcional, **escrito pela própria Edge Function**
  após `/commit` validado, no PROJ-GDT, apontando para o objeto
  histórico canônico do dia. Como não há consumidor legado no PROJ-GDT
  para esse arquivo, F1 decidirá se ele é sequer criado. Padrão
  preliminar: **não criar** até que exista consumidor comprovado no
  PROJ-GDT, para evitar caminho mutável desnecessário.
- **Sem `getPublicUrl` / `createSignedUrl` de leitura** para o cliente do
  GDT. Toda leitura é interna à Edge Function via `service_role` do
  PROJ-GDT.

## 9. Sequência corrigida de fases

Substitui a sequência anterior.

- **F0** — mapeamento estático, rascunhos, equivalência Node×Deno com
  fixture sintética. **Concluída** como “compatível com ajustes”.
- **F0.1** — equivalência do parser novo contra o importador manual
  atual (`import.tsx`), com fixture real sanitizada. **Pendente.**
- **F0.2** — prova real de deploy: imports reais no mesmo grafo Deno;
  POC local do fluxo `prepare` → signed upload → `commit`; bundle e
  deploy via Supabase CLI local; medição do tamanho real do bundle
  (não confiar em `deno info`/`deno check` — o valor F0 de ~13,4 MB
  precisa ser confirmado como bundle deployável dentro do limite
  aplicável do Supabase Edge). **Não autorizada agora.**
- **F1** — modelagem SQL de `pcp_ingestions` (reserva, estados,
  índices de idempotência), `attempt`, `claim`/`lease`. Sem uploads,
  sem Edge Function ainda.
- **F2** — funções privadas de batch (SECURITY DEFINER) e wrappers
  `user_*` / `system_*` reaproveitando a lógica de `import_batches`.
- **F3** — bucket privado no PROJ-GDT e deploy da Edge Function
  `ingest-pcp` em ambiente de teste, com `[functions.ingest-pcp]
  verify_jwt = false` explícito em `supabase/config.toml`.
- **F4** — teste manual completo do fluxo assinado (curl / script)
  contra o ambiente de teste, sem alterar o robô.
- **F5** — alteração do robô para adotar `prepare` → signed upload →
  `commit`, preservando integralmente a publicação atual em PROJ-EXT.
- **F6** — execução controlada em produção, com feature flag e janela
  de observação.
- **F7** — inventário e endurecimento do bucket antigo em PROJ-EXT
  (hoje público): não interromper consumidores legítimos; documentar,
  restringir progressivamente, planejar migração deles quando aplicável.
- **F8** — observabilidade, runbook, alertas e critérios para eventual
  encerramento da dupla publicação.

## 10. Riscos

- **Bundle real acima do limite.** Mitigação: F0.2 mede bundle real via
  CLI; se exceder, avaliar `xlsx` alternativo mais enxuto ou parsing
  parcial.
- **Divergência entre PROJ-EXT e PROJ-GDT (mesmo `reference_date`, SHAs
  distintos).** Detectada por auditoria periódica (§11); não bloqueia
  ingestão porque a Edge Function só olha PROJ-GDT.
- **Vazamento do `INGEST_HMAC_SECRET`.** Impacto: capacidade de assinar
  chamadas até rotação. Mitigação: rotação unilateral pelo PROJ-GDT;
  Edge Function suporta transição com dois segredos válidos
  simultaneamente por curto período (a definir em F3).
- **Signed upload URL interceptada.** Restrita a um único path e TTL
  curto; sem leitura ou listagem; ao rejeitar reupload divergente por
  `hash_mismatch`, um atacante não consegue substituir conteúdo válido
  sem também assinar um `/commit` compatível.
- **Falha silenciosa do PROJ-GDT com PROJ-EXT saudável.** Detectada por
  ausência de novas linhas `done` em `pcp_ingestions` — objeto de
  monitoramento em F8.
- **Objeto órfão em PROJ-GDT.** Preservado como `uploaded_uncommitted`
  até revisão humana; nunca apagado automaticamente pelo fluxo quente.

## 11. Verificação de integridade — regra correta

- `HEAD` / `stat` do Storage confirma **existência e tamanho**. Não
  confirma SHA-256. Documentos anteriores que sugerirem o contrário
  devem ser ignorados.
- A única comparação criptográfica válida é: **baixar** o objeto no
  PROJ-GDT dentro da Edge Function, **recalcular** o SHA-256 sobre os
  bytes recebidos e comparar com o SHA informado no `/commit` (que é o
  mesmo enviado no `/prepare`, que é o mesmo calculado uma única vez
  pelo robô sobre o buffer original).
- Comparação entre os dois projetos (PROJ-EXT × PROJ-GDT) só pode ser
  afirmada por auditoria que baixe os dois objetos e recalcule SHA em
  ambos. Essa auditoria é opcional, manual, fora do caminho quente, e
  não bloqueia F1.

## 12. Rollback

Três níveis, independentes, não destrutivos:

1. **Invalidar `INGEST_HMAC_SECRET`** no PROJ-GDT. Toda chamada do robô
   passa a falhar em `/prepare`. PROJ-EXT segue como hoje. Reversível
   restaurando/rotacionando o segredo.
2. **Desligar a Edge Function** `ingest-pcp` no PROJ-GDT. O robô pode
   até assinar corretamente, mas nada é ingerido. PROJ-EXT segue como
   hoje. Reversível reativando a função.
3. **Reverter o robô** (fatia da F5) para publicar apenas em PROJ-EXT.
   Volta ao estado pré-F5 sem tocar em PROJ-EXT.

Nenhum rollback exige credencial nova, migração de dados, ou alteração
do PROJ-EXT.

## 13. Decisão recomendada

Adotar **B2 — dupla publicação com upload assinado (prepare/commit +
signed upload URL)**. Ela mantém as garantias da B (aditiva, isolamento
entre projetos, preservação dos consumidores do PROJ-EXT, rollback
trivial) e elimina o único ponto rejeitado — a presença de credencial
permanente do PROJ-GDT no GitHub.

## 14. O que este documento **não** faz

- Não cria bucket em nenhum projeto.
- Não aplica SQL em nenhum projeto.
- Não altera secrets em nenhum projeto.
- Não altera o robô.
- Não inicia F0.2 nem F1.
- Não faz deploy da Edge Function.
- Não lê nem exibe o valor de nenhuma credencial.

## 15. Encerramento

**Recomendação:** B2.

**F0.1** (equivalência com o importador manual) **continua pendente**.

**F0.2** (prova real de deploy e POC do fluxo assinado) **não
autorizada.** Aguardando autorização explícita.

**F1 continua não autorizada.** Depende de F0.1 e F0.2.

**Nenhuma fase posterior iniciada.**
