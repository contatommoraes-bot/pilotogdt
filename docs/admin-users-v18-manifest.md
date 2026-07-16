# admin-users-v18-manifest.md (revisão r3-b.3.1)

Pacote documental v18-r3-b.3.1. **Inerte**. Nenhum arquivo fora de
`docs/` foi modificado. Nenhum SQL foi executado. Nenhuma migration real
foi criada em `supabase/migrations/`. Esta fatia é uma **correção
estrutural mínima** sobre r3-b.3: remove o apêndice `§S3B3` (que ficava
depois do §R bloqueado e portanto nunca seria alcançado), restaura §R
como último bloco executável da migration e elimina a declaração
TypeScript duplicada de `adminUserAccessLinkReissue` (TS2451).
**Não candidata à aprovação final**: `§R` termina com
`RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de
r3-c/r3-d'` como último statement executável.

Arquivos alterados nesta fatia (4): `admin-users-migration-v18.sql`,
`admin-users-server-functions-v18.ts`, `admin-users-v18-manifest.md`,
`admin-users-v18-manifest.sha256`. Demais 15 arquivos idênticos ao
r3-b.3 (byte-a-byte).

## Correções aplicadas em r3-b.3.1

1. **Item 1 (remover §S3B3):** o apêndice `§S3B3` (~288 linhas) foi
   excluído inteiro do `admin-users-migration-v18.sql`. Não sobra nenhum
   DDL, função, trigger ou verificação depois do §R.
2. **Item 17 (ordem final):** a migration termina agora exatamente
   como exigido — corpos completos A/C/R → §Q (OWNER/search_path/ACL)
   → §R (verificações + `RAISE EXCEPTION` de pacote parcial) → linha
   `-- Fim de admin-users-migration-v18.sql (r3-b.3.1)`. Nenhuma
   correção fica depois do bloqueio.
3. **Bloqueio explícito:** o §R encerra com
   `RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão
   de r3-c/r3-d'` como último comando do bloco.
4. **TS2451 resolvido:** removida a primeira declaração (stub curto)
   de `adminUserAccessLinkReissue`. Mantida a implementação integral
   (abre attempt, chama `generateLink`, valida
   `assertAccessLinkOutcomeSafe` e chama
   `attemptCloseAndConfirmParent`). O arquivo compila sem duplicata.

## Itens 2–16 — estado após r3-b.3.1 (escopo r3-b.3.2)

Esta fatia **não** promove nenhum dos corpos “corretivos” do antigo
§S3B3 para dentro dos corpos A/C/R/§Q. Os itens abaixo permanecem
**abertos** no SQL/TS reais e devem ser tratados diretamente sobre os
corpos, sem apêndice, em `r3-b.3.2`:

- **Item 3** — Parâmetros `assign/unassign_technician`: SQL espera
  `_target_profile_id`; alinhar TS in-place, sem tabela declarativa.
- **Item 4** — Contrato de `ambiguous_metadata_flag` deve usar
  literalmente `_invitation_id`, `_auth_user_id`, `_raw_metadata`,
  `_kind` em SQL e TS. O TS atual envia
  `_target_profile_id/_metadata/_reason`; nenhuma matriz de contrato
  deve registrar esses nomes errados como corretos.
- **Item 5** — Retornos padronizados no corpo real das RPCs (invite
  reserve/cancel/renew → `invitation_id`; access-link start/reissue →
  `op_id`, `target_user_id`, `target_email`; reissue → também
  `previous_op_id`; password-reset start → mesmos campos). Sem
  normalização transitória `{id} → {invitation_id}` no TS.
- **Item 6** — Assimetria disable/reactivate nos corpos de A6/A7
  (disable: banco→disabled dentro da RPC, Auth ban depois; reactivate:
  Auth unban primeiro, banco→active só na conclusão confirmada).
- **Item 7** — Conclusão transacional exposta como RPC C pública real,
  substituindo `rpc_admin_user_post_invite_start` no inventário e
  preservando o total de 38 assinaturas.
- **Item 8** — Retry via `attempt_open` reabrindo attempt na mesma
  op-pai quando o último estado for `failed`/`abandoned`, preservando
  `attempt_no` e idempotência; sem coluna `reason`, sem estado
  `timeout`, sem helper órfão.
- **Item 9** — Autoria: `actor_user_id` formal em todas as tabelas de
  operações que exigem autoria; preenchido no início da RPC; sem
  trigger genérico referenciando coluna inexistente. Para
  `admin_internal.invitation_reconcile_ops`, tratar o schema correto.
- **Item 10** — Entrega real do link: provedor com `operation_id` ou
  retirar reenvio automático e `email_sent_at` do MVP. Link/token
  jamais persistidos.
- **Item 11** — Reemissão funcional única, com retorno real da RPC,
  attempt aberto, entrega real, conclusão transacional,
  `previous_op_id` persistido e tratamento de falha/retry.
