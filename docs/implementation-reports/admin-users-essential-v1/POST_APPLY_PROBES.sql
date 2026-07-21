-- Admin Essencial v1-r2 — Probes pós-aplicação (NÃO executar agora).
--
-- Estes probes devem ser rodados APÓS a aplicação autorizada da migration
-- documental `20260721120000_admin_essential_v1_rpcs.sql`. Nesta rodada
-- NENHUM comando abaixo foi executado.
--
-- Convenções:
--   * "Sessão A" e "Sessão B" = duas conexões distintas ao Postgres,
--     ambas autenticadas como um admin ativo (a menos que o probe diga
--     o contrário). Em Supabase, use dois clients com JWT do mesmo
--     admin (ou dois admins distintos, quando indicado).
--   * `<A_UUID>`, `<B_UUID>`, `<TARGET_UUID>`, `<PENDING_UUID>` etc.
--     são `user_profiles.id` reais no ambiente de teste.
--   * "Verificação final" é uma consulta somente-leitura que confirma o
--     resultado no estado consolidado.

-- ============================================================================
-- P1. EXECUTE granted only to authenticated; not to anon/PUBLIC/service_role*
-- ============================================================================
-- Executar como superuser/postgres. PostgreSQL não representa PUBLIC como uma
-- linha em pg_roles: PUBLIC é um pseudo-grantee. Portanto:
--   * verificamos privilégios reais por role via has_function_privilege() e
--     information_schema.routine_privileges;
--   * detectamos GRANT ... TO PUBLIC olhando aclexplode(pg_proc.proacl) — uma
--     entrada com grantee=0 significa PUBLIC.

-- P1.a — has_function_privilege por role nomeada (anon, authenticated,
-- service_role). service_role é opcional para este contrato — a migration
-- concede EXECUTE apenas a authenticated.
SELECT
  p.proname,
  r.rolname                                              AS grantee,
  has_function_privilege(r.oid, p.oid, 'EXECUTE')        AS can_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
CROSS JOIN (
  SELECT oid, rolname FROM pg_roles
   WHERE rolname IN ('anon','authenticated','service_role')
) r
WHERE n.nspname = 'public'
  AND p.proname IN (
    'rpc_admin_essential_change_role',
    'rpc_admin_essential_disable_user',
    'rpc_admin_essential_reactivate_user'
  )
ORDER BY p.proname, r.rolname;
-- Esperado: authenticated=true nas três; anon=false nas três.
-- service_role pode ser true por herança/ownership; o contrato só exige
-- authenticated=true e anon=false.

-- P1.b — cruzar com information_schema.routine_privileges (view canônica).
SELECT routine_schema, routine_name, grantee, privilege_type
FROM information_schema.routine_privileges
WHERE routine_schema = 'public'
  AND routine_name IN (
    'rpc_admin_essential_change_role',
    'rpc_admin_essential_disable_user',
    'rpc_admin_essential_reactivate_user'
  )
ORDER BY routine_name, grantee;
-- Esperado: linhas com grantee='authenticated' e privilege_type='EXECUTE';
-- nenhuma linha com grantee='anon' ou grantee='PUBLIC'.

-- P1.c — GRANT explícito a PUBLIC via aclexplode (grantee=0 == PUBLIC).
SELECT p.proname,
       acl.grantee                                       AS grantee_oid,
       COALESCE(r.rolname, '(PUBLIC)')                   AS grantee_name,
       acl.privilege_type
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl, '{}'::aclitem[])) AS acl
LEFT JOIN pg_roles r ON r.oid = acl.grantee
WHERE n.nspname = 'public'
  AND p.proname IN (
    'rpc_admin_essential_change_role',
    'rpc_admin_essential_disable_user',
    'rpc_admin_essential_reactivate_user'
  )
  AND acl.privilege_type = 'EXECUTE'
  AND acl.grantee = 0
ORDER BY p.proname;
-- Esperado: 0 linhas (nenhum GRANT EXECUTE ... TO PUBLIC).


-- ============================================================================
-- P2. NO-OP sem auditoria — same_role
-- ============================================================================
-- Precondição: <TARGET_UUID> é 'coordenacao' ativo e o ator é admin ativo.
-- Sessão A:
--   SELECT public.rpc_admin_essential_change_role(
--     '<TARGET_UUID>'::uuid, 'coordenacao', 'noop probe'
--   );
-- Esperado (JSON): { ok:true, noop:true, reason_code:'same_role',
--                     target_profile_id:'<TARGET_UUID>', before:null, after:null }
-- Verificação final:
SELECT count(*) AS audit_rows
FROM public.user_audit_log
WHERE action = 'user_role_changed'
  AND target_user_profile_id = '<TARGET_UUID>'
  AND details->>'reason' = 'noop probe';
-- Esperado: 0 (no-op não gera auditoria).

