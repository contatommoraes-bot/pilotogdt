# Plano Técnico v17 — Admin / Usuários, Perfis e Permissões

**Status:** documento para revisão. **Nada aprovado, nada executado.**
**Escopo:** substitui integralmente v1..v16. Nenhuma semântica é herdada.
**Formato:** pacote inerte sob `docs/`, entregue em ZIP para revisão por diff.

O v17 é reconstruído sobre os **22 bloqueadores** enumerados na revisão do v16.
Cada seção deste plano cita explicitamente o bloqueador (B1..B22) que endereça e
aponta a região correspondente em `docs/admin-users-migration.sql`.

---

## 0. Baseline observado (checkpoint x snapshot operacional)

| item                | checkpoint 14/07/2026 | snapshot atual preflight | fonte da variação |
|---------------------|-----------------------|--------------------------|-------------------|
| technicians         | 56                    | **56**                   | idêntico          |
| raw_attendances     | 8.930                 | **8.930**                | idêntico          |
| operational_visits  | 5.964                 | **5.964**                | idêntico          |
| routes              | 134                   | **135** (+1)             | atividade operacional legítima |
| route_waypoints     | 1.107                 | **1.118** (+11)          | atividade operacional legítima |
| operational_areas   | 5                     | **5**                    | idêntico          |
| user_profiles       | —                     | **11**                   | contagem informativa |

Os cinco baselines críticos (technicians, raw_attendances, operational_visits,
operational_areas e os cinco UUIDs homologados) permanecem intactos. As
diferenças em `routes/route_waypoints` são atividade operacional entre janelas de
snapshot e **não decorrem** de qualquer alteração do pacote v16/v17 — o v17
segue integralmente inerte.

Fatos preflight adicionais (comprovados):
- `user_profiles.deleted_at` **não existe** → nenhuma referência a soft delete
  em v17.
- `public.is_admin` e `public.is_management` **não são premissa**: v17 define
  seus próprios helpers privados sob schema `admin_internal` (B9, B21).
- 4 policies pré-existentes em `user_profiles`/`user_extra_permissions`/
  `user_audit_log` são explicitamente substituídas.
- 16 actions distintas já presentes em `user_audit_log` → seed do registry
  cobre 100% delas antes de anexar o guard (B18).

---

## 1. Bloqueadores endereçados (mapa direto)

| B# | Assunto                                             | Seção do SQL |
|----|-----------------------------------------------------|--------------|
| B1 | Erro `citext_or_text_normalized` no v16             | §C.4 — `email CITEXT` real, com fallback documentado |
| B2 | Fluxo atômico do trigger `auth.users` → perfil+role | §H — trigger `on_auth_user_created` + função `admin_internal.consume_invitation` |
| B3 | `user_roles` 1:1 com histórico                      | §C.2 + §C.3 (`user_role_history`) |
| B4 | Remoção de `DELETE FROM user_roles` em A5           | §F.A5 — usa `UPDATE` + histórico |
| B5 | Colunas obrigatórias de `user_profiles`             | §C.1 — 8 colunas restauradas |
| B6 | A17 completo                                        | §F.A17 |
| B7 | SECURITY DEFINER canônica                           | §Q.3 — owner postgres, search_path fixo, revoke+grant por assinatura |
| B8 | EXECUTE explícito a service_role para C1..C11       | §Q.4 |
| B9 | Não depender de `is_admin`/`is_management` públicos | §B — helpers em `admin_internal` |
| B10| Invariantes de mudança de role                      | §F.A5 |
| B11| Reserva administrativa privada                      | §C.4 — `user_invitation_requests` completa |
| B12| Remover `invitation_token_hash`                     | §C.4 — coluna inexistente; auditoria proibida |
| B13| Tabelas reais para status/ban/pending/access-link/watchdog | §C.5..§C.9 |
| B14| Ban/Unban efetivo no Auth                           | §F.A6/C4 + server functions |
| B15| Access link seguro                                  | §F.A8/C6 — token nunca persiste |
| B16| Reconciliação fechada                               | §F.A12/C2/C10/C11 |
| B17| `inviteUser` correta                                | `admin-users-server-functions-v17.md` |
| B18| Auditoria com envelope full                         | §C.10 + §H trigger de mutation source guard |
| B19| Matriz role×action de Coordenação                   | `admin-users-role-baseline-v17.md` |
| B20| `extra_permissions_whitelist` completa              | §C.11 |
| B21| Policies (disabled sem SELECT, R1 exclusivo)        | §L |
| B22| Validações pós-migration                            | §R |