- **Item 12** — `reconcile_next_page` real (sem placeholder, sem
  `page_size=0`/`items=[]`) com outcomes
  `pending_trigger_confirmed`/`completed_valid`/`auth_not_found`/
  `ambiguous_metadata`/`replay`/`conflict` e mesma chave de página
  em SQL e TS.
- **Item 13** — Substituir `rpc_admin_user_post_invite_start` no
  inventário das 38 pela nova conclusão transacional pública.
- **Item 14** — Retirar incremento de contagem de attempts em A3
  (renovação de `expires_at`); autoridade única em `user_op_attempts`;
  sem guard para coluna `attempts_count` inexistente.
- **Item 15** — Materializar as 38 linhas da matriz de contrato
  (parâmetros, tipos, obrigatoriedade, retorno, classe, op-pai,
  estados, tabelas tocadas), sem “as demais 34 seguem a mesma forma”.
- **Item 16** — Bloco final do §R consultando o catálogo
  (missing/extra/owner/SECURITY DEFINER/search_path/ACL/volatilidade)
  com assinaturas literais correspondentes ao SQL real; a validação
  não pode terminar em `NULL`.

## Bloqueio de execução

Registry, matriz role×action, policies e guards continuam reservados
a r3-c e não são tocados aqui. `§R` do SQL permanece bloqueado.


## Limpeza obrigatória do manifesto (r3-b.3)

Trechos históricos abaixo ficam **revogados** por contradição com o
estado real:

1. Itens 11 (reissue) e 12 (reconciliação) **não** são escopo r3-c. São
   obrigatórios nesta fatia e estão materializados em §S3B3.11/§S3B3.12
   do SQL e em §T7 do TypeScript.
2. Não existe mais "r3-b como próxima fatia". A cadeia atual é
   r3-b.3 → r3-c → r3-d.
3. Afirmações prévias de que "não existe integridade de `parent_op_id`",
   "nenhuma RPC cria attempts" e "o trigger ainda será implementado"
   ficam sem efeito: o trigger `user_op_attempts_parent_guard` e as
   RPCs `attempt_open/attempt_close` foram publicadas em r3-b e fixadas
   em r3-b.2/2.1. O helper transacional
   `attempt_close_and_confirm_parent` (item 6) é adicionado em
   §S3B3.06 desta fatia.

## Correções r3-b.3 aplicadas in-place

| # | Item | Onde |
|---|---|---|
| 3 | Parâmetros TS↔SQL: `assign/unassign_technician` passam a enviar `_target_profile_id`; `ambiguous_metadata_flag` já usava os quatro nomes canônicos. Matriz declarada em §T7 `RPC_CONTRACT_MATRIX`. | `admin-users-server-functions-v18.ts` handlers `adminUserAssignTechnician`/`adminUserUnassignTechnician` + §T7 |
| 4 | Retornos padronizados (`invitation_id`, `target_user_id`, `email`, `previous_op_id`) — probe R3B3-T4. | §T7 tipos; probe R3B3-T4 |
| 5 | disable/reactivate assimétricos com locks e pendência — probe R3B3-T5. Fluxo: `_start` → `attempt_open` → Admin API → `getUserById` → `attempt_close_and_confirm_parent(*_confirm)`. | SQL §F (A6/A7) + §T7 + probe R3B3-T5 |
| 6 | `admin_internal.attempt_close_and_confirm_parent(uuid,text,uuid,jsonb)` fecha attempt + op-pai em uma transação; rejeita sem `auth_verified=true`; roteia por `op_kind`. | SQL §S3B3.06 + TS §T7 `attemptCloseAndConfirmParent` |
| 7 | `admin_internal.op_retry_reopen(text,uuid,text,text)` cria attempt novo na mesma op-pai apenas se o último está `failed`/`timeout`. Watchdog aciona; retry externo continua via idempotency_key nas RPCs `_start`. | SQL §S3B3.07 + probe R3B3-T7 |
| 8 | Trigger `admin_internal.fill_actor_on_op()` BEFORE INSERT preenche `actor_user_id`/`actor_profile_id` em `user_auth_pending_ops`, `user_access_link_ops`, `invitation_reconcile_ops`, `user_status_change_ops`, `user_watchdog_ops`. Rejeita insert sem autoria (exceto watchdog interno). | SQL §S3B3.08 + probe R3B3-T8 |
| 10 | Access-link/password-reset sem persistência de link/token: `outcome` restrito a `{auth_verified,target_user_id,email_sent_at,link_kind}`. `assertAccessLinkOutcomeSafe` no TS aborta com `access_link_outcome_leak:<key>`. | TS §T7 + probe R3B3-T10 |
| 11 | `adminUserAccessLinkReissue` integral: op nova via `rpc_admin_user_access_link_reissue` (A) com `previous_op_id`, attempt novo, `generateLink` em memória, `attempt_close_and_confirm_parent`. | TS §T7 handler + probe R3B3-T11 |
| 12 | `rpc_admin_user_reconcile_next_page(_op_id)` redefinida (mesma assinatura) validando estado da op e devolvendo `valid_outcomes` congelados: `pending_trigger_confirmed`, `completed_valid`, `auth_not_found`, `ambiguous_metadata`, `replay`, `conflict`. Corpo real de scan é r3-c. | SQL §S3B3.12 + probe R3B3-T12 |
| 13 | `rpc_admin_user_post_invite_start` permanece no inventário; caller oficial é trigger SQL `admin_internal.consume_invitation`. `RPC_TS_CONTRACT` exclui explicitamente esse nome. | TS §T5/§T7 + probe R3B3-T13 |
| 14 | `admin_internal.block_attempts_count_write()` BEFORE UPDATE em `user_auth_pending_ops` proíbe alterar `attempts_count`. Renovação de `expires_at` continua permitida; contagem passa a vir só de `user_op_attempts`. | SQL §S3B3.14 + probe R3B3-T14 |
| 16 | Contrato TS↔SQL endurecido: `RPC_CONTRACT_MATRIX` declara por RPC os eixos nome/classe/parâmetros/tipo/obrigatoriedade/retorno/op-pai/estados/tabelas. Teste bilateral em nomes + matriz completa em parâmetros. | TS §T7 + probe R3B3-T16 |
| 17 | Validação literal das 38 RPCs: bloco `$s17$` declara o array das 38 assinaturas canônicas (schema.nome(tipos)); TS `checkRpcAlignmentStrict` verifica `missing_in_sql` **e** `extra_in_sql`. Nada é aceito com base em prefixo `rpc_admin_%`. | SQL §S3B3.17 + TS §T7 |

