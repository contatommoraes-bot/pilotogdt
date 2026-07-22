# F1 — Plano Técnico (documental, r0-draft)

Status: **RASCUNHO PARA REVISÃO**  
Autorização de execução: **NÃO CONCEDIDA**  
Pré-requisitos vinculantes: `F0-4-pre-f1-architectural-decisions.md`
(decisões D1, D2, D3).

Este plano é exclusivamente documental. Nenhum SQL, migration, código
de produção, deploy de Edge Function ou execução de workflow é
autorizado por este documento. A execução da F1 depende de aprovação
explícita posterior, fatia a fatia.

---

## 1. Objetivo da F1

Consolidar, em ambiente controlado do projeto GDT, o pipeline PCP
`/prepare → upload assinado → /commit` validado na F0.2, incorporando
as três decisões arquiteturais D1–D3, e deixá-lo pronto para
homologação end-to-end entre o projeto externo (PROJ-EXT, robô F5) e
o projeto GDT (PROJ-GDT).

Fora do escopo da F1:

- Ingestão em produção com dados reais recorrentes (F2+).
- Substituição do robô F5 por integração push contínua.
- Painéis de operação/observabilidade além do mínimo de auditoria.

## 2. Baseline consumida

- `F0-1-parser-equivalence-real-fixture.md` — equivalência do parser.
- `F0-2-local-signed-upload-poc.md` — fluxo B2 comprovado local
  (classificação: COMPATÍVEL COM AJUSTES).
- `F0-3-two-projects-signed-upload-architecture-r3.md` — arquitetura
  de dois projetos, contratos e formato de `internal_path`.
- `F0-4-pre-f1-architectural-decisions.md` — decisões D1, D2, D3
  (esta rodada).

## 3. Fatias propostas (para revisão, não executadas)

### F1.1 — Baseline de schema PCP no PROJ-GDT (documental)

Escopo:

- Descrever, sem SQL, as tabelas necessárias:
  `pcp_ingestions`, `pcp_ingestion_attempts`, `import_batches`
  (extensão), tabelas de destino agregadas.
- Descrever colunas obrigatórias já validadas na F0.2
  (`idempotency_key`, `reference_date`, `extracted_at`,
  `reservation_token`, `reservation_token_version`,
  `processing_lease_*`, contadores, `internal_path`, hashes).
- Descrever máquina de estados de `pcp_ingestion_attempts` e regras
  de agregação em `pcp_ingestions`.

Entrega: documento `F1-1-schema-baseline.md`.  
Execução: **não autorizada** nesta fatia; migrations viriam em F1.2.

### F1.2 — Migrations PCP (proposta, não aplicada)

Escopo:

- Redigir SQL de criação/ajuste das tabelas descritas em F1.1,
  seguindo as regras do projeto (GRANTs explícitos, RLS habilitada,
  políticas por papel, triggers de `updated_at`).
- Redigir a **RPC transacional de finalização** exigida por D1,
  documentando contrato de entrada, contrato de saída, estados
  válidos, ramos de erro, comportamento idempotente, e mapeamento
  de códigos de erro (incluindo `content_integrity_conflict` por
  D2).
- Redigir SQL das políticas de acesso ao Storage (bucket privado,
  path pattern, TTL dos signed URLs).

Entrega: `F1-2-migrations-proposal.md` + arquivos SQL em rascunho
sob `docs/.../drafts/` (não aplicados). Aplicação real só após
aprovação explícita.

### F1.3 — Edge Function `ingest-pcp` (adaptação da harness F0.2)

Escopo:

- Portar a Edge Function da harness F0.2 para a estrutura oficial
  do PROJ-GDT.
- Substituir a finalização inline por chamada única à RPC D1.
- Substituir todos os ramos de erro relacionados a integridade por
  `content_integrity_conflict` conforme D2, removendo qualquer
  vazamento de SHA, path ou token.
- Remover o knob `/debug/inject-fail` antes da entrega F1.
- Manter endpoints já validados: `/prepare`, `/commit`,
  `/lease/claim`, `/lease/renew`, `/lease/takeover`,
  `/lease/finalize`.

