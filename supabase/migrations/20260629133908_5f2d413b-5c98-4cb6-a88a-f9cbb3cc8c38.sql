-- P1 — Revogar EXECUTE em SECURITY DEFINER funcs (autorizado)
-- Grupo A: revogar de anon e PUBLIC (defense-in-depth; sem uso por anon)
REVOKE EXECUTE ON FUNCTION public.can_see_technician(uuid, uuid)              FROM anon, PUBLIC;
REVOKE EXECUTE ON FUNCTION public.can_mutate_technician(uuid, uuid)           FROM anon, PUBLIC;
REVOKE EXECUTE ON FUNCTION public.has_role(uuid, text)                        FROM anon, PUBLIC;
REVOKE EXECUTE ON FUNCTION public.is_active_non_consulta(uuid)                FROM anon, PUBLIC;
REVOKE EXECUTE ON FUNCTION public.is_active_profile(uuid)                     FROM anon, PUBLIC;
REVOKE EXECUTE ON FUNCTION public.is_management(uuid)                         FROM anon, PUBLIC;
REVOKE EXECUTE ON FUNCTION public.fn_audit_user_profile_changes()             FROM anon, PUBLIC;
REVOKE EXECUTE ON FUNCTION public.fn_audit_user_technician_assignment()       FROM anon, PUBLIC;

-- Grupo B: revogar de authenticated apenas funções internas de trigger/auditoria
REVOKE EXECUTE ON FUNCTION public.fn_audit_user_profile_changes()             FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.fn_audit_user_technician_assignment()       FROM authenticated;

-- Grupo C: is_active_operator — confirmado sem uso em RLS, RPC, hooks, telas
REVOKE EXECUTE ON FUNCTION public.is_active_operator(uuid)                    FROM anon, PUBLIC, authenticated;