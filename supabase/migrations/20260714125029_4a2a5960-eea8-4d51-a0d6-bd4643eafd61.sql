
-- =========================================================================
-- MIGRAÇÃO 5: elegibilidade unificada + flag possible_name_duplicate
-- =========================================================================

-- 1) Funções internas de elegibilidade (fonte única de verdade)
CREATE OR REPLACE FUNCTION admin_internal.is_eligible_supervisor(_role text, _status text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, public
AS $$
  SELECT _status = 'active'
     AND _role IN ('supervisao','supervisor','coordenacao','gerencia','admin')
$$;

CREATE OR REPLACE FUNCTION admin_internal.is_eligible_coordinator(_role text, _status text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, public
AS $$
  SELECT _status = 'active'
     AND _role IN ('coordenacao','gerencia','admin')
$$;

REVOKE ALL ON FUNCTION admin_internal.is_eligible_supervisor(text,text) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION admin_internal.is_eligible_coordinator(text,text) FROM PUBLIC, anon, authenticated, service_role;

-- 2) RPC set_supervisor: aceita o mesmo conjunto usado na flag de listagem
CREATE OR REPLACE FUNCTION public.rpc_technician_set_supervisor(
  _id uuid, _supervisor_profile_id uuid, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $fn$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_before public.technicians;
  v_reason text;
  v_prof_role text; v_prof_status text;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.is_active_profile(v_uid) THEN RAISE EXCEPTION 'Perfil inativo.'; END IF;
  IF NOT admin_internal.can_manage_technician(v_uid, _id) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar este técnico.';
  END IF;

  SELECT * INTO v_before FROM public.technicians WHERE id = _id FOR UPDATE;
  IF v_before.id IS NULL THEN RAISE EXCEPTION 'Técnico não encontrado.'; END IF;

  IF _supervisor_profile_id IS NOT NULL THEN
    SELECT role::text, status INTO v_prof_role, v_prof_status
      FROM public.user_profiles WHERE id = _supervisor_profile_id;
    IF v_prof_role IS NULL THEN RAISE EXCEPTION 'Perfil supervisor inexistente.'; END IF;
    IF NOT admin_internal.is_eligible_supervisor(v_prof_role, v_prof_status) THEN
      RAISE EXCEPTION 'Perfil informado não é elegível como supervisor responsável.';
    END IF;
  END IF;

  IF v_before.supervisor_profile_id IS NOT DISTINCT FROM _supervisor_profile_id THEN
    RETURN;
  END IF;

  v_reason := admin_internal.assert_reason(_reason);

  UPDATE public.technicians SET supervisor_profile_id = _supervisor_profile_id WHERE id = _id;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;
  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_technician_id, target_user_profile_id, details)
  VALUES (
    v_uid, v_actor_profile, 'technician_supervisor_changed', _id, _supervisor_profile_id,
    jsonb_build_object(
      'reason', v_reason,
      'changed_fields', to_jsonb(ARRAY['supervisor_profile_id']),
      'before', jsonb_build_object('supervisor_profile_id', v_before.supervisor_profile_id),
      'after',  jsonb_build_object('supervisor_profile_id', _supervisor_profile_id)
    )
  );
END $fn$;

-- 3) RPC set_coordinator: passa a exigir perfil ativo via helper
CREATE OR REPLACE FUNCTION public.rpc_technician_set_coordinator(
  _id uuid, _coordinator_profile_id uuid, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $fn$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_before public.technicians;
  v_reason text;
  v_prof_role text; v_prof_status text;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.is_active_profile(v_uid) THEN RAISE EXCEPTION 'Perfil inativo.'; END IF;
  IF NOT admin_internal.can_manage_technician(v_uid, _id) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar este técnico.';
  END IF;

  SELECT * INTO v_before FROM public.technicians WHERE id = _id FOR UPDATE;
  IF v_before.id IS NULL THEN RAISE EXCEPTION 'Técnico não encontrado.'; END IF;

  IF _coordinator_profile_id IS NOT NULL THEN
    SELECT role::text, status INTO v_prof_role, v_prof_status
      FROM public.user_profiles WHERE id = _coordinator_profile_id;
    IF v_prof_role IS NULL THEN RAISE EXCEPTION 'Perfil coordenador inexistente.'; END IF;
    IF NOT admin_internal.is_eligible_coordinator(v_prof_role, v_prof_status) THEN
      RAISE EXCEPTION 'Perfil informado não é elegível como coordenador responsável.';
    END IF;
  END IF;

  IF v_before.coordinator_profile_id IS NOT DISTINCT FROM _coordinator_profile_id THEN
    RETURN;
  END IF;

  v_reason := admin_internal.assert_reason(_reason);

  UPDATE public.technicians SET coordinator_profile_id = _coordinator_profile_id WHERE id = _id;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;
  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_technician_id, target_user_profile_id, details)
  VALUES (
    v_uid, v_actor_profile, 'technician_coordinator_changed', _id, _coordinator_profile_id,
    jsonb_build_object(
      'reason', v_reason,
      'changed_fields', to_jsonb(ARRAY['coordinator_profile_id']),
      'before', jsonb_build_object('coordinator_profile_id', v_before.coordinator_profile_id),
      'after',  jsonb_build_object('coordinator_profile_id', _coordinator_profile_id)
    )
  );
