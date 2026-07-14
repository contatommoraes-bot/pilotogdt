
-- =====================================================================
-- MIGRATION 2 — Admin/Técnicos e Vínculos: hardening + RPCs auditadas
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Schema privado admin_internal
-- ---------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS admin_internal AUTHORIZATION postgres;
REVOKE ALL ON SCHEMA admin_internal FROM PUBLIC;
REVOKE ALL ON SCHEMA admin_internal FROM anon;
REVOKE ALL ON SCHEMA admin_internal FROM authenticated;
-- (postgres/service_role: sem GRANT explícito; funções DEFINER rodam como postgres)

-- ---------------------------------------------------------------------
-- 2. Helpers internos
-- ---------------------------------------------------------------------

-- 2.1 Validador de motivo (3 a 500 caracteres)
CREATE OR REPLACE FUNCTION admin_internal.assert_reason(_reason text)
RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = public
AS $fn$
DECLARE v_clean text;
BEGIN
  v_clean := btrim(COALESCE(_reason, ''));
  IF char_length(v_clean) < 3 OR char_length(v_clean) > 500 THEN
    RAISE EXCEPTION 'Motivo obrigatório (3 a 500 caracteres).';
  END IF;
  RETURN v_clean;
END $fn$;
REVOKE ALL ON FUNCTION admin_internal.assert_reason(text) FROM PUBLIC, anon, authenticated, service_role;

-- 2.2 Elegibilidade para permissão extra administrativa
--     (bloqueia supervisao/supervisor/consulta mesmo com extra permission)
CREATE OR REPLACE FUNCTION admin_internal.can_use_extra_permission(_uid uuid, _perm text)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $fn$
  SELECT EXISTS(
    SELECT 1 FROM public.user_profiles p
    WHERE p.auth_user_id = _uid
      AND p.status = 'active'
      AND p.role::text IN ('admin','gerencia','coordenacao')
  ) AND public.user_has_extra_permission(_uid, _perm);
$fn$;
REVOKE ALL ON FUNCTION admin_internal.can_use_extra_permission(uuid,text) FROM PUBLIC, anon, authenticated, service_role;

-- 2.3 Escopo de gestão de técnico
--     admin/gerencia -> todos
--     coordenacao com manage_technicians -> apenas dentro do próprio escopo
--     demais -> negado
CREATE OR REPLACE FUNCTION admin_internal.can_manage_technician(_uid uuid, _tech_id uuid)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE v_role text; v_status text;
BEGIN
  IF _uid IS NULL OR _tech_id IS NULL THEN RETURN false; END IF;
  SELECT role::text, status INTO v_role, v_status
    FROM public.user_profiles WHERE auth_user_id = _uid LIMIT 1;
  IF v_role IS NULL OR v_status <> 'active' THEN RETURN false; END IF;
  IF v_role IN ('admin','gerencia') THEN RETURN true; END IF;
  IF v_role = 'coordenacao' THEN
    RETURN admin_internal.can_use_extra_permission(_uid, 'manage_technicians')
       AND public.can_see_technician(_uid, _tech_id);
  END IF;
  RETURN false;