-- ============================================================================
-- P3. NO-OP sem auditoria — already_disabled / already_active
-- ============================================================================
-- Precondição: <TARGET_UUID> já está 'disabled'.
-- Sessão A:
--   SELECT public.rpc_admin_essential_disable_user('<TARGET_UUID>'::uuid, 'noop disable');
-- Esperado: noop=true, reason_code='already_disabled'.
--
-- Precondição: <TARGET_UUID> já está 'active'.
-- Sessão A:
--   SELECT public.rpc_admin_essential_reactivate_user('<TARGET_UUID>'::uuid, 'noop reactivate');
-- Esperado: noop=true, reason_code='already_active'.
--
-- Verificação final (nenhuma auditoria adicional gerada para os no-ops):
SELECT count(*) FROM public.user_audit_log
WHERE details->>'reason' IN ('noop disable','noop reactivate');
-- Esperado: 0.

-- ============================================================================
-- P4. pending → active proibido por reactivate
-- ============================================================================
-- Precondição: <PENDING_UUID> está com status='pending'.
-- Sessão A:
--   SELECT public.rpc_admin_essential_reactivate_user('<PENDING_UUID>'::uuid, 'promover pending');
-- Esperado: RAISE EXCEPTION 'reactivate_transition_forbidden' (SQLSTATE 22023).
-- Verificação final:
SELECT status FROM public.user_profiles WHERE id = '<PENDING_UUID>';
-- Esperado: 'pending' (inalterado).

-- ============================================================================
-- P5. Último admin ativo — proteção do Admin Pool
-- ============================================================================
-- Precondição: exatamente 1 admin ativo no banco; <TARGET_UUID> = esse admin.
-- Sessão A (change_role):
--   SELECT public.rpc_admin_essential_change_role('<TARGET_UUID>'::uuid, 'gerencia', 'demote last admin');
-- Esperado: RAISE EXCEPTION 'admin_pool_would_be_empty' (SQLSTATE P0001).
-- Sessão A (disable):
--   SELECT public.rpc_admin_essential_disable_user('<TARGET_UUID>'::uuid, 'disable last admin');
-- Esperado: RAISE EXCEPTION 'admin_pool_would_be_empty' (SQLSTATE P0001).
-- Verificação final:
SELECT role, status FROM public.user_profiles WHERE id = '<TARGET_UUID>';
-- Esperado: role='admin', status='active' (inalterado).

-- ============================================================================
-- P6. Duas remoções concorrentes de administradores
-- ============================================================================
-- Precondição: exatamente 2 admins ativos: <TARGET_A_UUID> e <TARGET_B_UUID>.
-- Ator: dois admins ativos distintos, cada um em sua sessão.
-- Sessão A: BEGIN;
--            SELECT public.rpc_admin_essential_disable_user('<TARGET_A_UUID>'::uuid, 'concurrent A');
--           -- não commitar imediatamente
-- Sessão B: BEGIN;
--            SELECT public.rpc_admin_essential_disable_user('<TARGET_B_UUID>'::uuid, 'concurrent B');
-- Comportamento esperado:
--   Uma das sessões obtém o advisory lock primeiro e disable seu alvo;
--   a outra aguarda; quando prossegue, contagem de admins ativos = 1;
--   como o alvo dela é o último admin ativo restante, deve abortar com
--   'admin_pool_would_be_empty'.
-- Commit da primeira sessão; a segunda transação encerra com erro.
-- Verificação final:
SELECT count(*) FROM public.user_profiles
WHERE role = 'admin' AND status = 'active';
-- Esperado: 1.

