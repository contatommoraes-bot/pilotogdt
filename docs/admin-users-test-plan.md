# admin-users-test-plan.md — plano de testes (vinculado ao SQL)

Convenção: cada teste referencia a seção do SQL que valida (`§X.Yn`).

## 1. Estrutura (§C, §D, §E)

- T1: as 6 tabelas novas existem, com colunas nas quantidades declaradas.
- T2: RLS habilitado nas 9 tabelas administrativas.
- T3: `user_profiles.deleted_at` **não** existe (§Q.4 lança se existir).

## 2. Policies (§K, §L)

- T4: as 4 policies antigas foram removidas (`pg_policies` não retorna).
- T5: as 12 policies novas existem.
- T6: `authenticated` sem admin/gerência **não** consegue SELECT em `user_invitation_requests`.
- T7: `disabled` **não** consegue SELECT em `user_roles` nem `user_extra_permissions`.

## 3. ACLs (§M, §N)

- T8: nenhum role possui INSERT/UPDATE/DELETE nas 9 tabelas.
- T9: `service_role` **não** tem GRANT EXECUTE nas 22 RPCs authenticated.
- T10: `authenticated` tem GRANT EXECUTE em R1, R2, R3, R4, R5 e nas 17 A*.

## 4. Bootstrap (§I.R1, §G.A17)

- T11: usuário `pending` chama R1 → `needs_first_access=true`.
- T12: T11 chama A17 → status vira `active`, R1 seguinte retorna `needs_first_access=false`.
- T13: usuário `disabled` chama R1 → `is_blocked=true`, `block_reason='profile_disabled'`.
- T14: `disabled` chama A17 → `RAISE 42501`.
- T15: A17 chamado em `active` → `{ok:true, noop:true}`, sem auditoria adicional.

## 5. Convite (§G.A1..A4, §H.C1..C3)

- T16: A1 cria reserva, incrementa `attempts=1`, emite `user_invite_started`.
- T17: A2 exige `status='pending_invite'`; emite `user_invite_sent`.
- T18: A3 em `failed` reabre para `pending_invite`; incrementa `attempts`.
- T19: A4 exige `reason>=3`; move para `abandon_pending`; emite `access_link_abandon_requested`.
- T20: C3 exige `status='abandon_pending'`; emite terminal `access_link_abandoned`.
- T21: C1 com outcome=`auth_not_found`: verifica `auth.users` diretamente. Se existir, `RAISE 40001`.

## 6. Reconciliação (§G.A12, §H.C2, §H.C10, §H.C11)

- T22: A12 cria `invitation_reconcile_ops` com `actor_user_id=auth.uid()`, `purpose='manual_recovery'`.
- T23: C10 cria op com `actor_user_id=user_invitation_requests.requested_by_user_id`.
- T24: C2 rejeita se `paginated_complete=false` para outcome `auth_not_found`.
- T25: C2 rejeita se `auth.users` retornar linha para `auth_not_found` (`RAISE 40001`).
- T26: C2 em outcomes `reservation_without_auth` / `expired` **não** referencia `v_auth.raw_user_meta_data`.
- T27: C11 primeira chamada emite `invitation_ambiguous_metadata`; segunda chamada idêntica não emite.

## 7. Role/status (§G.A5, §G.A6)

- T28: A5 sem reason → falha. Com reason ≥3 → atualiza `user_profiles.role` e substitui `user_roles`.
- T29: A6 emite `status_change_requested` (auth); trigger `fn_audit_user_profile_changes` emite `profile_status_changed`.

## 8. Extras (§G.A10, §G.A11)

- T30: A10 rejeita permission fora de `extra_permissions_whitelist`.
- T31: A10 idempotente via `ON CONFLICT DO UPDATE`.
- T32: A11 no-op se já `active=false`.

## 9. Abandonos start/confirm (§G.A7/A9/A13/A14, §H.C5/C7/C8/C9)

- T33..T36: para cada dupla, a RPC authenticated emite `_abandon_requested` e a RPC service_role emite `_abandoned`. Nenhuma auth RPC emite terminal.

## 10. Whitelist (§O)

- T37: `SELECT role, count(*) FROM role_action_whitelist GROUP BY role` = {admin:17, gerencia:16, coordenacao:13, supervisao:8, supervisor:8}.
- T38: `consulta` retorna 0 linhas.
- T39: A1..A17 **não** aparecem em `role_action_whitelist`.

## 11. Registry (§O, §Q.1)

- T40: `SELECT DISTINCT action FROM user_audit_log EXCEPT SELECT action FROM audit_action_registry` = 0 linhas.
- T41: tentar INSERT em `user_audit_log` com action inexistente → `RAISE 23514`.
- T42: guard só é anexado após seed (verificar `pg_trigger.tgcreated_at`).

## 12. Baselines (§Q.3)

- T43: contagens de `technicians`, `raw_attendances`, `operational_visits` inalteradas.

## 13. Inventário de RPCs (§Q.2)

- T44: `SELECT count(*) FROM pg_proc WHERE proname LIKE 'rpc_%' AND ...` >= 33.

## 14. Concorrência

- T45: duas chamadas simultâneas de A17 pelo mesmo usuário — advisory lock serializa; apenas uma emite auditoria não-noop.
- T46: A6 concorrente com C4 no mesmo perfil — `FOR UPDATE` serializa.

## 15. Rollback

- T47: script inverso (§18 do plano) roda em base pós-v16 sem uso real e retorna aos ACLs/policies originais.

Fim.
