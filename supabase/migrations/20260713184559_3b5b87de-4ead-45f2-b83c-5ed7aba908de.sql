
-- 1) Add manage_operational_areas to can_perform_action (aditivo)
CREATE OR REPLACE FUNCTION public.can_perform_action(_action text, _uid uuid DEFAULT auth.uid())
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

  IF v_role = 'consulta' THEN
    RETURN false;
  END IF;

  IF v_role = 'gerencia' THEN
    RETURN _action IN (
      'import','consolidate','manage_base','fix_geo','retry_geocode',
      'calculate_route','add_manual_stop','exclude_waypoint','edit_sequence',
      'approve_route','reopen_route','manage_teams','manage_operational_areas'
    );
  END IF;

  IF v_role = 'coordenacao' THEN
    RETURN _action IN (
      'import','consolidate','manage_base','fix_geo','retry_geocode',
      'calculate_route','add_manual_stop','exclude_waypoint','edit_sequence',
      'approve_route','reopen_route','manage_teams','manage_operational_areas'
    );
  END IF;

  IF v_role IN ('supervisao','supervisor') THEN
    RETURN _action IN (
      'manage_base','fix_geo','retry_geocode',
      'calculate_route','add_manual_stop','exclude_waypoint','edit_sequence',
      'approve_route'
    );
  END IF;

  RETURN false;
END;
$function$;

-- 2) Add target_operational_area_id to user_audit_log
ALTER TABLE public.user_audit_log
  ADD COLUMN IF NOT EXISTS target_operational_area_id uuid
  REFERENCES public.operational_areas(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_user_audit_log_target_op_area
  ON public.user_audit_log(target_operational_area_id);

-- 3) RPC helpers with atomic audit