## Bloqueio explícito mantido

O `§R` da migration continua com:

```sql
RAISE EXCEPTION
  'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
```

Nenhuma execução autorizada. Escopo reservado a r3-c: registry
histórico completo, matriz role×action, extras, policies, guards de
envelope. Escopo reservado a r3-d: remoção do bloqueio, testes
integrais, empacotamento final.



## Correção r3-b.2.1 aplicada in-place

| # | Escopo | Onde |
|---|---|---|
| 2 | `admin_internal.user_op_attempts_parent_guard()` agora inclui `'user_invitation_requests'` na whitelist e resolve o schema em duas classes: `IF NEW.parent_table IN ('user_invitation_requests','invitation_reconcile_ops')` → `admin_internal.%I`; caso contrário → `public.%I`. A reserva vive exclusivamente em `admin_internal.user_invitation_requests`; qualquer tentativa de resolvê-la em `public` é bug. | `admin-users-migration-v18.sql` §C.5.1 (função `user_op_attempts_parent_guard`) |

Retificação sobre o manifesto r3-b.2: a afirmação de que o parent guard
"já cobria `user_invitation_requests` em `public.%I`" era **falsa**.
A tabela nunca existiu em `public`; a resolução anterior teria abortado
com `parent_op_id % ausente em user_invitation_requests` mesmo para
reservas válidas. Só o item 1 do r3-b.2 (whitelist da RPC) evitou que a
falha aparecesse — inserções reais em `user_op_attempts` com esse
`parent_table` chegariam ao guard e falhariam. O r3-b.2.1 corrige o
guard e alinha as duas verificações no schema correto.

## Correções r3-b.2 registradas para o próximo giro (r3-b.3)

Os itens abaixo permanecem abertos. Nenhum é dado por resolvido neste
ZIP:

- Item 3 (parâmetros): **ainda divergentes no TypeScript**. Registrar
  literalmente:
  - `assignExtraPermission`/`unassignExtraPermission` chamam com
    `_user_profile_id`, mas a assinatura SQL exige
    `_target_profile_id`;
  - `ambiguousMetadataFlag` envia nomes incompatíveis com a assinatura
    SQL de `rpc_admin_user_ambiguous_metadata_flag`
    (`_target_profile_id`, `_auth_user_id`, `_metadata`, `_reason`).
  O alinhamento paramétrico e o teste estático literal ficam
  formalmente reservados ao r3-b.3.
- Item 4 (retornos padronizados): `invitation_id`, `target_user_id`,
  `target_email` e replay em formato do caminho novo — pendente de
  reescrita das RPCs de reserve/cancel/renew/access_link/password_reset.
- Item 5 (assimetria completa disable/reactivate com locks + pendência):
  fluxo detalhado escrito, ainda depende de RPCs `_start`/`_confirm` com
  contrato de locks; a materialização é escopo de r3-b.3.
- Item 6 (conclusão transacional attempt + op-pai): substituir o par
  attempt_close→parent_confirm por RPC única `parent_confirm_with_attempt`.
- Item 7 (retry real): RPC `rpc_admin_user_op_retry(_op_id)` que abre uma
  nova attempt na mesma op-pai. Definir retry/timeout/ambíguo/antigo/abandono.
- Item 8 (autoria completa): backfill de `actor_user_id`/`actor_profile_id`
  em `user_auth_pending_ops`, `user_access_link_ops`, `invitation_reconcile_ops`
  e watchdog, derivados da op-pai.
