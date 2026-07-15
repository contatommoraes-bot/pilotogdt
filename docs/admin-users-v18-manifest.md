# admin-users-v18-manifest.md (revisão r3-a.2)

Pacote documental v18-r3-a.2. **Inerte**. Nenhum arquivo fora de `docs/` foi
modificado. Nenhum SQL foi executado. Nenhuma migration real foi criada em
`supabase/migrations/`. Revisão mínima corretiva sobre r3-a.1
(inventário final de RPCs e zero-match explícito em `user_roles`);
**não é candidata à aprovação final**.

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
| admin-users-server-functions-v18.ts | não (item 10) |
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

## Matriz de RPCs — inventário congelado antes do r3-b (item 4)

Legenda:
- **status**: `mantida` (assinatura exata preservada), `substituída` (mesma
  intenção, nova assinatura em r3-b), `removida` (extinta em r3-b).
- **classe**: `authenticated` (chamada pelo cliente com bearer do usuário)
  ou `service_role` (chamada apenas por server function admin, jamais
  exposta ao cliente).
- **TS**: função em `admin-users-server-functions-v18.ts` que chama a RPC,
  quando aplicável.

### RPCs atuais (33 do inventário histórico)

| RPC atual | status | nova assinatura (r3-b) | chamada TS | classe |
|---|---|---|---|---|
| `rpc_admin_user_invite_reserve(text, text, app_role, text, boolean, text)` | mantida | (idem) | `inviteUser` | authenticated |
| `rpc_admin_user_invite_cancel(uuid, text)` | mantida | (idem) | `cancelInvite` | authenticated |
| `rpc_admin_user_invite_renew(uuid, text)` | mantida | (idem) | `renewInvite` | authenticated |
| `rpc_admin_user_update_full_name(uuid, text, text)` | mantida | (idem) | `updateUserFullName` | authenticated |
| `rpc_admin_user_change_role(uuid, app_role, text, boolean, boolean)` | mantida | (idem) | `changeUserRole` | authenticated |
| `rpc_admin_user_ban_start(uuid, text, text)` | substituída | `rpc_admin_user_disable_start(uuid, text)` | `disableUser` (novo) | authenticated |
| `rpc_admin_user_unban_start(uuid, text, text)` | substituída | `rpc_admin_user_reactivate_start(uuid, text)` | `reactivateUser` (novo) | authenticated |
| `rpc_admin_user_access_link_start(uuid, text, text, text)` | mantida | (idem) | `startAccessLink` | authenticated |
| `rpc_admin_user_change_status(uuid, text, text, text)` | removida | — | — | — |
| `rpc_admin_user_grant_extra_permission(uuid, text, text)` | mantida | (idem) | `grantExtraPermission` | authenticated |
| `rpc_admin_user_revoke_extra_permission(uuid, text, text)` | mantida | (idem) | `revokeExtraPermission` | authenticated |
| `rpc_admin_user_reconcile_start(timestamp with time zone, timestamp with time zone, integer)` | mantida | (idem) | `startReconcile` | authenticated |
| `rpc_admin_user_watchdog_start(text, uuid)` | mantida | (idem) | (interno) | authenticated |
| `rpc_admin_user_assign_technician(uuid, uuid, text)` | mantida | (idem) | `assignTechnician` | authenticated |
| `rpc_admin_user_unassign_technician(uuid, uuid, text)` | mantida | (idem) | `unassignTechnician` | authenticated |
| `rpc_admin_user_password_reset_start(uuid, text, text)` | mantida | (idem) | `startPasswordReset` | authenticated |
| `rpc_admin_user_finalize_first_access()` | mantida | (idem) | `finalizeFirstAccess` | authenticated |
| `rpc_admin_user_ban_confirm(uuid, jsonb)` | substituída | `rpc_admin_user_disable_confirm(uuid, jsonb)` | `confirmDisable` (interno) | service_role |
| `rpc_admin_user_ban_fail(uuid, text)` | substituída | `rpc_admin_user_disable_fail(uuid, text)` | `failDisable` (interno) | service_role |
| `rpc_admin_user_unban_confirm(uuid, jsonb)` | substituída | `rpc_admin_user_reactivate_confirm(uuid, jsonb)` | `confirmReactivate` (interno) | service_role |
| `rpc_admin_user_unban_fail(uuid, text)` | substituída | `rpc_admin_user_reactivate_fail(uuid, text)` | `failReactivate` (interno) | service_role |
| `rpc_admin_user_password_reset_confirm(uuid, jsonb)` | mantida | (idem) | `confirmPasswordReset` (interno) | service_role |
| `rpc_admin_user_access_link_complete(uuid, jsonb)` | mantida | (idem) | `completeAccessLink` (interno) | service_role |
| `rpc_admin_user_access_link_fail(uuid, text)` | mantida | (idem) | `failAccessLink` (interno) | service_role |
| `rpc_admin_user_post_invite_start(uuid, uuid)` | mantida | (idem) | (interno) | service_role |
| `rpc_admin_user_reconcile_complete(uuid, jsonb)` | mantida | (idem) | `completeReconcile` (interno) | service_role |
| `rpc_admin_user_reconcile_fail(uuid, text)` | mantida | (idem) | `failReconcile` (interno) | service_role |
| `rpc_admin_user_ambiguous_metadata_flag(uuid, uuid, jsonb, text)` | mantida | (idem) | `flagAmbiguousMetadata` (interno) | service_role |
| `rpc_get_my_access_state()` | mantida | (idem) | `getMyAccessState` | authenticated |
| `rpc_admin_list_user_profiles(integer, integer)` | mantida | (idem) | `listUserProfiles` | authenticated |
| `rpc_admin_get_user_role_history(uuid)` | mantida | (idem) | `getUserRoleHistory` | authenticated |
| `rpc_admin_get_user_audit(uuid, integer)` | mantida | (idem) | `getUserAudit` | authenticated |
| `rpc_admin_list_invitations(text)` | mantida | (idem) | `listInvitations` | authenticated |