-- 3a) CREATE
CREATE OR REPLACE FUNCTION public.rpc_operational_area_create(
  _name text,
  _city text,
  _state text,
  _lat_min double precision,
  _lat_max double precision,
  _lng_min double precision,
  _lng_max double precision,
  _reason text
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_id uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.can_perform_action('manage_operational_areas', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar áreas operacionais.';
  END IF;
  IF _reason IS NULL OR btrim(_reason) = '' THEN
    RAISE EXCEPTION 'Motivo é obrigatório.';
  END IF;
  IF _lat_min IS NULL OR _lat_max IS NULL OR _lng_min IS NULL OR _lng_max IS NULL THEN
    RAISE EXCEPTION 'Coordenadas inválidas.';
  END IF;
  IF _lat_min >= _lat_max THEN RAISE EXCEPTION 'lat_min deve ser menor que lat_max.'; END IF;
  IF _lng_min >= _lng_max THEN RAISE EXCEPTION 'lng_min deve ser menor que lng_max.'; END IF;
  IF _lat_min < -90 OR _lat_max > 90 OR _lng_min < -180 OR _lng_max > 180 THEN
    RAISE EXCEPTION 'Latitude/longitude fora do intervalo válido.';
  END IF;

  INSERT INTO public.operational_areas (name, city, state, lat_min, lat_max, lng_min, lng_max, active)
  VALUES (btrim(_name), upper(btrim(_city)), upper(btrim(_state)), _lat_min, _lat_max, _lng_min, _lng_max, true)
  RETURNING id INTO v_id;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;

  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_operational_area_id, details)
  VALUES (
    v_uid, v_actor_profile, 'operational_area_created', v_id,
    jsonb_build_object(
      'reason', _reason,
      'after', jsonb_build_object(
        'name', btrim(_name), 'city', upper(btrim(_city)), 'state', upper(btrim(_state)),
        'lat_min', _lat_min, 'lat_max', _lat_max, 'lng_min', _lng_min, 'lng_max', _lng_max,
        'active', true
      )
    )
  );

  RETURN v_id;
END;
$$;

-- 3b) UPDATE (fields + limits). Requires reason if any sensitive field changes.
CREATE OR REPLACE FUNCTION public.rpc_operational_area_update(
  _id uuid,
  _name text,
  _city text,
  _state text,
  _lat_min double precision,
  _lat_max double precision,
  _lng_min double precision,
  _lng_max double precision,
  _reason text
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_before public.operational_areas;
  v_after  public.operational_areas;
  v_changed text[] := ARRAY[]::text[];
  v_sensitive_changed boolean := false;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.can_perform_action('manage_operational_areas', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar áreas operacionais.';
  END IF;

  SELECT * INTO v_before FROM public.operational_areas WHERE id = _id FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Área operacional não encontrada.'; END IF;

  IF _lat_min IS NULL OR _lat_max IS NULL OR _lng_min IS NULL OR _lng_max IS NULL THEN
    RAISE EXCEPTION 'Coordenadas inválidas.';
  END IF;
  IF _lat_min >= _lat_max THEN RAISE EXCEPTION 'lat_min deve ser menor que lat_max.'; END IF;
  IF _lng_min >= _lng_max THEN RAISE EXCEPTION 'lng_min deve ser menor que lng_max.'; END IF;
  IF _lat_min < -90 OR _lat_max > 90 OR _lng_min < -180 OR _lng_max > 180 THEN
    RAISE EXCEPTION 'Latitude/longitude fora do intervalo válido.';
  END IF;

  -- diff
  IF v_before.name IS DISTINCT FROM btrim(_name) THEN v_changed := array_append(v_changed, 'name'); END IF;
  IF v_before.city IS DISTINCT FROM upper(btrim(_city)) THEN v_changed := array_append(v_changed, 'city'); v_sensitive_changed := true; END IF;
  IF v_before.state IS DISTINCT FROM upper(btrim(_state)) THEN v_changed := array_append(v_changed, 'state'); v_sensitive_changed := true; END IF;
  IF v_before.lat_min IS DISTINCT FROM _lat_min THEN v_changed := array_append(v_changed, 'lat_min'); v_sensitive_changed := true; END IF;
  IF v_before.lat_max IS DISTINCT FROM _lat_max THEN v_changed := array_append(v_changed, 'lat_max'); v_sensitive_changed := true; END IF;
  IF v_before.lng_min IS DISTINCT FROM _lng_min THEN v_changed := array_append(v_changed, 'lng_min'); v_sensitive_changed := true; END IF;
  IF v_before.lng_max IS DISTINCT FROM _lng_max THEN v_changed := array_append(v_changed, 'lng_max'); v_sensitive_changed := true; END IF;

  IF array_length(v_changed, 1) IS NULL THEN
    RETURN; -- nothing to change
  END IF;

  IF v_sensitive_changed AND (_reason IS NULL OR btrim(_reason) = '') THEN
    RAISE EXCEPTION 'Motivo é obrigatório ao alterar limites, cidade ou UF.';
  END IF;

  UPDATE public.operational_areas
     SET name = btrim(_name),
         city = upper(btrim(_city)),
         state = upper(btrim(_state)),
         lat_min = _lat_min,
         lat_max = _lat_max,
         lng_min = _lng_min,
         lng_max = _lng_max
   WHERE id = _id
   RETURNING * INTO v_after;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;

  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_operational_area_id, details)
  VALUES (
    v_uid, v_actor_profile, 'operational_area_updated', _id,
    jsonb_build_object(
      'reason', _reason,
      'changed_fields', to_jsonb(v_changed),
      'before', jsonb_build_object(
        'name', v_before.name, 'city', v_before.city, 'state', v_before.state,
        'lat_min', v_before.lat_min, 'lat_max', v_before.lat_max,
        'lng_min', v_before.lng_min, 'lng_max', v_before.lng_max
      ),
      'after', jsonb_build_object(
        'name', v_after.name, 'city', v_after.city, 'state', v_after.state,
        'lat_min', v_after.lat_min, 'lat_max', v_after.lat_max,
        'lng_min', v_after.lng_min, 'lng_max', v_after.lng_max
      )
    )
  );
END;
$$;

-- 3c) SET ACTIVE (activate / deactivate)
CREATE OR REPLACE FUNCTION public.rpc_operational_area_set_active(
  _id uuid,
  _active boolean,
  _reason text,
  _force boolean DEFAULT false
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_before public.operational_areas;
  v_other_active boolean;
  v_addr_count integer;
  v_is_admin boolean;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.can_perform_action('manage_operational_areas', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar áreas operacionais.';
  END IF;
  IF _reason IS NULL OR btrim(_reason) = '' THEN
    RAISE EXCEPTION 'Motivo é obrigatório.';
  END IF;

  SELECT * INTO v_before FROM public.operational_areas WHERE id = _id FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Área operacional não encontrada.'; END IF;
  IF v_before.active = _active THEN RETURN; END IF;

  -- Deactivation guard
  IF _active = false THEN
    SELECT EXISTS (
      SELECT 1 FROM public.operational_areas
      WHERE id <> _id AND active = true
        AND upper(city) = upper(v_before.city)
        AND upper(state) = upper(v_before.state)
    ) INTO v_other_active;

    IF NOT v_other_active THEN
      SELECT count(*) INTO v_addr_count
      FROM public.addresses
      WHERE upper(coalesce(city,'')) = upper(v_before.city)
        AND upper(coalesce(state,'')) = upper(v_before.state);

      IF v_addr_count > 0 THEN
        v_is_admin := public.is_admin(v_uid);
        IF NOT (_force AND v_is_admin) THEN
          RAISE EXCEPTION 'Existem % endereços em %/% e nenhuma outra área ativa. Inativação bloqueada.', v_addr_count, v_before.city, v_before.state;
        END IF;
      END IF;
    END IF;
  END IF;

  UPDATE public.operational_areas SET active = _active WHERE id = _id;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;

  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_operational_area_id, details)
  VALUES (
    v_uid, v_actor_profile,
    CASE WHEN _active THEN 'operational_area_activated' ELSE 'operational_area_deactivated' END,
    _id,
    jsonb_build_object(
      'reason', _reason,
      'forced', COALESCE(_force, false),
      'before', jsonb_build_object('active', v_before.active),
      'after', jsonb_build_object('active', _active)
    )
  );
END;
$$;

-- Ensure execute grants for authenticated
GRANT EXECUTE ON FUNCTION public.rpc_operational_area_create(text,text,text,double precision,double precision,double precision,double precision,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_operational_area_update(uuid,text,text,text,double precision,double precision,double precision,double precision,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_operational_area_set_active(uuid,boolean,text,boolean) TO authenticated;