---

## 2. Contratos congelados (não negociáveis)

1. **Fonte autoritativa de role**: exclusivamente `public.user_roles`
   (UNIQUE(user_id)). Nunca em `user_profiles`.
2. **Histórico**: toda mudança grava linha em `public.user_role_history`
   (append-only). `user_roles` nunca sofre `DELETE`.
3. **Fluxo atômico de aceite**: trigger `AFTER INSERT ON auth.users` executa
   `admin_internal.consume_invitation()` que, em uma única transação:
   - localiza reserva `reserved` pelo `raw_user_meta_data->>'gdt_invitation_id'`;
   - marca reserva `completed`;
   - cria `user_profiles` com `status='pending'`, `created_by`, `invited_by`,
     `invited_at`, `invitation_id`;
   - cria `user_roles` com a role da reserva;
   - grava `user_audit_log` com action `user_invited`.
4. **A17 (`rpc_admin_user_finalize_first_access`)** só age em `auth.uid()` e
   exige, na mesma transação:
   - `auth.users.email_confirmed_at IS NOT NULL`;
   - `auth.users.encrypted_password <> ''`;
   - `auth.users.banned_until IS NULL OR banned_until <= now()`;
   - perfil `pending`;
   - role real em `user_roles`;
   - `first_access_admin_confirmed = true`;
   - marca `status='active'` + `first_access_completed_at=now()`;
   - no-op **somente** quando `status='active'` já e `first_access_completed_at`
     já preenchido.
5. **SECURITY DEFINER canônica** para toda RPC A*/C*/R*:
   - `OWNER TO postgres`;
   - `SET search_path = pg_catalog, public, admin_internal, pg_temp`;
   - `REVOKE EXECUTE ON FUNCTION <sig> FROM PUBLIC`;
   - `GRANT EXECUTE ON FUNCTION <sig> TO {authenticated|service_role}`
     conforme classe.
6. **Ator nunca inferido do `user_audit_log`**. Todo A* recebe `auth.uid()` e
   resolve `actor_profile_id` via `admin_internal.current_profile_id()`. Todo C*
   lê `actor_user_id`/`actor_profile_id` já persistidos na operação
   correspondente.
7. **`action_link` nunca entra em RPC PostgreSQL**. A server function armazena o
   fato ("gerado", timestamp, actor) via C6 sem transportar o link. O link é
   entregue diretamente à UI do admin invocador.
8. **Metadata de convite**: só `gdt_invitation_id` (obrigatório) e opcional
   `display_name`. C11 audita ambiguidade em `admin_internal.metadata_incidents`.

---

## 3. Inventário de objetos (v17)

### 3.1 Schemas
- `public` (dados operacionais).
- `admin_internal` (helpers, tabelas de suporte de reconciliação e incidentes;
  não exposto via PostgREST).

### 3.2 Tabelas em `public` (novas ou alteradas)
1. `user_profiles` (**colunas restauradas** — B5):
   `first_access_completed_at`, `first_access_admin_confirmed`, `created_by`,
   `invited_by`, `invited_at`, `invitation_id`, `last_invitation_id`,
   `status_changed_by`, `status_changed_at`, `status_change_reason`.
2. `user_roles` (**1:1** com `UNIQUE(user_id)` — B3).
3. `user_role_history` (append-only — B3).
4. `user_invitation_requests` (**reserva privada** — B11): id, email `CITEXT`,
   requested_role, admin_confirmed, requested_by_user_id, requested_by, reason,
   expires_at, attempts, completed_at, finished_at, state, supersedes_id,
   superseded_by_id + constraints terminais.
