-- Admin Essencial v1-r1 — Probes de pós-aplicação (NÃO executados).
-- Rodar cada bloco isoladamente após aplicar a migration, com um usuário
-- autenticado admin ativo (via app) para os cenários que exigem `auth.uid()`.

-- P1. Metadados das funções: existência, SECURITY DEFINER, search_path fechado.
SELECT p.proname,
       p.prosecdef                                                  AS security_definer,
       pg_get_function_result(p.oid)                                AS result_type,
       array_to_string(coalesce(p.proconfig, '{}'::text[]), ' | ')  AS proconfig
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN (
     'rpc_admin_essential_change_role',
     'rpc_admin_essential_disable_user',
     'rpc_admin_essential_reactivate_user'
   );

-- P2. Privilégios: PUBLIC/anon revogados, authenticated com EXECUTE.
SELECT r.routine_name, g.grantee, g.privilege_type
  FROM information_schema.routine_privileges g
  JOIN information_schema.routines r
    ON r.specific_name = g.specific_name
 WHERE r.routine_schema = 'public'
   AND r.routine_name LIKE 'rpc_admin_essential_%'
 ORDER BY r.routine_name, g.grantee;

-- P3. Motivo curto/inexistente é rejeitado (esperado: reason_length_invalid).
--     Rodar como admin ativo autenticado.
--   SELECT public.rpc_admin_essential_disable_user('<some-profile>'::uuid, 'ab');

-- P4. Não-admin é rejeitado (esperado: forbidden_actor). Rodar como usuário
--     não-admin ativo.

-- P5. Alvo inexistente (esperado: target_not_found).
--   SELECT public.rpc_admin_essential_disable_user(gen_random_uuid(), 'motivo teste');

-- P6. No-op change_role (esperado noop=true, reason_code='same_role'). Nenhum
--     registro adicional em user_audit_log com action='user_role_changed' para
--     o alvo desde o timestamp T0.
--   SELECT count(*) FROM public.user_audit_log
--    WHERE target_user_profile_id = '<alvo>'::uuid
--      AND action = 'user_role_changed'
--      AND created_at >= '<T0>'::timestamptz;

-- P7. No-op disable de já-disabled (esperado noop, reason_code='already_disabled').

-- P8. Reactivate de pending é bloqueado (esperado reactivate_transition_forbidden).

-- P9. Proteção do admin pool — auto-rebaixamento do último admin ativo é
--     bloqueado (esperado admin_pool_would_be_empty). Precondição:
--     SELECT count(*) FROM public.user_profiles
--      WHERE role='admin' AND status='active';  -- retorna 1

-- P10. Sucesso: change_role com transição válida grava linha em audit com
--      details.source='admin_users_essential_v1' e before/after.
--   SELECT details FROM public.user_audit_log
--    WHERE target_user_profile_id = '<alvo>'::uuid
--    ORDER BY created_at DESC LIMIT 1;

-- P11. has_role/is_admin/is_management continuam recusando status<>'active'
--      (auditado; nenhuma alteração feita). Confirmar assinatura.
SELECT p.proname, pg_get_functiondef(p.oid) AS body
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN ('has_role','is_admin','is_management');

-- P12. Concorrência (dois shells simultâneos): duas tentativas de rebaixar o
--      último admin devem serializar via advisory_lock(738001); pelo menos
--      uma deve falhar com admin_pool_would_be_empty.
