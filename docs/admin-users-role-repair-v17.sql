-- admin-users-role-repair-v17.sql
-- DOCUMENTO INERTE. Não referenciado por admin-users-migration-v17.sql.
-- Este script é apenas a base revisável para regularização eventual de
-- perfis Admin legados sem first_access_admin_confirmed. Requer autorização
-- explícita separada para execução.

DO $inert$
BEGIN
  RAISE EXCEPTION 'admin-users-role-repair-v17.sql é inerte. Não executar.';
END
$inert$;

-- Modelo (não preenchido):
--
-- UPDATE public.user_profiles
--    SET first_access_admin_confirmed = TRUE,
--        updated_at = now()
--  WHERE id = '<UUID DO PERFIL>'
--    AND EXISTS (SELECT 1 FROM public.user_roles r WHERE r.user_profile_id = user_profiles.id AND r.role = 'admin');
--
-- Cada regularização exige justificativa registrada em user_audit_log via
-- server function dedicada (não incluída no v17).

-- Fim.
