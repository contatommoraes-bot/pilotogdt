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

Contagens por eixo (invariantes verificáveis no §R final):

- **26** origem=`mantida`; **12** origem=`nova`. Total **38**.
- Por código: **A**=16, **C**=14, **R**=8.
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


## Correções ainda pendentes

- Matriz executada no SQL (com o bloqueio explícito removido) → **r3-d**.
- Alinhamento TS ↔ SQL e verificação `RPCs_TS EXCEPT RPCs_SQL = ∅` → **r3-b**.
- Integridade referencial de `parent_op_id` → **r3-b**.
- Registry, emissores históricos, guards, envelope, policies, matriz
  role×action e extras → **r3-c**.
- Documentação final e testes integrais → **r3-d**.

Fim.
