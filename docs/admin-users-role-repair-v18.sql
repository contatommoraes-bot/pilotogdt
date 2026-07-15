-- =============================================================================
-- admin-users-role-repair-v18.sql
-- Script INERTE e ISOLADO. Não referenciado por admin-users-migration-v18.sql.
--
-- Uso previsto: dedup histórico de user_roles antes de aplicar UNIQUE(user_id).
-- Documento apenas. Nenhuma execução autorizada.
-- =============================================================================

DO $guard$
BEGIN
  IF current_setting('gdt.v18_repair_authorized', true) IS DISTINCT FROM 'yes' THEN
    RAISE EXCEPTION 'admin-users-role-repair-v18.sql é inerte. Execução não autorizada.';
  END IF;
END
$guard$;

-- Passo 1: identificar duplicatas por user_id, mantendo MAX(granted_at)
WITH ranked AS (
  SELECT id, user_id, granted_at,
         row_number() OVER (PARTITION BY user_id ORDER BY granted_at DESC, id) AS rn
    FROM public.user_roles
)
SELECT id, user_id, granted_at
  FROM ranked WHERE rn > 1
 ORDER BY user_id, granted_at DESC;

-- Passo 2 (comentado — executar apenas com aprovação):
-- DELETE FROM public.user_roles WHERE id IN (
--   SELECT id FROM (
--     SELECT id, row_number() OVER (PARTITION BY user_id ORDER BY granted_at DESC, id) AS rn
--       FROM public.user_roles
--   ) t WHERE rn > 1
-- );
-- Após dedup: ALTER TABLE public.user_roles ADD CONSTRAINT user_roles_user_id_key UNIQUE (user_id);

-- Fim.
