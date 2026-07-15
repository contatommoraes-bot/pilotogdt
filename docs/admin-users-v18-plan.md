# Plano Técnico v18 — Admin / Usuários, Perfis e Permissões

**Status:** documento para revisão. **Nada aprovado, nada executado.**
**Escopo:** substitui integralmente v1..v17. Nenhuma semântica é herdada.
**Formato:** pacote inerte sob `docs/`, entregue em ZIP para revisão por diff.

O v18 é reconstruído sobre os **25 bloqueadores** enumerados na revisão do v17.
A migration `docs/admin-users-migration-v18.sql` é **integral** (SQL final,
sem placeholders, sem trechos futuros, sem seeds externos): contém corpos
exatos de A1–A17, C1–C11 e R1–R5, todos os seeds, todos os ALTER TABLE de
migração de schema, todos os triggers, todas as policies e a verificação
final das 33 assinaturas exatas.

## Mapa dos 25 bloqueadores → região do SQL v18

| B# | Assunto | Seção do SQL v18 |
|----|---------|------------------|
| B1 | Migration integral (33 RPCs) | §F.A1..§F.A17, §G.C1..§G.C11, §I.R1..§I.R5 |
| B2 | Corpos exatos inline | §F, §G, §I |
| B3 | ALTER TABLE de `user_roles` + preflight | §C.2 |
| B4 | `user_roles` 1:1, histórico, espelho, sem DELETE | §C.2, §C.3, §J trigger `mirror_user_profiles_role` |
| B5 | `admin_internal.user_invitation_requests` completa | §C.4 (movida de public) |
| B6 | A1 saneada (sem `consulta`, reason, confirm admin) | §F.A1 |
| B7 | Cast tolerante de `gdt_invitation_id` | §H trigger `on_auth_user_created` |
| B8 | Verificação de expiração/e-mail; attempts reais | §H `admin_internal.consume_invitation` |
| B9 | A17 exige `first_access_admin_confirmed` só para Admin | §F.A17 |
| B10 | A5 completa (KEY_ADMIN_POOL, invariantes, mirror, extras) | §F.A5 |
| B11 | Ops redesenhadas (status/auth/watchdog/access-link) | §C.5..§C.9 |
| B12 | Server functions completas | `admin-users-server-functions-v18.md` |
| B13 | OWNER/search_path/ACL apenas nas 33 RPCs deste bloco | §Q (loop restrito à lista literal) |
| B14 | Sem `GRANT ALL TO service_role` | §M (REVOKE ALL + GRANT SELECT explícito) |
| B15 | 16 actions históricas reais no registry | §O.1 seed literal |
| B16 | Trigger histórico adapta `mark_mutation_source` antes do guard | §Q.1 ordem: adaptar `trg_audit_user_profile` → seed registry → anexar guards |
| B17 | Envelope de auditoria validado (tamanho/profundidade/autoria/target) | §J função `registry_guard` |
| B18 | Matriz congelada Admin 17 / Ger 16 / Coord 13 / Sup 8 / SupLeg 8 / Cons 0 | §O.2 seed literal com CTE `VALUES` |
| B19 | INSERTs integrais de `role_action_whitelist` | §O.2 |
| B20 | `extra_permissions_whitelist` só coordenação; só `manage_technicians` UI-actionable | §O.3 |
| B21 | `can_perform_action` (role autoritativa + status + whitelist + extras) | §J função pública |
| B22 | Policies alinhadas; R1 na migration; admin ativo + first_access_admin_confirmed | §L + §I.R1 |
| B23 | Cinco UUIDs homologados testados literalmente | §R probes |
| B24 | Sete baselines congelados (incluindo assignments=98, addresses=4.846, distinct hash=8.930) | §R.baselines |
| B25 | Verificação das 33 assinaturas exatas dentro da migration | §R.signatures |

## Contratos congelados

Idênticos ao v17 em intenção, endurecidos em execução:

1. Fonte autoritativa de role: `public.user_roles` (UNIQUE `user_id`).
2. Espelho `user_profiles.role` mantido por trigger `mirror_user_profiles_role`
   AFTER INSERT/UPDATE em `user_roles`. Nunca escrever direto no espelho.
3. Nunca `DELETE FROM user_roles`; A5 usa UPDATE + `user_role_history`.
4. Reserva de convite em `admin_internal.user_invitation_requests` (privada
   do PostgREST). Chaves de idempotência + supersede de reservas expiradas.