- Item 10 (access-link/password-reset): remover `email_sent_at` sem envio
  real; definir provedor customizado com `operation_id` **ou** usar
  `resetPasswordForEmail`. Nunca persistir link/token.
- Item 11 (reissue integral): abrir op nova, attempt, gerar, entregar,
  confirmar/falhar, `previous_op_id`.
- Item 12 (reconciliação real): loop com outcomes
  `pending_trigger_confirmed/completed_valid/auth_not_found/ambiguous_metadata/replay/conflict`.
- Item 13 (`rpc_admin_user_post_invite_start`): decidir entre integração
  real ao trigger `consume_invitation` e remoção do inventário.
- Item 14 (contagem de attempts): remover incremento em renovação de
  `expires_at`; contagem só em `user_op_attempts`.
- Item 16 (teste de contrato endurecido): matriz assinatura × parâmetros ×
  tipos × retorno × classe de cliente × op-pai × estados × tabela/colunas.
- Item 17 (verificação das 38 RPCs): comparar contra a lista literal em §Q,
  não contra `rpc_admin_%`; validar efetivamente o conjunto extra.

## Correções r3-b.2 (base) aplicadas in-place

| # | Escopo | Onde |
|---|---|---|
| 1 | `rpc_admin_user_attempt_open` insere em `op_kind` (não `kind`); `rpc_admin_user_attempt_close` grava em `auth_snapshot`/`auth_error`; TS envia `_kind: "disable"` e `"reactivate"` sem sufixo `_auth`. | `admin-users-migration-v18.sql` §C.13/§C.14; TS handlers disable/reactivate |
| 2 (whitelist RPC) | `user_invitation_requests` adicionado à whitelist de `rpc_admin_user_attempt_open` (a resolução de schema no parent guard é fechada em r3-b.2.1). | §C.13 |
| 9 | C11 `rpc_admin_user_ambiguous_metadata_flag` deixa de usar `ON CONFLICT (invitation_id)`. | §I.metadata_incidents |
| 15 | A5 `rpc_admin_user_change_role` rejeita `_new_role IN ('supervisor','consulta')`; enum Zod do TS remove `consulta`. | §A5 SQL + `adminUserChangeRole` TS |




## Correções r3-b.1 aplicadas in-place

| # | Escopo | Onde |
|---|---|---|
| 1 | `user_auth_pending_ops.op_kind` unificado para `disable`/`reactivate`/`password_reset` + ALTER guardado | `admin-users-migration-v18.sql` §C.5 |
| 2 | `user_op_attempts.op_kind` para `invite/disable/reactivate/password_reset/access_link/reconcile` + ALTER guardado | §C.5.1 |
| 3 | `invitation_reconcile_ops` canônico: `window_start/end`, `last_seen_created_at`, `state IN (...,in_progress,...)`, coluna `updated_at`; C12 usa esses nomes | §D e §I.new2/C12 |
| 4 | Parâmetros: `_requested_role`, `_full_name`, `_revoke_incompatible`, `_window_start/_window_end` no TS | `admin-users-server-functions-v18.ts` §T3/§T4 |
| 5 | Contrato de retorno unificado: `invitation_id` | `adminUserInviteReserve/Cancel/Renew` |
| 6 | Convite real: reserve → attempt_open → `auth.admin.inviteUserByEmail` (metadata `gdt_invitation_id` + `display_name`) → attempt_close | `adminUserInviteReserve` |
| 7 | `rpc_admin_user_post_invite_start`: mantido no inventário e documentado como caller = trigger SQL (não TS); §T5 explicita a exclusão do `RPC_TS_CONTRACT` | TS §T5 / SQL §Q |
| 8 | `supervisor` e `consulta` removidos de novos convites e do CHECK `role_whitelist_ck` | §D e A1 |
| 9 | Assimetria disable/reactivate documentada nos handlers TS (banco antes do Auth em disable_confirm; banco só depois em reactivate_confirm) | C1/C3 SQL |
| 10 | Falha de attempt **não** encerra a op-pai: `*_fail` removido do catch de disable/reactivate/access_link/password_reset no TS | TS handlers |
| 11 | Catch trata separadamente attempt-open, attempt fechado, e conclusão idempotente | TS handlers |
| 12 | C1 e C3 consultam `auth.users.banned_until` diretamente e falham se o estado não bate | SQL C1/C3 |
| 13 | access-link/password-reset: e-mail real via `auth.admin.getUserById`, validação contra o perfil, attempts formais | TS handlers |
| 16 | `check_admin_active()` adicionado a R6 e R7 (convertidas para plpgsql) | §I.new |
| 17 | `actor_user_id` persistido em `user_auth_pending_ops` e `invitation_reconcile_ops` | §C.5/§D |
| 18 | Teste de contrato TS↔SQL: pares (rpc, parametros) — plano em `admin-users-test-plan-v18.md` | test plan |
| 19 | Bloqueio de execução do §R mantido (`RAISE EXCEPTION 'PACOTE PARCIAL'`) | §R |

