
-- =========================================================================
-- MIGRAÇÃO 4: RPC de listagem administrativa completa + search_path seguro
-- =========================================================================

-- 1) search_path endurecido em todas as funções relevantes
DO $$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT n.nspname, p.proname, pg_get_function_identity_arguments(p.oid) AS args
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE (n.nspname = 'public' AND p.proname IN (
             'rpc_admin_technicians_list','rpc_technician_audit',
             'rpc_technician_set_active','rpc_technician_set_supervisor',
             'rpc_technician_set_coordinator','rpc_technician_set_base_address_op',
             'rpc_technician_set_base_address_admin','rpc_technician_update_admin',
             'can_perform_action','can_manage_technician','can_mutate_technician',
             'can_see_technician','my_visible_technician_ids',
             'rpc_operational_area_create','rpc_operational_area_update','rpc_operational_area_set_active',
             'rpc_downtime_code_create','rpc_downtime_code_update','rpc_downtime_code_set_active',
             'rpc_service_group_create','rpc_service_group_update','rpc_service_group_update_tipo_os','rpc_service_group_set_active'
           ))
       OR  (n.nspname = 'admin_internal')
  LOOP
    EXECUTE format('ALTER FUNCTION %I.%I(%s) SET search_path = pg_catalog, public',
                   r.nspname, r.proname, r.args);
  END LOOP;
END $$;

-- 2) RPC de listagem completa (assinatura antiga substituída)
DROP FUNCTION IF EXISTS public.rpc_admin_technicians_list(text, uuid, boolean, integer, integer);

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
    'coordinator_ineligible','login_dup','name_dup','inactive_recent','no_active_assignment'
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

  -- Whitelist de chaves em _filters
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

  -- Sort/dir whitelist
  v_sort := lower(COALESCE(_sort,'technician_name'));
  IF NOT (v_sort = ANY(v_allowed_sort)) THEN v_sort := 'technician_name'; END IF;
  v_dir := lower(COALESCE(_dir,'asc'));
  IF v_dir NOT IN ('asc','desc') THEN v_dir := 'asc'; END IF;

  v_limit  := GREATEST(1, LEAST(COALESCE(_limit, 50), 200));
  v_offset := GREATEST(0, COALESCE(_offset, 0));

  -- CTE com escopo + enriquecimento + flags de pendência (calculadas no banco)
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
      -- login duplicado (case-insensitive) com outro técnico
      EXISTS (
        SELECT 1 FROM public.technicians t2
         WHERE t2.id <> s.id
           AND s.login IS NOT NULL
           AND lower(t2.login) = lower(s.login)
      ) AS f_login_dup,
      -- possível duplicidade por nome normalizado exato
      EXISTS (
        SELECT 1 FROM public.technicians t3
         WHERE t3.id <> s.id
           AND t3.normalized_name = s.normalized_name
      ) AS f_name_dup,
      -- inativo com atendimento nos últimos 30 dias
      (NOT s.active AND EXISTS (
        SELECT 1 FROM public.raw_attendances ra
         WHERE ra.technician_id = s.id
           AND ra.registration_date >= (current_date - INTERVAL '30 days')::date
      )) AS f_inactive_recent,
      -- técnico sem vínculo ativo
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
      -- Status GEO (fonte: addresses)
      CASE
        WHEN e.base_address_id IS NULL THEN NULL
        WHEN e.addr_lat IS NOT NULL AND e.addr_lng IS NOT NULL
             AND e.addr_geo IN ('success','manual') THEN 'valid'
        WHEN (e.addr_lat IS NULL) <> (e.addr_lng IS NULL) THEN 'incomplete'
        WHEN e.addr_geo = 'failed' THEN 'failed'
        WHEN e.addr_geo = 'pending' THEN 'pending'
        ELSE 'pending'
      END AS geo_state,
      -- Elegibilidade dos responsáveis
      (e.supervisor_profile_id IS NOT NULL
        AND NOT (e.sup_status = 'active' AND e.sup_role IN ('supervisao','supervisor'))
      ) AS f_supervisor_ineligible,
      (e.coordinator_profile_id IS NOT NULL
        AND NOT (e.co_status = 'active' AND e.co_role IN ('coordenacao','gerencia','admin'))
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
         OR (v_pending = 'name_dup'             AND f.f_name_dup)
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
            'no_base_address',        p.f_no_base_address,
            'no_area',                p.f_no_area,
            'no_supervisor',          p.f_no_supervisor,
            'area_inactive',          p.f_area_inactive,
            'supervisor_ineligible',  p.f_supervisor_ineligible,
            'coordinator_ineligible', p.f_coordinator_ineligible,
            'login_dup',              p.f_login_dup,
            'name_dup',               p.f_name_dup,
            'inactive_recent',        p.f_inactive_recent,
            'no_active_assignment',   p.f_no_active_assignment
          )
        )
      ELSE
        -- Shape reduzido para perfis somente leitura (supervisão/consulta com escopo)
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

REVOKE ALL ON FUNCTION public.rpc_admin_technicians_list(jsonb, text, text, int, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_admin_technicians_list(jsonb, text, text, int, int) TO authenticated;
