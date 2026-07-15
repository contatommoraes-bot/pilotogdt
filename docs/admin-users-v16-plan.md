# Plano Técnico v16 — Admin / Usuários, Perfis e Permissões

**Status:** documento para revisão. Nada aprovado, nada executado.
**Escopo:** substitui integralmente v1..v15. Nenhuma semântica é herdada.

## 0. Baseline observado no preflight (fatos reais)

| item | v15 declarava | observado no banco (preflight v16) |
|---|---|---|
| technicians | 56 | **56** ✓ |
| raw_attendances | 8.930 | **8930** ✓ |
| operational_visits | 5.964 | **5964** ✓ |
| routes | 134 | **135** (variação real; ver `admin-users-baseline-check.md`) |
| route_waypoints | 1.107 | **1118** (variação real) |
| user_profiles | — | **11** |
| operational_areas | 5 | **5** ✓ |
| user_profiles.deleted_at | — | **AUSENTE** (não é criada no v16) |
| policies pré-existentes | 4 | **4** (`user_profiles` ×2, `user_extra_permissions` ×1, `user_audit_log` ×1) |
| tabelas admin já existentes | subset | `user_profiles`, `user_extra_permissions`, `user_audit_log`, `user_technician_assignments` |
| tabelas admin **ausentes** (criadas no v16) | — | `user_roles`, `user_invitation_requests`, `invitation_reconcile_ops`, `audit_action_registry`, `role_action_whitelist`, `extra_permissions_whitelist` |
| distinct actions em `user_audit_log` | — | **16** (ver §4) |
| enum `app_role` | 6 labels | 6 ✓ |
| enum `user_status` | active/pending/disabled | ✓ |

Fatos que **alteraram o desenho** em relação ao v15:
1. `deleted_at` confirmadamente ausente → toda a lógica de soft-delete foi retirada do bloco.
2. `routes` e `route_waypoints` divergem do checkpoint §0 do v15. O v16 não trata isso como bloqueador — os módulos de roteirização evoluíram sob homologação; ver `admin-users-baseline-check.md`.
3. Não existe função `has_role` — o v16 cria `fn_has_role` alinhada ao padrão de knowledge.
4. Não existem policies "adicionadas" que precisem coexistir; as 4 policies atuais são substituídas explicitamente.

## 1. Inventário único de RPCs (33 assinaturas físicas)

Tabela única — ver seção detalhada em `admin-users-server-functions.md`. Resumo:

| # | Código | Nome | Volatilidade | SD | Owner | GRANT EXEC |
|---|---|---|---|---|---|---|
| 1 | A1 | `rpc_admin_user_invite_start(text, app_role, text)` | VOLATILE | ✓ | postgres | authenticated |
| 2 | A2 | `rpc_admin_user_invite_mark_sent(uuid)` | VOLATILE | ✓ | postgres | authenticated |
| 3 | A3 | `rpc_admin_user_invite_retry(uuid)` | VOLATILE | ✓ | postgres | authenticated |
| 4 | A4 | `rpc_admin_user_invite_abandon_request(uuid, text)` | VOLATILE | ✓ | postgres | authenticated |
| 5 | A5 | `rpc_admin_user_role_change(uuid, app_role, text)` | VOLATILE | ✓ | postgres | authenticated |
| 6 | A6 | `rpc_admin_user_status_change_request(uuid, user_status, text)` | VOLATILE | ✓ | postgres | authenticated |
| 7 | A7 | `rpc_admin_user_status_change_abandon_request(uuid, text)` | VOLATILE | ✓ | postgres | authenticated |
| 8 | A8 | `rpc_admin_access_link_start(uuid)` | VOLATILE | ✓ | postgres | authenticated |
| 9 | A9 | `rpc_admin_access_link_abandon_request(uuid, uuid)` | VOLATILE | ✓ | postgres | authenticated |
| 10 | A10 | `rpc_admin_extra_permission_grant(uuid, text, text)` | VOLATILE | ✓ | postgres | authenticated |
| 11 | A11 | `rpc_admin_extra_permission_revoke(uuid, text, text)` | VOLATILE | ✓ | postgres | authenticated |
| 12 | A12 | `rpc_admin_invitation_reconcile_manual_start(uuid)` | VOLATILE | ✓ | postgres | authenticated |
| 13 | A13 | `rpc_admin_user_watchdog_abandon_request(uuid, text)` | VOLATILE | ✓ | postgres | authenticated |
| 14 | A14 | `rpc_admin_auth_pending_op_abandon_request(uuid, text)` | VOLATILE | ✓ | postgres | authenticated |
| 15 | A15 | `rpc_admin_user_full_name_update(uuid, text)` | VOLATILE | ✓ | postgres | authenticated |
| 16 | A16 | `rpc_admin_user_supersede_invite(uuid, app_role)` | VOLATILE | ✓ | postgres | authenticated |
| 17 | A17 | `rpc_admin_user_finalize_first_access()` | VOLATILE | ✓ | postgres | authenticated |
| 18 | C1 | `rpc_admin_invitation_complete(uuid, text, jsonb)` | VOLATILE | ✓ | postgres | **service_role only** |
| 19 | C2 | `rpc_admin_invitation_reconcile_confirm(uuid, text, jsonb)` | VOLATILE | ✓ | postgres | service_role only |
| 20 | C3 | `rpc_admin_user_invite_abandon_confirm(uuid)` | VOLATILE | ✓ | postgres | service_role only |
| 21 | C4 | `rpc_admin_user_status_change_confirm(uuid, user_status)` | VOLATILE | ✓ | postgres | service_role only |
| 22 | C5 | `rpc_admin_user_status_change_abandon_confirm(uuid)` | VOLATILE | ✓ | postgres | service_role only |
| 23 | C6 | `rpc_admin_access_link_confirm(uuid, uuid, text)` | VOLATILE | ✓ | postgres | service_role only |
| 24 | C7 | `rpc_admin_access_link_abandon_confirm(uuid, uuid)` | VOLATILE | ✓ | postgres | service_role only |
| 25 | C8 | `rpc_admin_user_watchdog_confirm(uuid)` | VOLATILE | ✓ | postgres | service_role only |
| 26 | C9 | `rpc_admin_auth_pending_op_confirm(uuid)` | VOLATILE | ✓ | postgres | service_role only |
| 27 | C10 | `rpc_admin_invitation_reconcile_post_invite_start(uuid)` | VOLATILE | ✓ | postgres | service_role only |
| 28 | C11 | `rpc_admin_invitation_ambiguous_metadata_flag(uuid, jsonb)` | VOLATILE | ✓ | postgres | service_role only |
| 29 | R1 | `rpc_get_my_access_state()` | STABLE | ✓ | postgres | authenticated |
| 30 | R2 | `rpc_admin_users_list()` | STABLE | ✓ | postgres | authenticated |
| 31 | R3 | `rpc_admin_extra_permission_list(uuid)` | STABLE | ✓ | postgres | authenticated |
| 32 | R4 | `rpc_admin_invitation_matrix()` | STABLE | ✓ | postgres | authenticated |
| 33 | R5 | `rpc_admin_audit_recent(uuid, int)` | STABLE | ✓ | postgres | authenticated |

Contagem: **33 = 17 A + 11 C + 5 R**. Comprovação por `pg_proc` está no §Q.2 do SQL.

Helpers privados (sem GRANT EXECUTE a authenticated, exceto onde marcado):
`fn_normalize_email`, `fn_has_role` (GRANT authenticated), `fn_is_active_profile` (GRANT authenticated), `fn_registry_guard`, `fn_lock_admin_pool`, `fn_check_admin_active`.

## 2. Registry global compatível com módulos homologados

Ver `admin-users-audit-registry-preview.md`. **Nenhuma quantidade é fixada antes do inventário real** — o registry contém exatamente as actions listadas em §O do SQL, cobrindo:
- todas as 16 actions atualmente presentes em `user_audit_log` (probe SQL executado);
- novas actions do bloco Usuários (v16);
- probe adicional por `pg_get_functiondef` e busca no repositório documentada no arquivo específico.

O guard só é anexado a `user_audit_log` **após** o seed (§Q.1). Se algum módulo homologado emitir action não catalogada, o INSERT falha por design e o incidente é revisível.

## 3. Substituição formal de policies

Ver `admin-users-policies-snapshot.md`. As 4 policies atuais são **explicitamente** dropadas em §K e recriadas em §L. Nenhuma policy antiga sobrevive.

## 4. Revogação de DML e ACLs finais

Ver `admin-users-acl-snapshot.md`. `service_role` **não** possui DML direto nas 9 tabelas administrativas — só age via RPCs SECURITY DEFINER. `PUBLIC, anon, authenticated` também revogados.

## 5. Bootstrap `pending` → `active`

`rpc_get_my_access_state()` (R1) retorna apenas os campos do próprio perfil e serve `pending`, `active` e `disabled`. Não expõe outros usuários; não exige `is_active_profile`.
Fluxo:
1. Cliente chama R1 no boot do `ProfileGate`.
2. Se `needs_first_access=true`, chama A17 (`rpc_admin_user_finalize_first_access`) — sem parâmetros, sempre sobre `auth.uid()`.
3. `disabled` → `is_blocked=true` + demais RPCs continuam rejeitando por policy e por `fn_check_admin_active`.

