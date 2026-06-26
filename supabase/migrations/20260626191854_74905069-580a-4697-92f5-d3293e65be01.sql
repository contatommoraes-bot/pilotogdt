
-- 1) Retorna IDs de técnicos visíveis ao usuário logado
CREATE OR REPLACE FUNCTION public.my_visible_technician_ids()
RETURNS SETOF uuid
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role text;
  v_status text;
BEGIN
  SELECT role::text, status INTO v_role, v_status
  FROM public.user_profiles
  WHERE auth_user_id = auth.uid()
  LIMIT 1;

  IF v_role IS NULL OR v_status <> 'active' THEN
    RETURN;
  END IF;

  IF v_role IN ('admin', 'gerencia') THEN
    RETURN QUERY SELECT id FROM public.technicians;
    RETURN;
  END IF;

  RETURN QUERY
    SELECT uta.technician_id
    FROM public.user_technician_assignments uta
    JOIN public.user_profiles p ON p.id = uta.user_profile_id
    WHERE p.auth_user_id = auth.uid()
      AND p.status = 'active'
      AND uta.active = true;
END;
$$;

REVOKE ALL ON FUNCTION public.my_visible_technician_ids() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.my_visible_technician_ids() TO authenticated, service_role;

-- 2) Matriz de permissões por ação (server-side autoritativo)
-- Ações suportadas:
--   'import', 'consolidate', 'manage_base', 'fix_geo', 'retry_geocode',
--   'calculate_route', 'add_manual_stop', 'exclude_waypoint',
--   'edit_sequence', 'approve_route', 'reopen_route',
--   'manage_users', 'manage_teams'
CREATE OR REPLACE FUNCTION public.can_perform_action(_action text, _uid uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role text;
  v_status text;
BEGIN
  SELECT role::text, status INTO v_role, v_status
  FROM public.user_profiles
  WHERE auth_user_id = _uid
  LIMIT 1;

  IF v_role IS NULL OR v_status <> 'active' THEN
    RETURN false;
  END IF;

  IF v_role = 'admin' THEN
    RETURN true;
  END IF;

  -- Consulta: somente leitura
  IF v_role = 'consulta' THEN
    RETURN false;
  END IF;

  -- Gerência: ações operacionais; sem manage_users; pode reabrir
  IF v_role = 'gerencia' THEN
    RETURN _action IN (
      'import','consolidate','manage_base','fix_geo','retry_geocode',
      'calculate_route','add_manual_stop','exclude_waypoint','edit_sequence',
      'approve_route','reopen_route','manage_teams'
    );
  END IF;

  -- Coordenação: como gerência (sem manage_users); pode reabrir
  IF v_role = 'coordenacao' THEN
    RETURN _action IN (
      'import','consolidate','manage_base','fix_geo','retry_geocode',
      'calculate_route','add_manual_stop','exclude_waypoint','edit_sequence',
      'approve_route','reopen_route','manage_teams'
    );
  END IF;

  -- Supervisão (e legado 'supervisor'): operacional, sem reabrir, sem importar/consolidar
  IF v_role IN ('supervisao','supervisor') THEN
    RETURN _action IN (
      'manage_base','fix_geo','retry_geocode',
      'calculate_route','add_manual_stop','exclude_waypoint','edit_sequence',
      'approve_route'
    );
  END IF;

  RETURN false;
END;
$$;

REVOKE ALL ON FUNCTION public.can_perform_action(text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_perform_action(text, uuid) TO authenticated, service_role;
