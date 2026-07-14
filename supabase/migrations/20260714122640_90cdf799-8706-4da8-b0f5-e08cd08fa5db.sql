
-- =====================================================================
-- MIGRATION 3 — Redução de GRANT de INSERT + RPCs de leitura admin
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Reduzir GRANT INSERT para o payload real do pipeline
--    Pipeline atual (src/lib/import/pipeline.ts) insere apenas:
--      { technician_name, normalized_name }
--    Passará a inserir também: registration_source='import'
-- ---------------------------------------------------------------------
REVOKE INSERT (
  id, base_address, base_address_id, lat, lng, geocode_status, created_at, updated_at
) ON public.technicians FROM authenticated;

-- Grants remanescentes: technician_name, normalized_name, registration_source
-- (INSERT continua gated por RLS technicians_insert_import → can_perform_action('import'))

-- ---------------------------------------------------------------------
-- 2. RPC rpc_admin_technicians_list — leitura administrativa com escopo
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rpc_admin_technicians_list(
  _search text DEFAULT NULL,
  _operational_area_id uuid DEFAULT NULL,
  _active boolean DEFAULT NULL,
  _limit integer DEFAULT 50,
  _offset integer DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE
  v_uid uuid := auth.uid();
  v_is_mgmt boolean;
  v_can_manage boolean; -- gestão OU coordenacao+manage_technicians
  v_role text;
  v_limit int;
  v_offset int;
  v_total int;
  v_rows jsonb;
  v_search text := NULLIF(btrim(COALESCE(_search,'')),'');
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

  -- Paginação com limite máximo 200
  v_limit := GREATEST(1, LEAST(COALESCE(_limit,50), 200));
  v_offset := GREATEST(0, COALESCE(_offset,0));

  -- CTE com escopo + filtros (whitelist)
  WITH scoped AS (
    SELECT t.*
    FROM public.technicians t
    WHERE (v_is_mgmt OR public.can_see_technician(v_uid, t.id))
      AND (_operational_area_id IS NULL OR t.operational_area_id = _operational_area_id)
      AND (_active IS NULL OR t.active = _active)
      AND (v_search IS NULL OR t.technician_name ILIKE '%'||v_search||'%'
                            OR t.normalized_name  ILIKE '%'||v_search||'%'
                            OR COALESCE(t.login,'') ILIKE '%'||v_search||'%')
  ),
  paged AS (
    SELECT * FROM scoped
    ORDER BY technician_name
    LIMIT v_limit OFFSET v_offset
  )
  SELECT
    (SELECT count(*) FROM scoped),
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
          'updated_at', p.updated_at
        )
      ELSE
        -- shape reduzido: sem notes, sem responsáveis, sem registration_source
        jsonb_build_object(
          'id', p.id,
          'technician_name', p.technician_name,
          'normalized_name', p.normalized_name,
          'login', p.login,
          'segmento', p.segmento,
          'operational_area_id', p.operational_area_id,
          'active', p.active,
          'base_address_id', p.base_address_id
        )
      END
    ), '[]'::jsonb)
  INTO v_total, v_rows
  FROM paged p;

  RETURN jsonb_build_object(
    'total', v_total,
    'limit', v_limit,
    'offset', v_offset,
    'can_manage', v_can_manage,
    'rows', v_rows
  );
END $fn$;

REVOKE ALL ON FUNCTION public.rpc_admin_technicians_list(text,uuid,boolean,integer,integer) FROM PUBLIC, anon, service_role;
GRANT  EXECUTE ON FUNCTION public.rpc_admin_technicians_list(text,uuid,boolean,integer,integer) TO authenticated;

-- ---------------------------------------------------------------------
-- 3. RPC rpc_technician_audit — histórico administrativo restrito
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rpc_technician_audit(
  _technician_id uuid,
  _limit integer DEFAULT 50,
  _offset integer DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE
  v_uid uuid := auth.uid();
  v_role text;
  v_can_read boolean;
  v_limit int;
  v_offset int;
  v_total int;
  v_rows jsonb;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.is_active_profile(v_uid) THEN RAISE EXCEPTION 'Perfil inativo.'; END IF;

  SELECT role::text INTO v_role FROM public.user_profiles WHERE auth_user_id = v_uid;

  v_can_read := (v_role IN ('admin','gerencia'))
             OR (v_role = 'coordenacao'
                 AND admin_internal.can_use_extra_permission(v_uid,'manage_technicians'));

  IF NOT v_can_read THEN
    RAISE EXCEPTION 'Sem permissão para consultar o histórico administrativo.';
  END IF;

  IF NOT public.can_see_technician(v_uid, _technician_id) THEN
    RAISE EXCEPTION 'Técnico fora do escopo.';
  END IF;

  v_limit := GREATEST(1, LEAST(COALESCE(_limit,50), 100));
  v_offset := GREATEST(0, COALESCE(_offset,0));

  WITH filtered AS (
    SELECT * FROM public.user_audit_log
    WHERE target_technician_id = _technician_id
  ),
  paged AS (
    SELECT * FROM filtered
    ORDER BY created_at DESC
    LIMIT v_limit OFFSET v_offset
  )
  SELECT
    (SELECT count(*) FROM filtered),
    COALESCE(jsonb_agg(
      jsonb_build_object(
        'id', p.id,
        'created_at', p.created_at,
        'actor_user_id', p.actor_user_id,
        'actor_profile_id', p.actor_profile_id,
        'action', p.action,
        'target_technician_id', p.target_technician_id,
        'target_user_profile_id', p.target_user_profile_id,
        'details', p.details
      )
    ), '[]'::jsonb)
  INTO v_total, v_rows
  FROM paged p;

  RETURN jsonb_build_object(
    'total', v_total,
    'limit', v_limit,
    'offset', v_offset,
    'rows', v_rows
  );
END $fn$;

REVOKE ALL ON FUNCTION public.rpc_technician_audit(uuid,integer,integer) FROM PUBLIC, anon, service_role;
GRANT  EXECUTE ON FUNCTION public.rpc_technician_audit(uuid,integer,integer) TO authenticated;
