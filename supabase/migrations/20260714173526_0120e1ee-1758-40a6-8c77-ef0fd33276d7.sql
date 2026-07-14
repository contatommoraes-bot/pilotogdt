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
  v_coord jsonb;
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

  SELECT to_jsonb(x) INTO v_coord
  FROM (
    SELECT up.id, up.full_name, up.email, up.role::text AS role, up.status
      FROM public.technicians t
      JOIN public.user_profiles up ON up.id = t.coordinator_profile_id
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
    'coordinator', v_coord,
    'access', v_access
  );
END;
$function$;