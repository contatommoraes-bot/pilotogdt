
-- 1) Ajustar can_perform_action para permitir 'view_technicians' também para supervisao/supervisor.
--    Escopo continua sendo aplicado pela política RLS e por can_see_technician.
CREATE OR REPLACE FUNCTION public.can_perform_action(_action text, _uid uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE v_role text; v_status text;
BEGIN
  SELECT role::text, status INTO v_role, v_status
    FROM public.user_profiles WHERE auth_user_id = _uid LIMIT 1;
  IF v_role IS NULL OR v_status <> 'active' THEN RETURN false; END IF;
  IF v_role = 'admin' THEN RETURN true; END IF;
  IF v_role = 'consulta' THEN RETURN false; END IF;

  IF _action = 'manage_downtime_codes' THEN
    IF v_role = 'gerencia' THEN RETURN true; END IF;
    RETURN public.user_has_extra_permission(_uid, 'manage_downtime_codes');
  END IF;

  IF _action = 'manage_service_groups' THEN
    IF v_role = 'gerencia' THEN RETURN true; END IF;
    RETURN public.user_has_extra_permission(_uid, 'manage_service_groups');
  END IF;

  IF _action = 'view_technicians' THEN
    -- Supervisao/supervisor podem visualizar, mas verão somente os
    -- técnicos com vínculo ativo em user_technician_assignments
    -- (aplicado por can_see_technician / RLS). Modo somente leitura
    -- é garantido por manage_technicians permanecer negado.
    RETURN v_role IN ('gerencia','coordenacao','supervisao','supervisor');
  END IF;

  IF _action = 'manage_technicians' THEN
    IF v_role = 'gerencia' THEN RETURN true; END IF;
    IF v_role = 'coordenacao' THEN
      RETURN admin_internal.can_use_extra_permission(_uid, 'manage_technicians');
    END IF;
    RETURN false; -- supervisao/supervisor rejeitados mesmo com extra
  END IF;

  IF v_role = 'gerencia' THEN
    RETURN _action IN ('import','consolidate','manage_base','fix_geo','retry_geocode','calculate_route','add_manual_stop','exclude_waypoint','edit_sequence','approve_route','reopen_route','manage_teams','manage_operational_areas');
  END IF;
  IF v_role = 'coordenacao' THEN
    RETURN _action IN ('import','consolidate','manage_base','fix_geo','retry_geocode','calculate_route','add_manual_stop','exclude_waypoint','edit_sequence','approve_route','reopen_route','manage_teams','manage_operational_areas');
  END IF;
  IF v_role IN ('supervisao','supervisor') THEN
    RETURN _action IN ('manage_base','fix_geo','retry_geocode','calculate_route','add_manual_stop','exclude_waypoint','edit_sequence','approve_route');
  END IF;

  RETURN false;
END;
$function$;

-- 2) RPC para expor, na tela de Técnicos (Admin), o supervisor responsável (0..1)
--    e os supervisores com acesso (N via user_technician_assignments).
--    Restrito a quem já pode enxergar o técnico (RLS/can_see_technician) ou gestão.
CREATE OR REPLACE FUNCTION public.rpc_technician_access_info(_technician_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_can boolean;
  v_resp jsonb;
  v_access jsonb;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.is_active_profile(v_uid) THEN RAISE EXCEPTION 'Perfil inativo.'; END IF;

  v_can := public.is_management(v_uid) OR public.can_see_technician(v_uid, _technician_id);
  IF NOT v_can THEN
    RAISE EXCEPTION 'Sem acesso ao técnico solicitado.';
  END IF;

  SELECT to_jsonb(x) INTO v_resp
  FROM (
    SELECT up.id, up.full_name, up.email, up.role::text AS role, up.status
      FROM public.technicians t
      JOIN public.user_profiles up ON up.id = t.supervisor_profile_id
     WHERE t.id = _technician_id
  ) x;

  SELECT COALESCE(jsonb_agg(y ORDER BY y->>'full_name'), '[]'::jsonb) INTO v_access
  FROM (
    SELECT jsonb_build_object(
      'id', up.id,
      'full_name', up.full_name,
      'email', up.email,
      'role', up.role::text,
      'status', up.status,
      'assigned_at', uta.created_at
    ) AS y
    FROM public.user_technician_assignments uta
    JOIN public.user_profiles up ON up.id = uta.user_profile_id
    WHERE uta.technician_id = _technician_id
      AND uta.active = true
      AND up.role::text IN ('supervisao','supervisor','coordenacao','gerencia','admin')
  ) z;

  RETURN jsonb_build_object(
    'responsible', v_resp,
    'access', v_access
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_technician_access_info(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.rpc_technician_access_info(uuid) TO authenticated;