END $fn$;
REVOKE ALL ON FUNCTION admin_internal.can_manage_technician(uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;

-- 2.4 Aplicador auditado de endereço base (interno, sem EXECUTE público)
CREATE OR REPLACE FUNCTION admin_internal.apply_technician_base_address(
  _tech_id uuid, _addr_id uuid, _reason text, _actor_uid uuid, _source text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE
  v_before public.technicians;
  v_addr   public.addresses;
  v_actor_profile uuid;
  v_reason text;
BEGIN
  IF _source NOT IN ('op','admin') THEN
    RAISE EXCEPTION 'Origem inválida.';
  END IF;

  v_reason := admin_internal.assert_reason(_reason);

  SELECT * INTO v_before FROM public.technicians WHERE id = _tech_id FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Técnico não encontrado.'; END IF;

  IF _addr_id IS NOT NULL THEN
    SELECT * INTO v_addr FROM public.addresses WHERE id = _addr_id;
    IF v_addr IS NULL THEN RAISE EXCEPTION 'Endereço não encontrado.'; END IF;
    IF (v_addr.latitude IS NULL) <> (v_addr.longitude IS NULL) THEN
      RAISE EXCEPTION 'Endereço com apenas uma coordenada é inválido.';
    END IF;
  END IF;

  IF v_before.base_address_id IS NOT DISTINCT FROM _addr_id THEN
    RETURN; -- no-op: nenhuma alteração, nenhum log
  END IF;

  UPDATE public.technicians SET base_address_id = _addr_id WHERE id = _tech_id;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = _actor_uid;

  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_technician_id, details)
  VALUES (
    _actor_uid, v_actor_profile,
    CASE WHEN _source = 'admin'
         THEN 'technician_base_address_admin_changed'
         ELSE 'technician_base_address_op_changed' END,
    _tech_id,
    jsonb_build_object(
      'reason', v_reason,
      'source', _source,
      'changed_fields', to_jsonb(ARRAY['base_address_id']),
      'before', jsonb_build_object('base_address_id', v_before.base_address_id),
      'after',  jsonb_build_object('base_address_id', _addr_id)
    )
  );
END $fn$;
REVOKE ALL ON FUNCTION admin_internal.apply_technician_base_address(uuid,uuid,text,uuid,text)
  FROM PUBLIC, anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- 3. Estender can_perform_action com view_technicians / manage_technicians
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.can_perform_action(_action text, _uid uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public
AS $fn$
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
    RETURN v_role IN ('gerencia','coordenacao');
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
END $fn$;

-- ---------------------------------------------------------------------
-- 4. Hardening de policies em public.technicians
-- ---------------------------------------------------------------------
DROP POLICY IF EXISTS technicians_delete_admin       ON public.technicians;
DROP POLICY IF EXISTS technicians_update_manage_base ON public.technicians;
-- policies preservadas: technicians_select_scope (r), technicians_insert_import (a)

-- ---------------------------------------------------------------------
-- 5. GRANTs cirúrgicos em public.technicians
-- ---------------------------------------------------------------------
REVOKE ALL ON TABLE public.technicians FROM PUBLIC;
REVOKE ALL ON TABLE public.technicians FROM anon;
REVOKE ALL ON TABLE public.technicians FROM authenticated;

GRANT ALL ON TABLE public.technicians TO service_role;

-- Leitura ampla (o filtro real é RLS technicians_select_scope)
GRANT SELECT ON TABLE public.technicians TO authenticated;

-- INSERT apenas nas colunas do pipeline; RLS technicians_insert_import
-- exige can_perform_action('import') → usuários sem permissão não conseguem inserir
-- mesmo tendo o GRANT.
GRANT INSERT (
  id, technician_name, normalized_name,
  base_address, base_address_id, lat, lng, geocode_status,
  created_at, updated_at, registration_source
) ON public.technicians TO authenticated;

-- Nenhum UPDATE, nenhum DELETE para authenticated/anon.

-- ---------------------------------------------------------------------
-- 6. RPCs públicas de mutação administrativa
-- ---------------------------------------------------------------------

-- 6.1 Atualizar campos administrativos
CREATE OR REPLACE FUNCTION public.rpc_technician_update_admin(
  _id uuid, _login text, _segmento text, _operational_area_id uuid,
  _notes text, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_before public.technicians;
  v_after  public.technicians;
  v_changed text[] := ARRAY[]::text[];
  v_reason text;
  v_login text := NULLIF(btrim(_login), '');
  v_seg   text := NULLIF(btrim(_segmento), '');
  v_notes text := NULLIF(btrim(_notes), '');
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.is_active_profile(v_uid) THEN RAISE EXCEPTION 'Perfil inativo.'; END IF;
  IF NOT admin_internal.can_manage_technician(v_uid, _id) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar este técnico.';
  END IF;

  SELECT * INTO v_before FROM public.technicians WHERE id = _id FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Técnico não encontrado.'; END IF;

  IF _operational_area_id IS NOT NULL THEN
    IF NOT EXISTS(SELECT 1 FROM public.operational_areas WHERE id = _operational_area_id AND active = true) THEN
      RAISE EXCEPTION 'Área operacional inexistente ou inativa.';
    END IF;
  END IF;

  IF v_before.login               IS DISTINCT FROM v_login THEN v_changed := v_changed || 'login';               END IF;
  IF v_before.segmento            IS DISTINCT FROM v_seg   THEN v_changed := v_changed || 'segmento';            END IF;
  IF v_before.operational_area_id IS DISTINCT FROM _operational_area_id THEN v_changed := v_changed || 'operational_area_id'; END IF;
  IF v_before.notes               IS DISTINCT FROM v_notes THEN v_changed := v_changed || 'notes';               END IF;

  IF array_length(v_changed, 1) IS NULL THEN
    RETURN; -- no-op: sem UPDATE, sem log
  END IF;

  v_reason := admin_internal.assert_reason(_reason);

  UPDATE public.technicians
     SET login = v_login,
         segmento = v_seg,
         operational_area_id = _operational_area_id,
         notes = v_notes
   WHERE id = _id
  RETURNING * INTO v_after;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;

  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_technician_id, details)
  VALUES (
    v_uid, v_actor_profile, 'technician_admin_updated', _id,
    jsonb_build_object(
      'reason', v_reason,
      'changed_fields', to_jsonb(v_changed),
      'before', jsonb_build_object(
        'login', v_before.login, 'segmento', v_before.segmento,
        'operational_area_id', v_before.operational_area_id, 'notes', v_before.notes),
      'after',  jsonb_build_object(
        'login', v_after.login, 'segmento', v_after.segmento,
        'operational_area_id', v_after.operational_area_id, 'notes', v_after.notes)
    )
  );
END $fn$;

-- 6.2 Ativar / inativar técnico
CREATE OR REPLACE FUNCTION public.rpc_technician_set_active(
  _id uuid, _active boolean, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_before public.technicians;
  v_reason text;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.is_active_profile(v_uid) THEN RAISE EXCEPTION 'Perfil inativo.'; END IF;
  IF NOT admin_internal.can_manage_technician(v_uid, _id) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar este técnico.';
  END IF;

  SELECT * INTO v_before FROM public.technicians WHERE id = _id FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Técnico não encontrado.'; END IF;
  IF v_before.active IS NOT DISTINCT FROM _active THEN RETURN; END IF;

  v_reason := admin_internal.assert_reason(_reason);

  UPDATE public.technicians SET active = _active WHERE id = _id;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;
  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_technician_id, details)
  VALUES (
    v_uid, v_actor_profile,
    CASE WHEN _active THEN 'technician_activated' ELSE 'technician_deactivated' END,
    _id,
    jsonb_build_object(
      'reason', v_reason,
      'changed_fields', to_jsonb(ARRAY['active']),
      'before', jsonb_build_object('active', v_before.active),
      'after',  jsonb_build_object('active', _active)
    )
  );
END $fn$;

-- 6.3 Definir supervisor
CREATE OR REPLACE FUNCTION public.rpc_technician_set_supervisor(
  _id uuid, _supervisor_profile_id uuid, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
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
  IF v_before IS NULL THEN RAISE EXCEPTION 'Técnico não encontrado.'; END IF;

  IF _supervisor_profile_id IS NOT NULL THEN
    SELECT role::text, status INTO v_prof_role, v_prof_status
      FROM public.user_profiles WHERE id = _supervisor_profile_id;
    IF v_prof_role IS NULL THEN RAISE EXCEPTION 'Perfil supervisor inexistente.'; END IF;
    IF v_prof_role NOT IN ('supervisor','supervisao') THEN
      RAISE EXCEPTION 'Perfil informado não é de supervisão.';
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

-- 6.4 Definir coordenador
CREATE OR REPLACE FUNCTION public.rpc_technician_set_coordinator(
  _id uuid, _coordinator_profile_id uuid, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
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
  IF v_before IS NULL THEN RAISE EXCEPTION 'Técnico não encontrado.'; END IF;

  IF _coordinator_profile_id IS NOT NULL THEN
    SELECT role::text, status INTO v_prof_role, v_prof_status
      FROM public.user_profiles WHERE id = _coordinator_profile_id;
    IF v_prof_role IS NULL THEN RAISE EXCEPTION 'Perfil coordenador inexistente.'; END IF;
    IF v_prof_role NOT IN ('coordenacao','gerencia','admin') THEN
      RAISE EXCEPTION 'Perfil informado não é de coordenação/gerência.';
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

-- 6.5 Endereço base — fluxo operacional
CREATE OR REPLACE FUNCTION public.rpc_technician_set_base_address_op(
  _id uuid, _address_id uuid, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.is_active_profile(v_uid) THEN RAISE EXCEPTION 'Perfil inativo.'; END IF;
  IF NOT public.can_perform_action('manage_base', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão manage_base.';
  END IF;
  IF NOT public.can_see_technician(v_uid, _id) THEN
    RAISE EXCEPTION 'Técnico fora do escopo.';
  END IF;
  PERFORM admin_internal.apply_technician_base_address(_id, _address_id, _reason, v_uid, 'op');
END $fn$;

-- 6.6 Endereço base — fluxo administrativo
CREATE OR REPLACE FUNCTION public.rpc_technician_set_base_address_admin(
  _id uuid, _address_id uuid, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.is_active_profile(v_uid) THEN RAISE EXCEPTION 'Perfil inativo.'; END IF;
  IF NOT admin_internal.can_manage_technician(v_uid, _id) THEN
    RAISE EXCEPTION 'Sem permissão manage_technicians ou fora do escopo.';
  END IF;
  PERFORM admin_internal.apply_technician_base_address(_id, _address_id, _reason, v_uid, 'admin');
END $fn$;

-- ---------------------------------------------------------------------
-- 7. EXECUTE grants das RPCs públicas (apenas authenticated)
-- ---------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.rpc_technician_update_admin(uuid,text,text,uuid,text,text)          FROM PUBLIC, anon, service_role;
GRANT  EXECUTE ON FUNCTION public.rpc_technician_update_admin(uuid,text,text,uuid,text,text)      TO authenticated;

REVOKE ALL ON FUNCTION public.rpc_technician_set_active(uuid,boolean,text)                       FROM PUBLIC, anon, service_role;
GRANT  EXECUTE ON FUNCTION public.rpc_technician_set_active(uuid,boolean,text)                   TO authenticated;

REVOKE ALL ON FUNCTION public.rpc_technician_set_supervisor(uuid,uuid,text)                      FROM PUBLIC, anon, service_role;
GRANT  EXECUTE ON FUNCTION public.rpc_technician_set_supervisor(uuid,uuid,text)                  TO authenticated;

REVOKE ALL ON FUNCTION public.rpc_technician_set_coordinator(uuid,uuid,text)                     FROM PUBLIC, anon, service_role;
GRANT  EXECUTE ON FUNCTION public.rpc_technician_set_coordinator(uuid,uuid,text)                 TO authenticated;

REVOKE ALL ON FUNCTION public.rpc_technician_set_base_address_op(uuid,uuid,text)                 FROM PUBLIC, anon, service_role;
GRANT  EXECUTE ON FUNCTION public.rpc_technician_set_base_address_op(uuid,uuid,text)             TO authenticated;

REVOKE ALL ON FUNCTION public.rpc_technician_set_base_address_admin(uuid,uuid,text)              FROM PUBLIC, anon, service_role;
GRANT  EXECUTE ON FUNCTION public.rpc_technician_set_base_address_admin(uuid,uuid,text)          TO authenticated;

COMMENT ON SCHEMA admin_internal IS
  'Schema privado de helpers administrativos. Sem USAGE para PUBLIC/anon/authenticated. Funções invocadas apenas via RPCs SECURITY DEFINER em public.';