5. `user_status_change_ops` (B13).
6. `user_auth_pending_ops` (B13 — ban/unban).
7. `user_watchdog_ops` (B13).
8. `user_access_link_ops` (B13 — sem token).
9. `user_audit_log` (envelope full — B18).
10. `audit_action_registry` (registry global — B18).
11. `role_action_whitelist` (matriz — B19).
12. `extra_permissions_whitelist` (B20).

### 3.3 Tabelas em `admin_internal`
- `invitation_reconcile_ops`
- `metadata_incidents`
- `mutation_source_marker` (usada pelo guard `mutation_source_guard`).

### 3.4 Funções
- Helpers privados (`admin_internal.*`): `normalize_email`, `has_role`,
  `is_active_profile`, `current_profile_id`, `check_admin_active`,
  `lock_admin_pool`, `consume_invitation`, `registry_guard`,
  `mutation_source_guard`.
- 17 RPCs A*, 11 RPCs C*, 5 RPCs R* — sem alteração de arity vs. v16, com
  saneamento de semântica.

### 3.5 Triggers
- `trg_user_profiles_updated_at`, `trg_uta_updated_at` (preservados).
- `trg_audit_user_profile`, `trg_audit_uta` (preservados, com envelope full).
- `trg_registry_guard` em `user_audit_log` (após seed — B18).
- `trg_mutation_source_guard` em `user_audit_log` — bloqueia UPDATE/DELETE
  e INSERT sem marker interno (B18).
- `trg_on_auth_user_created` em `auth.users` (B2).

---

## 4. Matriz role × action (B19)

Coordenação **mantém** `manage_operational_areas` e **não** possui
`manage_service_groups`. Diff exato vs. checkpoint operacional homologado = ∅.
Ver `admin-users-role-baseline-v17.md` com o conjunto exato por role, não apenas
contagem.

---

## 5. Extra permissions whitelist (B20)

`manage_technicians`, `manage_downtime_codes`, `manage_service_groups` com
colunas `applies_to_roles TEXT[]` e `ui_actionable BOOLEAN`. Ver
`admin-users-extra-permissions-schema-v17.md`.

---

## 6. Policies (B21)

- `disabled` **sem** SELECT direto em nenhuma tabela administrativa.
- R1 (`rpc_get_my_access_state`) é a **única** superfície de bootstrap para
  qualquer status (pending/active/disabled) — retorna somente o próprio
  registro.
- Admin autorizado por `admin_internal.has_role(auth.uid(),'admin')
  AND admin_internal.is_active_profile(auth.uid())`.
- Nenhuma policy referencia `public.is_admin`/`public.is_management`.

---

## 7. Validações pós-migration (B22)

Executadas em §R do SQL, **bloqueantes** (RAISE EXCEPTION), não WARNING:
- Assinaturas exatas das 33 RPCs listadas por `pg_proc` com
  `pg_get_function_identity_arguments`.
- Owner postgres + search_path canônico para todas as A*/C*/R*.
- ACL: EXECUTE apenas em `{authenticated|service_role}` conforme classe.
- Registry: 100% das actions emitidas conhecidas antes do guard.
- Baselines críticos (technicians, raw_attendances, operational_visits,
  operational_areas) idênticos ao checkpoint.
- Cinco UUIDs homologados presentes.
- Probes reais: `SELECT 1 FROM public.routes LIMIT 1`,
  `SELECT 1 FROM public.route_waypoints LIMIT 1`,
  `SELECT 1 FROM public.raw_attendances LIMIT 1`.

Qualquer falha aborta a transação.

---

## 8. Rollback pré-uso

Idem v16, agora incluindo:
- `DROP TRIGGER trg_on_auth_user_created ON auth.users`;
- `DROP SCHEMA admin_internal CASCADE`;
- `DROP TABLE public.user_role_history` (e demais novas), na ordem inversa de
  FK.

---

## 9. O que **não** está no v17

- Nenhum arquivo em `supabase/migrations/`.
- Nenhuma alteração em `src/`.
- Nenhum INSERT/UPDATE/DELETE executado.
- Nenhuma tela nova.
- Nenhum token ou link armazenado.

Fim.