## 6. Contrato `deleted_at`

**Coluna comprovadamente ausente.** Todas as referências foram removidas. Ver `admin-users-extra-permissions-schema.md`.

## 7. Backfill sem `auth.uid()`

Ver §P do SQL. `user_roles` é preenchido pela própria migration como owner, idempotente via `NOT EXISTS`. Nenhuma RPC autenticada é chamada durante a migration.

## 8. Autoria da reconciliação (arquitetura híbrida decisão 3)

- **`post_invite_failure` (C10)**: `actor_user_id = user_invitation_requests.requested_by_user_id`, `actor_profile_id = user_invitation_requests.requested_by`. Não recebe ator por parâmetro.
- **`manual_recovery` (A12 + C2)**: A12 grava `actor_user_id = auth.uid()` e `actor_profile_id` do próprio perfil. C2 lê ator já persistido em `invitation_reconcile_ops`. Não aceita ator livre.

## 9. C11 e auth localizado

C11 só lê `auth.users` para outcomes que exigem verificação (`pending_trigger_confirmed`, `already_linked`, `ambiguous_metadata`). Para `auth_not_found` / `reservation_without_auth` / `expired` a variável `v_auth_id` permanece `NULL`. Nenhum acesso a `v_auth.raw_user_meta_data` sem inicialização.
Antes de aceitar `auth_not_found`, C2 verifica `auth.users` diretamente e rejeita se houver usuário (`RAISE 40001`).

## 10. Auditoria de metadata ambíguo

C11 usa `INSERT ... ON CONFLICT ... RETURNING (version=1)` para detectar apenas a criação inicial. Retries são no-op de auditoria; deltas incrementam `version`.

## 11. Ausência no Auth confirmada pelo banco

C1 e C2 executam `SELECT count(*) FROM auth.users WHERE lower(email)=lower(v_email)` antes de fechar como `auth_not_found` / `failed`. `paginated_complete` é evidência complementar; a autoridade final é `auth.users` no momento da confirmação.

## 12. Contador `attempts`

`user_invitation_requests.attempts INT NOT NULL DEFAULT 0`. Incrementado por A1 (=1), A3 (retry), A16 (reset =1), e pelas conclusões de watchdog/reconcile quando aplicável. Exposto em R4 (matriz).

## 13. Abandonos start/confirm

| intenção (auth) | conclusão (service_role) |
|---|---|
| `access_link_abandon_requested` | `access_link_abandoned` |
| `watchdog_abandon_requested` | `watchdog_abandoned` |
| `status_change_abandon_requested` | `status_change_abandoned` |
| `auth_pending_op_abandon_requested` | `auth_pending_op_abandoned` |

Nenhuma action terminal é emitida por RPC autenticada.

## 14. Whitelist role × action

Matriz preservada exatamente. Ver `admin-users-role-baseline.md` e §O do SQL. Diff antes/depois = ∅ para as 17 actions operacionais congeladas.
Contagens: admin 17, gerencia 16, coordenacao 13, supervisao 8, supervisor 8, consulta 0.

## 15. `admin_deploy_scripts_log` — retirada

**Removida** conforme Decisão 2. A regularização eventual de usuários sem role vive em `docs/admin-users-role-repair.sql` como script individual revisável, fora da migration principal. Nenhuma tabela auxiliar é criada.

## 16. Triggers

Preexistentes preservados: `trg_user_profiles_updated_at`, `trg_uta_updated_at`, `trg_audit_user_profile`, `trg_audit_uta`.
Novo: `trg_registry_guard` em `user_audit_log` (anexado em §Q.1, após seed do registry).

## 17. Testes críticos

Ver `admin-users-test-plan.md`. Cada teste referencia diretamente uma seção do SQL.

## 18. Rollback pré-uso

Antes do primeiro uso real, o rollback do v16 é executado em ordem inversa:
1. `DROP TRIGGER trg_registry_guard`;
2. `DROP FUNCTION rpc_...` (todas as 33 assinaturas listadas);
3. `DROP POLICY` das novas policies + `CREATE POLICY` das originais (script inverso em `admin-users-policies-snapshot.md`);
4. `DROP TABLE` das 6 tabelas novas em ordem de FK reversa.
Sem uso real ainda, a migração é totalmente reversível sem perda operacional.

## 19. Baselines a comprovar antes da execução (queries)

`admin-users-baseline-check.md` contém as queries. Nenhuma alteração é permitida ao encontrar drift em `technicians`, `raw_attendances`, `operational_visits`.

Fim.
