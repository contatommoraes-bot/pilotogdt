# F0 — Correções obrigatórias registradas para F1 em diante

Este documento registra as 10 correções mandatórias identificadas na
autorização da F0. Nenhuma é aplicada em F0 — todas se tornarão
requisitos de aceitação das fatias posteriores.

## A) Manifest `status`

**Correção:** O manifest real publicado pelo robô usa
`status = "success"`. O Plano Técnico v2 mencionava `"ok"` como valor
único aceito. Isso está incorreto.

**Regra para F3:** a Edge Function deve aceitar `status = "success"`.
`"ok"` pode ser aceito como alias, ou rejeitado explicitamente — decidir
em F3.

## B) `pcp_ingestion_attempts` × `ingestion_id`

**Correção:** Tentativas anteriores ao claim (por exemplo
`invalid_signature` e `invalid_path`) **não têm** `ingestion_id`. A
tabela `pcp_ingestion_attempts` não pode exigir `ingestion_id NOT NULL`.

**Regra para F1:**
- **ou** `pcp_ingestion_attempts.ingestion_id` é `NULL`-able, com
  índice parcial de auditoria por `outcome, started_at desc`;
- **ou** essas tentativas ficam **apenas nos logs** da Edge Function
  (sem persistência), e a tabela guarda somente tentativas pós-claim.

Decidir em F1. Recomendação preliminar: `NULL`-able + política de
retenção curta (30 dias) para evitar amplificação de ataques a `/ingest-pcp`.

## C) Renovação de lease

**Correção:** A lease **deve** ter operação de renovação. Perda de
lease **nunca** pode ser ignorada silenciosamente.

**Regra para F1:**
- Introduzir `rpc_renew_pcp_ingestion_lease(_id uuid, _lease_token uuid, _extra_seconds int)`.
- Chamada periodicamente pela Edge Function durante processamento longo
  (parse + pipeline).
- Se retornar `lease_lost`, a Edge Function **aborta** e devolve `failed`
  com mensagem clara. Não continua o pipeline. Não fecha o batch como
  sucesso. Registra `pcp_ingestion_attempts.outcome='failed'` com
  `error_message='lease_lost'`.

## D) Atomicidade `import_batch` ↔ `pcp_ingestions`

**Correção:** Fechamento de `import_batch` e finalização de
`pcp_ingestions` **devem** ser atômicos ou possuir reconciliação formal.

**Regra para F1/F2:**
- Fatorar ambos os fechamentos em uma **única SQL function** SECURITY
  DEFINER que executa `UPDATE import_batches ... ; UPDATE pcp_ingestions
  ... ;` dentro da mesma transação, exigindo `lease_token` correto.
- Caso a transação falhe entre os dois updates, F8 (observabilidade)
  entrega uma **rotina de reconciliação** que compara pares
  `(import_batch_id, ingestion_id)` e evidencia inconsistências para
  operação manual.
- Não confiar em duas chamadas HTTP separadas para consistência.

## E) `SECURITY DEFINER` — regra padrão

**Correção:** Toda função `SECURITY DEFINER` nova deve:

1. `SET search_path = public, pg_temp` (fixo, sem `TO 'public'` implícito).
2. Qualificar schemas explicitamente (`public.tabela`, `pg_catalog.func`).
3. `REVOKE ALL ON FUNCTION ... FROM PUBLIC, anon, authenticated;`
4. `GRANT EXECUTE ON FUNCTION ... TO <role específico>` (por exemplo,
   `service_role` para as RPCs de claim/finalize).
5. Não usar `COALESCE`/`GREATEST`/`LEAST` com prefixo `pg_catalog.` —
   são expressões SQL, não funções (bug hotfix já documentado em
   `docs/migrations/20260721143000_admin_essential_v1_r2_1_hotfix.sql`).

Regra herdada da segurança já validada em `admin-essential-v1`.

## F) Políticas de leitura

**Correção:** As políticas `SELECT` de `pcp_ingestions` e
`pcp_ingestion_attempts` (F1) devem incluir os 4 perfis:
`admin`, `gerencia`, `coordenacao`, `supervisao`.

**Regra para F1:**

```sql
CREATE POLICY pcp_ingestions_select_ops
  ON public.pcp_ingestions
  FOR SELECT
  TO authenticated
  USING (
    public.has_role(auth.uid(), 'admin')
    OR public.has_role(auth.uid(), 'gerencia')
    OR public.has_role(auth.uid(), 'coordenacao')
    OR public.has_role(auth.uid(), 'supervisao')
  );
```

Nenhum `INSERT/UPDATE/DELETE` para `authenticated`. Escrita só via RPCs.