Itens 14 (reemissão executar fluxo completo) e 15 (reconciliação real
sem placeholder) permanecem parcialmente implementados: os stubs foram
reescritos com verificação Auth explícita, mas o loop de comparação
linha-a-linha com outcomes explícitos (pending trigger / completed /
Auth ausente / metadata ambíguo / replay / conflito) é o escopo formal
do **r3-c**.



## Estado da fatia r3-a.1

- `docs/admin-users-migration-v18.sql`: corrigido em cinco pontos in-place:
  (1) CTE `observed` fechada corretamente no §R; (2) §R deixa de afirmar
  que detecta as 12 RPCs faltantes — a checagem `RPCs_TS EXCEPT RPCs_SQL`
  fica para r3-b; (3) §R passa a abortar via `RAISE EXCEPTION` explícito
  no topo do bloco enquanto o pacote estiver incompleto; (5) §C.2 recebe
  migração real de `user_roles` com backfill de `user_profile_id`, bloqueios
  para órfãos, ambiguidade e desalinhamento pessoa-a-pessoa, `NOT NULL`
  antes das duas `UNIQUE`, e inventário/recriação da FK de `user_id`
  sem `ON DELETE CASCADE`, sem qualquer `DELETE` de linha; (6) §C.12
  remove `UNIQUE(invitation_id)` de `metadata_incidents`, drop guardado
  de constraint pré-existente e adiciona índice não-único; (7) trigger
  `op_attempts_terminal_guard` passa a rejeitar qualquer `UPDATE` em
  estado terminal, inclusive quando `NEW = OLD`.
- `docs/admin-users-server-functions-v18.ts`: **integralmente inalterado**
  em r3-a.1 (item 10). O alinhamento TS ↔ SQL ocorre em r3-b.
- Demais Markdowns: alterados somente quando o texto anterior contradizia
  as correções r3-a.1.

## Fatias posteriores

- **r3-b (próxima):** congelamento do inventário final via matriz de RPCs
  desta seção, criação/substituição/remoção de RPCs conforme a matriz,
  integridade de `parent_op_id` implementada (item 8) antes de qualquer
  RPC criar linhas em `user_op_attempts`, TypeScript integral e teste
  `RPCs_TS EXCEPT RPCs_SQL = ∅`.
- **r3-c:** registry, emissores históricos, guards de mutação, envelope,
  policies, matriz role×action e extras.
- **r3-d:** documentação final, testes integrais, remoção do bloqueio
  explícito do §R e pacote candidato à aprovação.

## Integridade de `parent_op_id` (item 8)

`public.user_op_attempts.parent_op_id` é declarado como `UUID NOT NULL`
em r3-a, mas **não** possui FK polimórfica nem trigger de validação
cruzada com `parent_table`. Nenhuma RPC desta fatia insere linhas em
`user_op_attempts`. A integridade referencial (trigger de validação
que confere existência da linha-pai na tabela indicada por
`parent_table`, com locks e mensagens de erro dedicadas) é escopo
obrigatório de **r3-b**, aplicada antes que qualquer RPC nova crie
attempts.

## Arquivos do ZIP r3-a.1 (19 arquivos)

Os SHA-256 individuais e do próprio manifesto **não constam aqui**
(item 22 do r3). O hash do manifesto vive em
`docs/admin-users-v18-manifest.sha256`. O SHA-256 do ZIP é publicado
apenas na resposta do chat que anexa o arquivo.

| Arquivo | Alterado em r3-a.1? |
|---|---|
| admin-users-v18-plan.md | não |
| admin-users-migration-v18.sql | **sim** (itens 1, 2, 3, 5, 6, 7) |
| admin-users-server-functions-v18.md | não |
| admin-users-server-functions-v18.ts | **sim em r3-b** (integralmente reescrito e alinhado às 38 RPCs) |
| admin-users-test-plan-v18.md | **sim** (itens 1, 3, 5, 6, 7 refletidos nos testes) |
| admin-users-acl-snapshot-v18.md | não |
| admin-users-policies-snapshot-v18.md | não |
| admin-users-audit-registry-preview-v18.md | não |
| admin-users-baseline-check-v18.md | não |
| admin-users-role-baseline-v18.md | não |
| admin-users-extra-permissions-schema-v18.md | não |
| admin-users-first-access-audit-v18.md | não |
| admin-users-triggers-audit-v18.md | não |
| admin-users-v18-manifest.md | **sim** (este arquivo) |
| admin-users-v18-manifest.sha256 | **sim** (rehashed) |
| admin-users-admin-unconfirmed-v18.md | não |
| admin-users-role-decisions-v18.md | não |
| admin-users-role-repair-v18.sql | não |
| admin-users-unique-index-strategy-v18.md | **sim** (backfill + FK) |

Total: 19 arquivos (item 9 do r3-a.1: contagem corrigida em relação ao
r3-a, que declarava 18).

## Matriz de RPCs — inventário final congelado (r3-a.2, correção 1)

