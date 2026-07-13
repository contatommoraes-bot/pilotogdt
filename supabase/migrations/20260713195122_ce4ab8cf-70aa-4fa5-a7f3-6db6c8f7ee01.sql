
-- =====================================================================
-- 1) Coluna aditiva em raw_attendances (metadado Tipo OS bruto do Connect)
-- =====================================================================
ALTER TABLE public.raw_attendances
  ADD COLUMN IF NOT EXISTS tipo_os_raw text NULL;

CREATE INDEX IF NOT EXISTS raw_attendances_tipo_os_raw_idx
  ON public.raw_attendances (tipo_os_raw)
  WHERE tipo_os_raw IS NOT NULL;

-- =====================================================================
-- 2) Tabela service_groups (de/para Tipo OS -> Grupo OS)
-- =====================================================================
CREATE TABLE public.service_groups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tipo_os text NOT NULL,
  grupo_os text NOT NULL,
  segmento text,
  active boolean NOT NULL DEFAULT true,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Tipo OS único enquanto ativo
CREATE UNIQUE INDEX service_groups_tipo_os_active_uniq
  ON public.service_groups (tipo_os)
  WHERE active = true;

CREATE INDEX service_groups_grupo_os_idx ON public.service_groups (grupo_os);
CREATE INDEX service_groups_segmento_idx ON public.service_groups (segmento);

-- GRANTs: leitura para authenticated; sem escrita direta; service_role total.
GRANT SELECT ON public.service_groups TO authenticated;
GRANT ALL    ON public.service_groups TO service_role;

-- RLS: apenas SELECT para perfis ativos; escrita somente via RPC SECURITY DEFINER.
ALTER TABLE public.service_groups ENABLE ROW LEVEL SECURITY;

CREATE POLICY "service_groups_select_active_profile"
  ON public.service_groups
  FOR SELECT
  TO authenticated
  USING (public.is_active_profile(auth.uid()));

-- Trigger updated_at
CREATE TRIGGER trg_service_groups_updated_at
  BEFORE UPDATE ON public.service_groups
  FOR EACH ROW EXECUTE FUNCTION public.gdt_set_updated_at();

-- =====================================================================
-- 3) Extensão de user_audit_log com referência a service_groups
-- =====================================================================
ALTER TABLE public.user_audit_log
  ADD COLUMN IF NOT EXISTS target_service_group_id uuid
    REFERENCES public.service_groups(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS user_audit_log_target_service_group_id_idx
  ON public.user_audit_log (target_service_group_id)
  WHERE target_service_group_id IS NOT NULL;

-- =====================================================================
-- 4) can_perform_action: acrescenta manage_service_groups
-- =====================================================================
CREATE OR REPLACE FUNCTION public.can_perform_action(_action text, _uid uuid DEFAULT auth.uid())
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_role text; v_status text;
BEGIN
  SELECT role::text, status INTO v_role, v_status FROM public.user_profiles WHERE auth_user_id = _uid LIMIT 1;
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

-- =====================================================================
-- 5) RPCs (SECURITY DEFINER) — mutação + auditoria na mesma transação
-- =====================================================================

-- 5.1) CREATE
CREATE OR REPLACE FUNCTION public.rpc_service_group_create(
  _tipo_os text,
  _grupo_os text,
  _segmento text,
  _notes text,
  _reason text
) RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_id uuid;
  v_tipo text;
  v_grupo text;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.can_perform_action('manage_service_groups', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar grupos de OS.';
  END IF;
  IF _reason IS NULL OR btrim(_reason) = '' THEN RAISE EXCEPTION 'Motivo é obrigatório.'; END IF;
  IF _tipo_os IS NULL OR btrim(_tipo_os) = '' THEN RAISE EXCEPTION 'Tipo OS é obrigatório.'; END IF;
  IF _grupo_os IS NULL OR btrim(_grupo_os) = '' THEN RAISE EXCEPTION 'Grupo OS é obrigatório.'; END IF;

  v_tipo := upper(btrim(_tipo_os));
  v_grupo := btrim(_grupo_os);

  INSERT INTO public.service_groups (tipo_os, grupo_os, segmento, notes, active)
  VALUES (v_tipo, v_grupo, NULLIF(btrim(_segmento),''), NULLIF(btrim(_notes),''), true)
  RETURNING id INTO v_id;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;

  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_service_group_id, details)
  VALUES (
    v_uid, v_actor_profile, 'service_group_created', v_id,
    jsonb_build_object(
      'reason', _reason,
      'after', jsonb_build_object(
        'tipo_os', v_tipo,
        'grupo_os', v_grupo,
        'segmento', NULLIF(btrim(_segmento),''),
        'notes', NULLIF(btrim(_notes),''),
        'active', true
      )
    )
  );

  RETURN v_id;
END;
$function$;