END $fn$;

-- 4) rpc_admin_technicians_list: elegibilidade unificada + possible_name_duplicate
CREATE OR REPLACE FUNCTION public.rpc_admin_technicians_list(
  _filters jsonb DEFAULT '{}'::jsonb,
  _sort    text  DEFAULT 'technician_name',
  _dir     text  DEFAULT 'asc',
  _limit   int   DEFAULT 50,
  _offset  int   DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  v_uid       uuid := auth.uid();
  v_role      text;
  v_is_mgmt   boolean;
  v_can_manage boolean;
  v_limit     int;
  v_offset    int;
  v_sort      text;
  v_dir       text;
  v_total     int;
  v_rows      jsonb;

  v_search    text;
  v_login     text;
  v_segmento  text;
  v_area      uuid;
  v_sup       uuid;
  v_coord     uuid;
  v_active    boolean;
  v_pending   text;

  v_allowed_sort text[] := ARRAY['technician_name','login','segmento','active','created_at','updated_at'];
  v_allowed_pending text[] := ARRAY[
    'no_base_address','geo_pending','geo_failed','geo_incomplete','geo_valid',
    'no_area','no_supervisor','area_inactive','supervisor_ineligible',
    'coordinator_ineligible','login_dup','possible_name_duplicate',
    'inactive_recent','no_active_assignment'
  ];
  v_bad_keys text;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.is_active_profile(v_uid) THEN RAISE EXCEPTION 'Perfil inativo.'; END IF;
  IF NOT public.can_perform_action('view_technicians', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão para visualizar técnicos.';
  END IF;

  SELECT role::text INTO v_role FROM public.user_profiles WHERE auth_user_id = v_uid;
  v_is_mgmt := v_role IN ('admin','gerencia');
  v_can_manage := v_is_mgmt
               OR (v_role = 'coordenacao'
                   AND admin_internal.can_use_extra_permission(v_uid,'manage_technicians'));

  IF _filters IS NULL THEN _filters := '{}'::jsonb; END IF;
  SELECT string_agg(k, ',') INTO v_bad_keys
    FROM jsonb_object_keys(_filters) k
   WHERE k NOT IN ('search','login','segmento','operational_area_id',
                   'supervisor_profile_id','coordinator_profile_id',
                   'active','pending');
  IF v_bad_keys IS NOT NULL THEN
    RAISE EXCEPTION 'Filtros inválidos: %', v_bad_keys;
  END IF;

  v_search   := NULLIF(btrim(COALESCE(_filters->>'search','')),'');
  v_login    := NULLIF(btrim(COALESCE(_filters->>'login','')),'');
  v_segmento := NULLIF(btrim(COALESCE(_filters->>'segmento','')),'');
  v_area     := NULLIF(_filters->>'operational_area_id','')::uuid;
  v_sup      := NULLIF(_filters->>'supervisor_profile_id','')::uuid;
  v_coord    := NULLIF(_filters->>'coordinator_profile_id','')::uuid;
  IF _filters ? 'active' AND jsonb_typeof(_filters->'active') = 'boolean' THEN
    v_active := (_filters->>'active')::boolean;
  END IF;
  v_pending := NULLIF(btrim(COALESCE(_filters->>'pending','')),'');
  IF v_pending IS NOT NULL AND NOT (v_pending = ANY(v_allowed_pending)) THEN
    RAISE EXCEPTION 'Pendência inválida: %', v_pending;
  END IF;

  v_sort := lower(COALESCE(_sort,'technician_name'));
  IF NOT (v_sort = ANY(v_allowed_sort)) THEN v_sort := 'technician_name'; END IF;
  v_dir := lower(COALESCE(_dir,'asc'));
  IF v_dir NOT IN ('asc','desc') THEN v_dir := 'asc'; END IF;

  v_limit  := GREATEST(1, LEAST(COALESCE(_limit, 50), 200));
  v_offset := GREATEST(0, COALESCE(_offset, 0));

  WITH scoped AS (
    SELECT t.*
    FROM public.technicians t
    WHERE (v_is_mgmt OR public.can_see_technician(v_uid, t.id))
  ),
  enriched AS (
    SELECT
      s.*,
      a.latitude          AS addr_lat,
      a.longitude         AS addr_lng,
      a.geocode_status::text AS addr_geo,
      oa.active           AS area_active,
      sup.status::text    AS sup_status, sup.role::text AS sup_role,
      co.status::text     AS co_status,  co.role::text  AS co_role,
      EXISTS (
        SELECT 1 FROM public.technicians t2
         WHERE t2.id <> s.id
           AND s.login IS NOT NULL
           AND lower(t2.login) = lower(s.login)
      ) AS f_login_dup,
      -- possible_name_duplicate: apenas ativos, IDs distintos, normalized_name distintos,
      -- nome >=6 chars, e ou um contém o outro ou compartilham as 3 primeiras palavras
      (s.active AND length(s.normalized_name) >= 6 AND EXISTS (
        SELECT 1 FROM public.technicians t3
         WHERE t3.id <> s.id
           AND t3.active = true
           AND t3.normalized_name IS DISTINCT FROM s.normalized_name
           AND length(t3.normalized_name) >= 6
           AND (
             position(s.normalized_name in t3.normalized_name) > 0
             OR position(t3.normalized_name in s.normalized_name) > 0
             OR (
               array_length(regexp_split_to_array(s.normalized_name, '\s+'), 1) >= 3
               AND array_length(regexp_split_to_array(t3.normalized_name, '\s+'), 1) >= 3
               AND (regexp_split_to_array(s.normalized_name, '\s+'))[1:3]
                   = (regexp_split_to_array(t3.normalized_name, '\s+'))[1:3]
             )
           )
      )) AS f_possible_name_duplicate,
      (NOT s.active AND EXISTS (
        SELECT 1 FROM public.raw_attendances ra
         WHERE ra.technician_id = s.id
           AND ra.registration_date >= (current_date - INTERVAL '30 days')::date
      )) AS f_inactive_recent,
      (NOT EXISTS (
        SELECT 1 FROM public.user_technician_assignments uta
         WHERE uta.technician_id = s.id AND uta.active = true
      )) AS f_no_active_assignment
    FROM scoped s
    LEFT JOIN public.addresses          a  ON a.id = s.base_address_id
    LEFT JOIN public.operational_areas  oa ON oa.id = s.operational_area_id
    LEFT JOIN public.user_profiles      sup ON sup.id = s.supervisor_profile_id
    LEFT JOIN public.user_profiles      co  ON co.id = s.coordinator_profile_id
  ),
  flagged AS (
    SELECT
      e.*,
      (e.base_address_id IS NULL) AS f_no_base_address,
      (e.operational_area_id IS NULL) AS f_no_area,
      (e.supervisor_profile_id IS NULL) AS f_no_supervisor,
      (e.area_active IS NOT NULL AND e.area_active = false) AS f_area_inactive,
      CASE
        WHEN e.base_address_id IS NULL THEN NULL
        WHEN e.addr_lat IS NOT NULL AND e.addr_lng IS NOT NULL
             AND e.addr_geo IN ('success','manual') THEN 'valid'
        WHEN (e.addr_lat IS NULL) <> (e.addr_lng IS NULL) THEN 'incomplete'
        WHEN e.addr_geo = 'failed' THEN 'failed'
        WHEN e.addr_geo = 'pending' THEN 'pending'
        ELSE 'pending'
      END AS geo_state,
      -- Elegibilidade unificada com as RPCs de gravação
      (e.supervisor_profile_id IS NOT NULL
        AND NOT admin_internal.is_eligible_supervisor(e.sup_role, e.sup_status)
      ) AS f_supervisor_ineligible,
      (e.coordinator_profile_id IS NOT NULL
        AND NOT admin_internal.is_eligible_coordinator(e.co_role, e.co_status)
      ) AS f_coordinator_ineligible
    FROM enriched e
  ),
  filtered AS (
    SELECT * FROM flagged f
     WHERE (v_active IS NULL OR f.active = v_active)
       AND (v_area   IS NULL OR f.operational_area_id = v_area)
       AND (v_sup    IS NULL OR f.supervisor_profile_id  = v_sup)
       AND (v_coord  IS NULL OR f.coordinator_profile_id = v_coord)
       AND (v_segmento IS NULL OR f.segmento ILIKE '%'||v_segmento||'%')
       AND (v_login    IS NULL OR f.login    ILIKE '%'||v_login||'%')
       AND (v_search   IS NULL
            OR f.technician_name ILIKE '%'||v_search||'%'
            OR f.normalized_name ILIKE '%'||v_search||'%'
            OR COALESCE(f.login,'') ILIKE '%'||v_search||'%'
            OR COALESCE(f.segmento,'') ILIKE '%'||v_search||'%')
       AND (
         v_pending IS NULL
         OR (v_pending = 'no_base_address'      AND f.f_no_base_address)
         OR (v_pending = 'geo_pending'          AND f.geo_state = 'pending')
         OR (v_pending = 'geo_failed'           AND f.geo_state = 'failed')
         OR (v_pending = 'geo_incomplete'       AND f.geo_state = 'incomplete')
         OR (v_pending = 'geo_valid'            AND f.geo_state = 'valid')
         OR (v_pending = 'no_area'              AND f.f_no_area)
         OR (v_pending = 'no_supervisor'        AND f.f_no_supervisor)
         OR (v_pending = 'area_inactive'        AND f.f_area_inactive)
         OR (v_pending = 'supervisor_ineligible' AND f.f_supervisor_ineligible)
         OR (v_pending = 'coordinator_ineligible' AND f.f_coordinator_ineligible)
         OR (v_pending = 'login_dup'            AND f.f_login_dup)
         OR (v_pending = 'possible_name_duplicate' AND f.f_possible_name_duplicate)
         OR (v_pending = 'inactive_recent'      AND f.f_inactive_recent)
         OR (v_pending = 'no_active_assignment' AND f.f_no_active_assignment)
       )
  ),
  ord AS (
    SELECT * FROM filtered
    ORDER BY
      CASE WHEN v_sort='technician_name' AND v_dir='asc'  THEN technician_name END ASC,
      CASE WHEN v_sort='technician_name' AND v_dir='desc' THEN technician_name END DESC,
      CASE WHEN v_sort='login'           AND v_dir='asc'  THEN login END ASC NULLS LAST,
      CASE WHEN v_sort='login'           AND v_dir='desc' THEN login END DESC NULLS LAST,
      CASE WHEN v_sort='segmento'        AND v_dir='asc'  THEN segmento END ASC NULLS LAST,
      CASE WHEN v_sort='segmento'        AND v_dir='desc' THEN segmento END DESC NULLS LAST,
      CASE WHEN v_sort='active'          AND v_dir='asc'  THEN active::int END ASC,
      CASE WHEN v_sort='active'          AND v_dir='desc' THEN active::int END DESC,
      CASE WHEN v_sort='created_at'      AND v_dir='asc'  THEN created_at END ASC,
      CASE WHEN v_sort='created_at'      AND v_dir='desc' THEN created_at END DESC,
      CASE WHEN v_sort='updated_at'      AND v_dir='asc'  THEN updated_at END ASC,
      CASE WHEN v_sort='updated_at'      AND v_dir='desc' THEN updated_at END DESC,
      technician_name ASC
  ),
  paged AS (
    SELECT * FROM ord LIMIT v_limit OFFSET v_offset
  )
  SELECT
    (SELECT count(*) FROM filtered),
    COALESCE(jsonb_agg(
      CASE WHEN v_can_manage THEN
        jsonb_build_object(
          'id', p.id,
          'technician_name', p.technician_name,
          'normalized_name', p.normalized_name,
          'login', p.login,
          'segmento', p.segmento,
          'operational_area_id', p.operational_area_id,
          'active', p.active,
          'registration_source', p.registration_source,
          'base_address_id', p.base_address_id,
          'supervisor_profile_id', p.supervisor_profile_id,
          'coordinator_profile_id', p.coordinator_profile_id,
          'notes', p.notes,
          'created_at', p.created_at,
          'updated_at', p.updated_at,
          'geo_state', p.geo_state,
          'flags', jsonb_build_object(
            'no_base_address',          p.f_no_base_address,
            'no_area',                  p.f_no_area,
            'no_supervisor',            p.f_no_supervisor,
            'area_inactive',            p.f_area_inactive,
            'supervisor_ineligible',    p.f_supervisor_ineligible,
            'coordinator_ineligible',   p.f_coordinator_ineligible,
            'login_dup',                p.f_login_dup,
            'possible_name_duplicate',  p.f_possible_name_duplicate,
            'inactive_recent',          p.f_inactive_recent,
            'no_active_assignment',     p.f_no_active_assignment
          )
        )
      ELSE
        jsonb_build_object(
          'id', p.id,
          'technician_name', p.technician_name,
          'login', p.login,
          'segmento', p.segmento,
          'operational_area_id', p.operational_area_id,
          'active', p.active,
          'base_address_id', p.base_address_id,
          'geo_state', p.geo_state
        )
      END
    ), '[]'::jsonb)
  INTO v_total, v_rows
  FROM paged p;

  RETURN jsonb_build_object(
    'total', v_total,
    'limit', v_limit,
    'offset', v_offset,
    'sort', v_sort,
    'dir', v_dir,
    'can_manage', v_can_manage,
    'is_mgmt', v_is_mgmt,
    'rows', v_rows
  );
END $function$;

REVOKE ALL ON FUNCTION public.rpc_admin_technicians_list(jsonb, text, text, int, int) FROM PUBLIC, anon, service_role;
GRANT  EXECUTE ON FUNCTION public.rpc_admin_technicians_list(jsonb, text, text, int, int) TO authenticated;