Entrega: `F1-3-edge-function-proposal.md` + código sob
`supabase/functions/ingest-pcp/` marcado como **não deploy**.

### F1.4 — Contratos externos (PROJ-EXT ↔ PROJ-GDT)

Escopo:

- Congelar os contratos de request/response de `/prepare`,
  `/commit`, `/lease/*` publicados como API externa consumida pelo
  robô F5.
- Documentar o código neutro `content_integrity_conflict` e a
  ausência de campos sensíveis nas respostas (D2).
- Documentar HMAC, replay window, formato do `internal_path`,
  campos obrigatórios já validados na F0.2-r2.

Entrega: `F1-4-external-contracts.md` (referência normativa para o
robô F5).

### F1.5 — Workflow CI de homologação (fail-closed)

Escopo:

- Redesenhar o workflow de homologação (equivalente CI do que a
  F0.2 fez localmente) aplicando D3:
  - varredura obrigatória de secrets antes de qualquer
    `upload-artifact`;
  - falha dura em qualquer *hit*, sem publicação parcial;
  - cleanup preservado em qualquer ramo (`always()`);
  - lista explícita de padrões (JWT, `sb_*`, `service_role`, URLs
    com credenciais, HMAC, lease tokens).
- Definir política de retenção e escopo dos artifacts permitidos.

Entrega: `F1-5-ci-workflow-proposal.md` + workflow em rascunho
(não habilitado).

### F1.6 — Plano de testes F1

Escopo:

- Testes de contrato para D2 (nenhuma resposta expõe SHA, path ou
  token; erro neutro em todos os caminhos de integridade).
- Testes transacionais para D1 (falha injetada em qualquer passo
  interno da RPC provoca rollback completo; idempotência da
  finalização; rejeição de lease inválido/expirado).
- Testes de concorrência de lease (claim, renew, takeover,
  finalize) reaproveitando o harness F0.2 adaptado.
- Testes de sanitização do workflow (D3): asserção de que a
  presença de um secret sintético no diretório de artifact aborta
  o upload.

Entrega: `F1-6-test-plan.md`.

### F1.7 — Critérios de aceite e classificação final

Escopo:

- Definir critérios objetivos para classificar a F1 como
  APROVADA / COMPATÍVEL COM AJUSTES / REPROVADA.
- Exigir, no mínimo:
  - RPC D1 aprovada em todos os testes transacionais;
  - contrato D2 aprovado sem vazamento em nenhum ramo;
  - workflow D3 aprovado em teste de secret sintético;
  - homologação end-to-end PROJ-EXT → PROJ-GDT com fixture real
    sanitizada da F0.1.

Entrega: `F1-7-acceptance-criteria.md`.

## 4. Ordem de execução proposta (não autorizada)

```
F1.1 → F1.2 → (revisão) → F1.3 → F1.4 → F1.5 → F1.6 → F1.7
```

Cada fatia exige aprovação explícita antes da próxima. F1.2, F1.3 e
F1.5 são as únicas que produzem artefatos executáveis; todas as
demais são documentais.

## 5. Riscos e pontos abertos para a revisão

1. **Contorno de RPC vs. Edge Function**: confirmar se a RPC D1
   deverá também assumir a validação do lease ou se a Edge Function
   pré-valida e a RPC revalida (recomendação: dupla validação, com
   a RPC como fonte da verdade).
2. **Auditoria de integridade** (D2): definir se os fatos
   determinísticos internos irão para uma tabela dedicada
   (`pcp_integrity_audit`) ou para colunas em
   `pcp_ingestion_attempts`.
3. **Política de secrets do workflow** (D3): definir a lista
   canônica de regex/padrões e onde ela vive (arquivo versionado
   sob `docs/` referenciado pelo workflow).
4. **Compatibilidade com o robô F5**: confirmar que o robô já
   consegue tratar o código `content_integrity_conflict` como falha
   terminal do lote (sem retry cego).

## 6. Restrições reafirmadas

- Nenhum SQL executado.
- Nenhuma migration aplicada.
- Nenhum código de produção alterado.
- Nenhum deploy de Edge Function.
- Nenhuma reexecução da F0.2.
- F1 permanece **não iniciada e não autorizada**.