## G) Contrato explícito de `verify_jwt`

**Correção:** O padrão real da plataforma Supabase é
`verify_jwt = true` (docs oficiais Supabase Edge Functions — "JWT
verification"). A Edge Function `ingest-pcp` **deve** declarar
explicitamente `verify_jwt = false` em `supabase/config.toml`,
porque o robô GitHub não possui sessão Supabase Auth; a autenticação é
substituída por HMAC dentro do handler (timestamp + assinatura em tempo
constante), executado **antes** de qualquer leitura de body/Storage/DB.

**Regra para F3:**

```toml
[functions.ingest-pcp]
verify_jwt = false
```

`verify_jwt = false` desliga apenas a checagem prévia de JWT — **não**
torna a função sem autenticação. O handler continua obrigatoriamente
validando `x-ingest-timestamp` e `x-ingest-signature` antes de processar
o corpo. A versão anterior deste item afirmava que "o default do projeto
já é `false`" — retificado: o default é `true`; a declaração explícita
é imprescindível.


## H) Mesmo SHA em `storage_path` diferentes

**Correção:** O mesmo `sha256` pode aparecer em dois `storage_path`
distintos (por exemplo, o robô re-publica o mesmo binário em
`YYYY-MM-DD` diferentes). É necessária regra formal.

**Regra para F1:**
- `UNIQUE (sha256)` continua sendo a chave de idempotência de negócio.
- Uma tentativa com `sha256` já `succeeded` e `storage_path` diferente
  retorna `outcome='duplicate'` com um metadado auxiliar
  `duplicate_reason='same_sha_different_path'`.
- A tentativa é registrada em `pcp_ingestion_attempts` para auditoria,
  mas **não** cria nova linha em `pcp_ingestions` nem reprocessa.
- Retry só é permitido quando o SHA nunca teve sucesso (linha
  `failed` sem sucesso posterior) — nunca sobrescreve `succeeded`.

## I) Contadores desambiguados

**Correção:** Contadores devem distinguir explicitamente:

| Contador | Definição |
|---|---|
| `parsed` | Linhas do XLSX após remover header e linhas vazias. |
| `valid` | Linhas que passam pela validação estrutural do adaptador (têm técnico, endereço, data, cod). |
| `imported` | Linhas efetivamente inseridas em `raw_attendances`. |
| `duplicates` | Linhas com `attendance_hash` já existente (banco ou dentro do batch). |
| `rejected` | Soma de `invalid_cod_discarded + invalid_rows_discarded`. |
| `warnings` | Mensagens não-fatais (por exemplo, UF ausente com fallback). |

**Regra para F1/F2:** `pcp_ingestions` e `import_batches` (novo shape do
`_report` para F2) devem carregar essas 6 métricas separadas. O
`ImportReport` atual será estendido com `parsed` e `valid` (novos) — os
existentes (`imported`, `duplicatesIgnored`, `invalidCodDiscarded`,
`invalidRowsDiscarded`, `warnings`) permanecem retro-compatíveis.

## J) Ordem das fatias finais

**Correção:** A ordem `F5 → F7 → F6` (proposta pelo revisor) é adotada
em vez de `F5 → F6 → F7`.

Racional: o teste final ponta a ponta em produção (F6) deve ocorrer com
o bucket **já privado**, para que qualquer regressão de permissão seja
detectada antes de o robô entrar em regime automático.

Fatias finais passam a ser:

- F5 — alteração mínima do robô para POST assinado.
- F7 — classificar chave do robô e tornar bucket privado.
- F6 — execução controlada ponta a ponta em produção.
- F8 — observabilidade e documentação.

O plano principal (`.lovable/plan.md`) do v2 será revisado com essa
ordem no início de F1.

## Descobertas adicionais registradas pelo F0

Além dos itens A–J, F0 registrou:

**K)** Bucket `relatorios` **não aparece** em `storage.buckets` deste
projeto Supabase. Antes de F1 é necessário confirmar em qual projeto o
robô publica. Ver `F0-edge-security-current-state.md §5`.

**L)** `import_batches` **não possui** hoje forma de expressar
`actor_type='system'`; `imported_by` é `NOT NULL` e ligada a
`auth.uid()`. F1/F2 precisará decidir formalmente entre ampliar o
schema (com CHECK) ou introduzir tabela irmã. Ver
`F0-import-batches-current-state.md §8`.

**M)** `import_batches` não tem grants diretos (nem `authenticated`,
nem `service_role`). Toda mutação passa por RPCs SECURITY DEFINER de
owner `postgres`. Os wrappers `_system` de F2 deverão manter esse padrão
(sem GRANT direto na tabela).