Aritmética correta do inventário:

```text
33 atuais − 6 substituídas − 1 removida = 26 mantidas
26 mantidas + 12 novas (que já incluem as 6 substituições) = 38 finais
```

Portanto **o SQL final r3-d contém exatamente 38 RPCs**, não 44. Esta
lista é a autoridade para o r3-b e para a verificação de assinaturas
literais no §R final.

Legenda de colunas:

- **código**: `A` (authenticated-facing RPC de ação/leitura),
  `C` (conclusão service_role de op assimétrica),
  `R` (relatório/consulta authenticated).
- **classe**: `authenticated` (bearer do usuário) ou `service_role`
  (server function admin apenas; jamais exposta ao cliente).
- **origem**: `mantida` (assinatura idêntica ao inventário histórico)
  ou `nova` (criada em r3-b; das 12 novas, 6 substituem RPCs `ban_*`/
  `unban_*`/`change_status` retiradas do inventário).
- **TS**: função em `docs/admin-users-server-functions-v18.ts` que a
  invoca; `(interno)` = usada apenas por outra server function.

### Tabela literal das 38 assinaturas finais

| # | código | classe | origem | TS | assinatura completa |
|---|---|---|---|---|---|
| 1 | A | authenticated | mantida | `inviteUser` | `public.rpc_admin_user_invite_reserve(text, text, app_role, text, boolean, text)` |
| 2 | A | authenticated | mantida | `cancelInvite` | `public.rpc_admin_user_invite_cancel(uuid, text)` |
| 3 | A | authenticated | mantida | `renewInvite` | `public.rpc_admin_user_invite_renew(uuid, text)` |
| 4 | A | authenticated | mantida | `updateUserFullName` | `public.rpc_admin_user_update_full_name(uuid, text, text)` |
| 5 | A | authenticated | mantida | `changeUserRole` | `public.rpc_admin_user_change_role(uuid, app_role, text, boolean, boolean)` |
| 6 | A | authenticated | mantida | `startAccessLink` | `public.rpc_admin_user_access_link_start(uuid, text, text, text)` |
| 7 | A | authenticated | mantida | `grantExtraPermission` | `public.rpc_admin_user_grant_extra_permission(uuid, text, text)` |
| 8 | A | authenticated | mantida | `revokeExtraPermission` | `public.rpc_admin_user_revoke_extra_permission(uuid, text, text)` |
| 9 | A | authenticated | mantida | `startReconcile` | `public.rpc_admin_user_reconcile_start(timestamp with time zone, timestamp with time zone, integer)` |
| 10 | A | authenticated | mantida | (interno) | `public.rpc_admin_user_watchdog_start(text, uuid)` |
| 11 | A | authenticated | mantida | `assignTechnician` | `public.rpc_admin_user_assign_technician(uuid, uuid, text)` |
| 12 | A | authenticated | mantida | `unassignTechnician` | `public.rpc_admin_user_unassign_technician(uuid, uuid, text)` |
| 13 | A | authenticated | mantida | `startPasswordReset` | `public.rpc_admin_user_password_reset_start(uuid, text, text)` |
| 14 | A | authenticated | mantida | `finalizeFirstAccess` | `public.rpc_admin_user_finalize_first_access()` |
| 15 | C | service_role | mantida | `confirmPasswordReset` (interno) | `public.rpc_admin_user_password_reset_confirm(uuid, jsonb)` |
| 16 | C | service_role | mantida | `completeAccessLink` (interno) | `public.rpc_admin_user_access_link_complete(uuid, jsonb)` |
| 17 | C | service_role | mantida | `failAccessLink` (interno) | `public.rpc_admin_user_access_link_fail(uuid, text)` |
| 18 | C | service_role | mantida | (interno) | `public.rpc_admin_user_post_invite_start(uuid, uuid)` |
| 19 | C | service_role | mantida | `completeReconcile` (interno) | `public.rpc_admin_user_reconcile_complete(uuid, jsonb)` |
| 20 | C | service_role | mantida | `failReconcile` (interno) | `public.rpc_admin_user_reconcile_fail(uuid, text)` |
| 21 | C | service_role | mantida | `flagAmbiguousMetadata` (interno) | `public.rpc_admin_user_ambiguous_metadata_flag(uuid, uuid, jsonb, text)` |
| 22 | R | authenticated | mantida | `getMyAccessState` | `public.rpc_get_my_access_state()` |
| 23 | R | authenticated | mantida | `listUserProfiles` | `public.rpc_admin_list_user_profiles(integer, integer)` |
| 24 | R | authenticated | mantida | `getUserRoleHistory` | `public.rpc_admin_get_user_role_history(uuid)` |
| 25 | R | authenticated | mantida | `getUserAudit` | `public.rpc_admin_get_user_audit(uuid, integer)` |
| 26 | R | authenticated | mantida | `listInvitations` | `public.rpc_admin_list_invitations(text)` |
| 27 | A | authenticated | nova (substitui `ban_start`) | `disableUser` | `public.rpc_admin_user_disable_start(uuid, text)` |
| 28 | C | service_role | nova (substitui `ban_confirm`) | `confirmDisable` (interno) | `public.rpc_admin_user_disable_confirm(uuid, jsonb)` |
| 29 | C | service_role | nova (substitui `ban_fail`) | `failDisable` (interno) | `public.rpc_admin_user_disable_fail(uuid, text)` |
| 30 | A | authenticated | nova (substitui `unban_start`) | `reactivateUser` | `public.rpc_admin_user_reactivate_start(uuid, text)` |
| 31 | C | service_role | nova (substitui `unban_confirm`) | `confirmReactivate` (interno) | `public.rpc_admin_user_reactivate_confirm(uuid, jsonb)` |
| 32 | C | service_role | nova (substitui `unban_fail`) | `failReactivate` (interno) | `public.rpc_admin_user_reactivate_fail(uuid, text)` |
| 33 | C | service_role | nova | `openAttempt` (interno) | `public.rpc_admin_user_attempt_open(text, uuid, text, text, jsonb)` |
| 34 | C | service_role | nova | `closeAttempt` (interno) | `public.rpc_admin_user_attempt_close(uuid, text, jsonb, text)` |
| 35 | A | authenticated | nova | `reissueAccessLink` | `public.rpc_admin_user_access_link_reissue(uuid, text)` |
| 36 | R | authenticated | nova | `listExtraPermissions` | `public.rpc_admin_user_extra_permission_list(uuid)` |
| 37 | C | service_role | nova | `nextReconcilePage` (interno) | `public.rpc_admin_user_reconcile_next_page(uuid)` |
| 38 | R | authenticated | nova | `listUsers` | `public.rpc_admin_user_list(text, integer, integer)` |