-- ============================================================================
-- P7. Ator desativado enquanto aguardava o advisory lock (três sessões)
-- ============================================================================
-- ATENÇÃO: executar SOMENTE contra um usuário de teste controlado, criado
-- previamente para este roteiro. Nunca contra um administrador produtivo
-- real. A "Sessão H" abaixo é uma conexão administrativa direta (psql como
-- superuser/postgres owner das tabelas), usada para segurar o advisory lock
-- 738001 e para desativar o ator de teste sob controle.
--
-- Precondição:
--   * Existem >= 2 admins ativos: <ATOR_A_UUID> (usuário de teste) e ao menos
--     outro admin ativo, de modo que desativar ATOR_A NÃO acione a proteção
--     admin_pool_would_be_empty.
--   * <TARGET_UUID> é um alvo qualquer com role diferente do destino da
--     chamada da Sessão A, para que essa chamada não seja no-op.
--   * Sessão A está autenticada como ATOR_A (JWT do ator admin ativo).
--   * Sessão H é uma conexão administrativa direta ao Postgres.
--
-- Passos:
--
-- Sessão H (segurar o lock global do Admin Pool):
--   BEGIN;
--   SELECT pg_advisory_xact_lock(738001);
--   -- Manter a transação ABERTA (não commitar ainda).
--
-- Sessão A (ator admin ativo, via JWT):
--   SELECT public.rpc_admin_essential_change_role(
--     '<TARGET_UUID>'::uuid, 'coordenacao', 'wait on lock while being disabled'
--   );
--   -- Esta chamada valida parâmetros e, no passo (2), tenta
--   -- pg_advisory_xact_lock(738001); ficará bloqueada aguardando Sessão H.
--
-- Sessão H (ainda na mesma transação administrativa; desativa ATOR_A):
--   UPDATE public.user_profiles
--      SET status = 'disabled', updated_at = now()
--    WHERE id = '<ATOR_A_UUID>';
--   COMMIT;   -- libera o advisory lock 738001.
--
-- Sessão A (retoma automaticamente ao obter o lock):
--   Passo (3) faz SELECT ... FOR UPDATE do ator; passo (4) revalida
--   status='active' AND role='admin'. Como o status agora é 'disabled',
--   deve abortar com:
--     RAISE EXCEPTION 'forbidden_actor'  (SQLSTATE 42501).
--
-- Restauração (obrigatória — Sessão H, nova transação):
--   UPDATE public.user_profiles
--      SET status = 'active', updated_at = now()
--    WHERE id = '<ATOR_A_UUID>';
--
-- Verificação final (somente-leitura):
SELECT id, role, status FROM public.user_profiles WHERE id = '<ATOR_A_UUID>';
-- Esperado após restauração: role='admin', status='active'.
SELECT count(*) FROM public.user_audit_log
WHERE actor_user_id = (SELECT auth_user_id FROM public.user_profiles WHERE id = '<ATOR_A_UUID>')
  AND details->>'reason' = 'wait on lock while being disabled';
-- Esperado: 0 (a chamada abortou antes do INSERT de auditoria).

-- ============================================================================
-- P8. Falha forçada no INSERT da auditoria com rollback do UPDATE
-- ============================================================================
-- Este probe simula falha de auditoria e verifica atomicidade.
--
-- Precondição (obrigatória para NÃO cair em no-op antes do INSERT):
--   * <TARGET_UUID> existe, status='active';
--   * A role atual de <TARGET_UUID> É DIFERENTE da role de destino usada na
--     chamada abaixo ('gerencia'). Caso contrário, a RPC retorna
--     reason_code='same_role' ANTES de tentar auditar, e o probe não exercita
--     o rollback.
--
-- Consulta de precondição (ajustar destino se a role atual for 'gerencia'):
SELECT id, role FROM public.user_profiles WHERE id = '<TARGET_UUID>';
-- Se role='gerencia', trocar 'gerencia' por outra role atribuível
-- ('coordenacao' ou 'supervisao') em TODAS as ocorrências abaixo.
--
-- Passos (opção (a) — trigger BEFORE INSERT):
--   BEGIN;
--   CREATE OR REPLACE FUNCTION _probe_fail() RETURNS trigger
--     LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'audit_probe_fail'; END $$;
--   CREATE TRIGGER _probe_fail_trg BEFORE INSERT ON public.user_audit_log
--     FOR EACH ROW EXECUTE FUNCTION _probe_fail();
--   SAVEPOINT s;
--   SELECT public.rpc_admin_essential_change_role(
--     '<TARGET_UUID>'::uuid, 'gerencia', 'audit rollback probe'
--   );
--   -- esperado: erro 'audit_probe_fail'; ROLLBACK TO SAVEPOINT s.
--   DROP TRIGGER _probe_fail_trg ON public.user_audit_log;
--   DROP FUNCTION _probe_fail();
--   COMMIT;
--
-- Verificação final:
SELECT role FROM public.user_profiles WHERE id = '<TARGET_UUID>';
-- Esperado: role inalterada (o UPDATE foi revertido junto com o INSERT).
SELECT count(*) FROM public.user_audit_log
WHERE target_user_profile_id = '<TARGET_UUID>'
  AND details->>'reason' = 'audit rollback probe';
-- Esperado: 0.

-- ============================================================================
-- P9. anon não consegue chamar as RPCs
-- ============================================================================
-- Executar via cliente HTTP usando a chave anon (sem JWT autenticado).
-- Esperado: PostgREST retorna 403/permission denied para as três RPCs.
-- Comando SQL equivalente (executado com SET ROLE anon):
--   SET LOCAL ROLE anon;
--   SELECT public.rpc_admin_essential_change_role(NULL, 'gerencia', 'x');
-- Esperado: ERROR: permission denied for function rpc_admin_essential_change_role.
-- Verificação final (grants):
SELECT proname,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_can_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname='public'
  AND proname IN (
    'rpc_admin_essential_change_role',
    'rpc_admin_essential_disable_user',
    'rpc_admin_essential_reactivate_user'
  );
-- Esperado: anon_can_execute = false para as três.