### Novas RPCs a criar em r3-b (não estão em r3-a.1)

| Nova RPC (r3-b) | motivo | chamada TS | classe |
|---|---|---|---|
| `rpc_admin_user_disable_start(uuid, text)` | substitui `ban_start` (nomenclatura assimétrica correta) | `disableUser` | authenticated |
| `rpc_admin_user_disable_confirm(uuid, jsonb)` | substitui `ban_confirm` | `confirmDisable` | service_role |
| `rpc_admin_user_disable_fail(uuid, text)` | substitui `ban_fail` | `failDisable` | service_role |
| `rpc_admin_user_reactivate_start(uuid, text)` | substitui `unban_start` | `reactivateUser` | authenticated |
| `rpc_admin_user_reactivate_confirm(uuid, jsonb)` | substitui `unban_confirm` | `confirmReactivate` | service_role |
| `rpc_admin_user_reactivate_fail(uuid, text)` | substitui `unban_fail` | `failReactivate` | service_role |
| `rpc_admin_user_attempt_open(text, uuid, text, text, jsonb)` | criação explícita de attempt (S12) | `openAttempt` (interno) | service_role |
| `rpc_admin_user_attempt_close(uuid, text, jsonb, text)` | fecha attempt em estado terminal | `closeAttempt` (interno) | service_role |
| `rpc_admin_user_access_link_reissue(uuid, text)` | reemissão sem apagar linha anterior | `reissueAccessLink` | authenticated |
| `rpc_admin_user_extra_permission_list(uuid)` | leitura estruturada de extras | `listExtraPermissions` | authenticated |
| `rpc_admin_user_reconcile_next_page(uuid)` | paginação real do reconcile | `nextReconcilePage` (interno) | service_role |
| `rpc_admin_user_list(text, int, int)` | listagem de usuários exigida pelo TS | `listUsers` | authenticated |

O inventário final passa a somar 33 mantidas/renomeadas + 12 novas −
1 removida = **44 RPCs no SQL final r3-d**, todas com assinatura exata
verificada no §R (com o bloqueio explícito removido apenas em r3-d).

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

## Correções ainda pendentes

- Matriz executada no SQL (com o bloqueio explícito removido) → **r3-d**.
- Alinhamento TS ↔ SQL e verificação `RPCs_TS EXCEPT RPCs_SQL = ∅` → **r3-b**.
- Integridade referencial de `parent_op_id` → **r3-b**.
- Registry, emissores históricos, guards, envelope, policies, matriz
  role×action e extras → **r3-c**.
- Documentação final e testes integrais → **r3-d**.

Fim.