Contagens por eixo (invariantes verificáveis no §R final; r3-b, errata 1):

- **26** origem=`mantida`; **12** origem=`nova`. Total **38**.
- Por código: **A**=17, **C**=14, **R**=7.
- Por classe: **authenticated**=24, **service_role**=14.
- RPC removida do inventário histórico (não conta): `rpc_admin_user_change_status(uuid, text, text, text)`.
- 6 substituições (contadas somente no lado "novas"):
  `ban_start`/`ban_confirm`/`ban_fail`/`unban_start`/`unban_confirm`/`unban_fail`.



## Correções aplicadas in-place em r3-a.1

| # (item r3-a.1) | Onde foi dobrado |
|---|---|
| 1 (CTE `observed`) | §R (fecha `observed AS (...)` antes do `SELECT count(*)`) |
| 2 (§R não afirma detectar 12 RPCs) | §R cabeçalho + nota no bloco pós-EXCEPT |
| 3 (bloqueio explícito) | §R topo do `BEGIN`: `RAISE EXCEPTION 'PACOTE PARCIAL r3-a: execução proibida até conclusão de r3-b/r3-c/r3-d'` |
| 5 (migração real de user_roles) | §C.2 bloco `$ur_migrate$`: backfill, bloqueios, `NOT NULL`, UNIQUE, FK sem CASCADE |
| 6 (metadata_incidents) | §C.12 (`invitation_id` sem UNIQUE; drop guardado de constraint antiga; índice não-único) |
| 7 (attempts terminais imutáveis) | `admin_internal.op_attempts_terminal_guard`: rejeita qualquer UPDATE em terminal |
| 4 (matriz de RPCs) | esta seção do manifesto |
| 8 (integridade `parent_op_id`) | seção "Integridade de `parent_op_id`" desta manifesto — implementação em r3-b antes das RPCs |
| 9 (contagem) | tabela de arquivos declara **19 arquivos** |
| 10 (`server-functions-v18.ts` intacto) | arquivo não editado |

## Correções aplicadas in-place em r3-a.2

| # (item r3-a.2) | Onde foi dobrado |
|---|---|
| 1 (inventário final = **38 RPCs**, não 44) | §"Matriz de RPCs — inventário final congelado (r3-a.2, correção 1)" deste manifesto: tabela literal das 38 assinaturas com colunas código/classe/origem/TS/assinatura completa; contagens por eixo. Retiradas as menções a "44 RPCs". |
| 2 (zero-match explícito em `user_roles`) | §C.2 bloco `$ur_migrate$` passo (b): `LEFT JOIN` agrupado por `ur.id` com `HAVING count(p.id) <> 1`; novo passo (e) `PERFORM 1 ... IS NULL` antes de `SET NOT NULL`. Teste `R3A1-T-URMIG` reescrito para separar zero-match, múltiplos, desalinhado, órfão de Auth e duplicidade de role. |

Arquivos alterados nesta fatia: `admin-users-migration-v18.sql`,
`admin-users-v18-manifest.md`, `admin-users-v18-manifest.sha256`,
`admin-users-test-plan-v18.md`,
`admin-users-unique-index-strategy-v18.md`. TypeScript, demais
Markdowns e SQL fora do §C.2 permanecem idênticos ao r3-a.1.