-- 5.2) UPDATE (grupo/segmento/notes; NÃO altera tipo_os)
CREATE OR REPLACE FUNCTION public.rpc_service_group_update(
  _id uuid,
  _grupo_os text,
  _segmento text,
  _notes text,
  _reason text
) RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_before public.service_groups;
  v_after  public.service_groups;
  v_changed text[] := ARRAY[]::text[];
  v_sensitive boolean := false;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.can_perform_action('manage_service_groups', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar grupos de OS.';
  END IF;

  SELECT * INTO v_before FROM public.service_groups WHERE id = _id FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Grupo de OS não encontrado.'; END IF;

  IF _grupo_os IS NULL OR btrim(_grupo_os) = '' THEN RAISE EXCEPTION 'Grupo OS é obrigatório.'; END IF;

  IF v_before.grupo_os IS DISTINCT FROM btrim(_grupo_os) THEN
    v_changed := array_append(v_changed, 'grupo_os'); v_sensitive := true;
  END IF;
  IF v_before.segmento IS DISTINCT FROM NULLIF(btrim(_segmento),'') THEN
    v_changed := array_append(v_changed, 'segmento'); v_sensitive := true;
  END IF;
  IF v_before.notes IS DISTINCT FROM NULLIF(btrim(_notes),'') THEN
    v_changed := array_append(v_changed, 'notes');
  END IF;

  IF array_length(v_changed, 1) IS NULL THEN RETURN; END IF;

  IF v_sensitive AND (_reason IS NULL OR btrim(_reason) = '') THEN
    RAISE EXCEPTION 'Motivo é obrigatório ao alterar Grupo OS ou Segmento.';
  END IF;

  UPDATE public.service_groups
     SET grupo_os = btrim(_grupo_os),
         segmento = NULLIF(btrim(_segmento),''),
         notes = NULLIF(btrim(_notes),'')
   WHERE id = _id
  RETURNING * INTO v_after;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;

  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_service_group_id, details)
  VALUES (
    v_uid, v_actor_profile, 'service_group_updated', _id,
    jsonb_build_object(
      'reason', _reason,
      'changed_fields', to_jsonb(v_changed),
      'before', jsonb_build_object(
        'grupo_os', v_before.grupo_os,
        'segmento', v_before.segmento,
        'notes', v_before.notes
      ),
      'after', jsonb_build_object(
        'grupo_os', v_after.grupo_os,
        'segmento', v_after.segmento,
        'notes', v_after.notes
      )
    )
  );
END;
$function$;

-- 5.3) UPDATE TIPO OS (apenas Admin, motivo obrigatório)
CREATE OR REPLACE FUNCTION public.rpc_service_group_update_tipo_os(
  _id uuid,
  _tipo_os text,
  _reason text
) RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_before public.service_groups;
  v_new_tipo text;
  v_collision boolean;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.is_admin(v_uid) THEN
    RAISE EXCEPTION 'Somente Admin pode alterar o Tipo OS.';
  END IF;
  IF _reason IS NULL OR btrim(_reason) = '' THEN RAISE EXCEPTION 'Motivo é obrigatório.'; END IF;
  IF _tipo_os IS NULL OR btrim(_tipo_os) = '' THEN RAISE EXCEPTION 'Tipo OS é obrigatório.'; END IF;

  SELECT * INTO v_before FROM public.service_groups WHERE id = _id FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Grupo de OS não encontrado.'; END IF;

  v_new_tipo := upper(btrim(_tipo_os));
  IF v_new_tipo = v_before.tipo_os THEN RETURN; END IF;

  -- Colisão com outro ativo do mesmo Tipo OS
  IF v_before.active THEN
    SELECT EXISTS (
      SELECT 1 FROM public.service_groups
      WHERE tipo_os = v_new_tipo AND active = true AND id <> _id
    ) INTO v_collision;
    IF v_collision THEN
      RAISE EXCEPTION 'Já existe outro grupo ativo com este Tipo OS.';
    END IF;
  END IF;

  UPDATE public.service_groups SET tipo_os = v_new_tipo WHERE id = _id;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;

  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_service_group_id, details)
  VALUES (
    v_uid, v_actor_profile, 'service_group_tipo_os_changed', _id,
    jsonb_build_object(
      'reason', _reason,
      'changed_fields', to_jsonb(ARRAY['tipo_os']),
      'before', jsonb_build_object('tipo_os', v_before.tipo_os),
      'after',  jsonb_build_object('tipo_os', v_new_tipo)
    )
  );
END;
$function$;

-- 5.4) SET ACTIVE
CREATE OR REPLACE FUNCTION public.rpc_service_group_set_active(
  _id uuid,
  _active boolean,
  _reason text
) RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_before public.service_groups;
  v_collision boolean;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuário não autenticado.'; END IF;
  IF NOT public.can_perform_action('manage_service_groups', v_uid) THEN
    RAISE EXCEPTION 'Sem permissão para gerenciar grupos de OS.';
  END IF;
  IF _reason IS NULL OR btrim(_reason) = '' THEN RAISE EXCEPTION 'Motivo é obrigatório.'; END IF;

  SELECT * INTO v_before FROM public.service_groups WHERE id = _id FOR UPDATE;
  IF v_before IS NULL THEN RAISE EXCEPTION 'Grupo de OS não encontrado.'; END IF;
  IF v_before.active = _active THEN RETURN; END IF;

  IF _active THEN
    SELECT EXISTS (
      SELECT 1 FROM public.service_groups
      WHERE tipo_os = v_before.tipo_os AND active = true AND id <> _id
    ) INTO v_collision;
    IF v_collision THEN
      RAISE EXCEPTION 'Já existe outro grupo ativo com este Tipo OS.';
    END IF;
  END IF;

  UPDATE public.service_groups SET active = _active WHERE id = _id;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_uid;

  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_service_group_id, details)
  VALUES (
    v_uid, v_actor_profile,
    CASE WHEN _active THEN 'service_group_activated' ELSE 'service_group_deactivated' END,
    _id,
    jsonb_build_object(
      'reason', _reason,
      'before', jsonb_build_object('active', v_before.active),
      'after',  jsonb_build_object('active', _active)
    )
  );
END;
$function$;

-- Restringe execução das RPCs (defesa em profundidade)
REVOKE ALL ON FUNCTION public.rpc_service_group_create(text,text,text,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rpc_service_group_update(uuid,text,text,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rpc_service_group_update_tipo_os(uuid,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rpc_service_group_set_active(uuid,boolean,text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.rpc_service_group_create(text,text,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_service_group_update(uuid,text,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_service_group_update_tipo_os(uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_service_group_set_active(uuid,boolean,text) TO authenticated;