5. Cast de `raw_user_meta_data->>'gdt_invitation_id'` protegido por `SAFE_UUID`
   helper (retorna NULL se inválido). Trigger nunca aborta INSERT em auth.users.
6. A17 exige `first_access_admin_confirmed` **apenas** quando a role real for
   `admin`. Para não-admin, a flag é ignorada.
7. Todo A5 executa `admin_internal.lock_admin_pool()` antes de qualquer row lock.
8. `service_role` recebe apenas `GRANT SELECT` (mais `EXECUTE` explícito nas
   funções C*). Nunca `GRANT ALL`.
9. Registry cobre exatamente 16 actions históricas + 21 novas = 37 actions.
10. Envelope de auditoria: `{reason, before, after, changed_fields}` obrigatório;
    tamanho ≤ 10KB serializado; profundidade ≤ 6; autoria via
    `admin_internal.current_profile_id()`; target obrigatório para ações que
    mutam terceiros.

## Inventário completo do v18

Idêntico ao v17, com correções: 12 tabelas em `public`, 4 em `admin_internal`,
33 RPCs (17 A + 11 C + 5 R), 6 triggers, 6 policies base + 12 policies por
tabela derivada, 3 seeds (registry, role_action_whitelist,
extra_permissions_whitelist).

## O que **não** está no v18

- Nenhum arquivo em `supabase/migrations/`.
- Nenhuma alteração em `src/`.
- Nenhum INSERT/UPDATE/DELETE executado.
- Nenhuma tela nova.

Fim.

---

## Revisão r2 — Emendas ao v18

Este documento é emendado in-place pela revisão r2, sem reconstrução. As 26 correções da revisão r2 estão detalhadas em `admin-users-migration-v18.sql` §S (linhas 2057+) e neste bloco.

### Mapa r2 (26 bloqueadores → arquivos)

| r2 | Assunto | Arquivo(s) |
|----|---------|------------|
| S1 | UUIDs reais das 5 rotas homologadas | migration-v18.sql §R (l.1932–1939) |
| S2 | Server functions em TypeScript integral | server-functions-v18.ts (novo) |
| S3 | UNIQUE user_roles bloqueia deploy | migration-v18.sql §S3 |
| S4 | REVOKE DELETE em user_roles | migration-v18.sql §S4 |
| S5 | Convite: apenas admin/gerencia/coordenacao/supervisao | migration §S5, server-functions.ts |
| S6 | confirm_admin_change → first_access_admin_confirmed | migration §S6 |
| S7 | pg_advisory_xact_lock(738001) | migration §S7 |
| S8 | Ordem locks A17 | migration §S8 |
| S9 | metadata_incidents multi-ocorrência | migration §S9 |
| S10 | post_invite_start endurecido | migration §S10 |
| S11 | Status ↔ Auth assimétrico | migration §S11, server-functions.ts |
| S12 | Attempts com IDs, retries, timeout | migration §S12 |
| S13 | service_role sem DML | migration §S13, acl-snapshot-v18.md |
| S14 | REVOKE por assinatura antes de GRANT | migration §S14 |
| S15 | Policies alinhadas + R1 único bootstrap | migration §S15, policies-snapshot-v18.md |
| S16 | actor_user_id e actor_profile_id sempre | migration §S16 |
| S17 | Registry com 38 actions reais | migration §S17, audit-registry-preview-v18.md |
| S18 | Adaptação de trg_audit_uta_fn e demais | migration §S18, triggers-audit-v18.md |
| S19 | Mutation-source guards nas tabelas-fonte | migration §S19 |
| S20 | envelope_valid completo | migration §S20 |
| S21 | Coordenação sem manage_technicians / manage_downtime_codes na whitelist | migration §S21, role-baseline-v18.md, extra-permissions-schema-v18.md |
| S22 | Reserva com constraints terminais | migration §S22 |
| S23 | Access link endurecido, sem persistência | migration §S23, server-functions-v18.ts |
| S24 | Reconciliação real de convite | migration §S24, server-functions-v18.ts |
| S25 | Conclusões verificam Auth real | migration §S25 |
| S26 | §R endurecido com assinaturas exatas | migration §S26 |

### Contagens atualizadas (r2)

- Registry: 38 actions (não 37).
- role_action_whitelist: admin=17, gerencia=16, **coordenacao=11** (era 13; -2 movidas para extras), supervisao=8, supervisor=8, consulta=0.
- extra_permissions_whitelist: 3 permissões, apenas manage_technicians ui_actionable=TRUE. Coordenação também recebe manage_downtime_codes por extra.