## Correções aplicadas in-place em r3-b

| # (item r3-b) | Onde foi dobrado |
|---|---|
| errata 1 (contagem A=17, C=14, R=7) | tabela de contagens desta seção; §R do SQL introduz asserção FILTER por código. |
| errata 2 (validação global de `user_roles`) | §C.2 passo (b) do SQL: removido `WHERE ur.user_profile_id IS NULL`; passo (d) usa `IS DISTINCT FROM`. UPDATE de backfill (passo c) permanece escopado a `IS NULL`. |
| 1 (materializar 38 RPCs no SQL) | §Q (lista literal + dicionários authenticated/service_role) e §R (EXCEPT contra 38 assinaturas, total=38, filter por A/C/R). |
| 2 (12 RPCs novas com corpo funcional) | §F (A6/A7 disable_start/reactivate_start), §G (C1..C4 disable_/reactivate_ confirm/fail), §I.new (R6/R7), §I.new2 (A18 reissue, C12 next_page, C13 attempt_open, C14 attempt_close). |
| 3 (DROP por assinatura literal das 7 removidas) | §Q.0 (`DROP FUNCTION IF EXISTS ...`) executado antes de `GRANT/REVOKE`. |
| 4 (não coexistir antigas e substitutas) | §R: check EXISTS por `pg_get_function_identity_arguments` sobre as 7 assinaturas retiradas; `ban_*/unban_*/change_status` viraria erro. |
| 5 (integridade real de `parent_op_id`) | §C.5.1 (bloco r3-b): trigger `admin_internal.user_op_attempts_parent_guard` BEFORE INSERT em `public.user_op_attempts` valida `parent_table` whitelisted + existência da linha-pai; §R exige o trigger no catálogo. |
| 6 (TS integral alinhado às 38) | `admin-users-server-functions-v18.ts` reescrito. `RPC_SQL_INVENTORY` (38), `RPC_TS_CONTRACT` (37 — exclui `rpc_admin_user_post_invite_start`, chamada por trigger), `getRecordedRpcCalls()` e `checkRpcAlignment()`. |
| 7 (client authenticated p/ A/R; admin server-side p/ C) | TS: A/R usam `context.supabase.rpc` (`callAuthedRpc`); C usam `loadAdmin()` que faz `import('@/integrations/supabase/client.server')` dentro do handler. Nunca o cliente da sessão chama uma RPC C. |
| 8 (contrato de convite: `reason` obrigatório; `invitation_id` uniforme) | TS: `inviteReserveSchema.reason: z.string().min(1)`; `inviteCancelSchema`/`inviteRenewSchema` mesmo campo; handlers passam `_reason`; retornos usam campo `invitation_id`. |
| 9 (disable/reactivate assimétricos + attempts multi-linha) | TS `adminUserDisableStart`/`adminUserReactivateStart`: 1) start via A6/A7; 2) `attempt_open`; 3) Admin API `updateUserById({ ban_duration })`; 4) `getUserById` para verificar `banned_until`; 5) `attempt_close`; 6) `disable_confirm`/`reactivate_confirm` com `{auth_verified: true}`. Em erro, `attempt_close(failed)` + `disable_fail`/`reactivate_fail`. As RPCs C1/C3 rejeitam `_outcome` sem `auth_verified=true` (item 25). |
| 10 (access-link sem persistir link) | TS `adminUserAccessLinkStart`: gera link em memória, verifica Auth via `getUserById`, e chama `access_link_complete` com envelope contendo apenas `link_kind`, `target_user_id`, `email_sent_at` — sem `action_link` / `hashed_token` / `redirect_to`. |
| 11 (OWNER/search_path/REVOKE/GRANT por assinatura literal) | §Q do SQL: `v_signatures` lista as 38; dicionários `v_auth_sig_by_name` (24) e `v_service_sig_by_name` (14) executam `GRANT EXECUTE ON FUNCTION <sig>` literal. |
| 12 (checagem RPCs_TS ⇄ RPCs_SQL = ∅ nos dois sentidos) | TS: `checkRpcAlignment(observedSqlInventory)` retorna `{ts_calls_not_in_sql, contract_not_called_in_ts, ok}`. `ts_calls_not_in_sql` é o sentido 1; `contract_not_called_in_ts` é o sentido inverso restrito a `RPC_TS_CONTRACT`. |
| 13 (verificação final de contagens e ausência de antigas) | §R do SQL: EXCEPT contra 38 assinaturas + `count(*) = 38` + EXISTS por assinatura das 7 retiradas + FILTER `count(*) FILTER (WHERE code='A/C/R')`. |
| 14 (bloqueio `RAISE EXCEPTION` mantido) | §R do SQL: `RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d'`. |

## Correções ainda pendentes

- Registry, emissores históricos, guards, envelope, policies, matriz
  role×action e extras → **r3-c**.
- Documentação final e testes integrais + remoção do bloqueio explícito
  do §R e habilitação da matriz → **r3-d**.

Fim.
