
-- Soft-delete columns for user_extra_permissions + audit metadata
ALTER TABLE public.user_extra_permissions
  ADD COLUMN IF NOT EXISTS active boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS grant_reason text,
  ADD COLUMN IF NOT EXISTS revoked_at timestamptz,
  ADD COLUMN IF NOT EXISTS revoked_by uuid,
  ADD COLUMN IF NOT EXISTS revoke_reason text,
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

-- Ensure has_extra_permission requires active row
CREATE OR REPLACE FUNCTION public.user_has_extra_permission(_uid uuid, _permission text)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.user_extra_permissions uep
    JOIN public.user_profiles p ON p.id = uep.user_profile_id
    WHERE p.auth_user_id = _uid
      AND p.status = 'active'
      AND uep.permission = _permission
      AND uep.active = true
  );
$function$;

-- RPC: admin grants/revokes an extra permission
CREATE OR REPLACE FUNCTION public.rpc_admin_extra_permission_set(
  _target_profile_id uuid,
  _permission text,
  _grant boolean,
  _reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = 'pg_catalog', 'public'
AS $function$
DECLARE
  v_actor_uid uuid := auth.uid();
  v_actor_profile uuid;
  v_target public.user_profiles;
  v_reason text;
  v_existing public.user_extra_permissions;
  v_was_active boolean := false;
  v_action text;
BEGIN
  IF v_actor_uid IS NULL THEN RAISE EXCEPTION 'Não autenticado.'; END IF;
  IF NOT public.is_admin(v_actor_uid) THEN
    RAISE EXCEPTION 'Somente Admin pode gerenciar permissões extras.';
  END IF;

  IF _permission <> 'manage_technicians' THEN
    RAISE EXCEPTION 'Permissão % não é suportada nesta versão.', _permission;
  END IF;

  v_reason := admin_internal.assert_reason(_reason);

  SELECT * INTO v_target FROM public.user_profiles WHERE id = _target_profile_id;
  IF v_target IS NULL THEN RAISE EXCEPTION 'Usuário-alvo não encontrado.'; END IF;

  IF _grant THEN
    IF v_target.status <> 'active' THEN
      RAISE EXCEPTION 'Usuário-alvo precisa estar ativo.';
    END IF;
    IF v_target.role::text <> 'coordenacao' THEN
      RAISE EXCEPTION 'manage_technicians só pode ser concedido a Coordenação.';
    END IF;
  END IF;

  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id = v_actor_uid;

  SELECT * INTO v_existing FROM public.user_extra_permissions
    WHERE user_profile_id = _target_profile_id AND permission = _permission
    FOR UPDATE;

  v_was_active := COALESCE(v_existing.active, false);

  IF _grant THEN
    IF v_existing.id IS NULL THEN
      INSERT INTO public.user_extra_permissions
        (user_profile_id, permission, granted_by, granted_at, active, grant_reason, updated_at)
      VALUES
        (_target_profile_id, _permission, v_actor_uid, now(), true, v_reason, now());
    ELSE
      IF v_was_active THEN
        RAISE EXCEPTION 'Permissão já está ativa para este usuário.';
      END IF;
      UPDATE public.user_extra_permissions
        SET active = true,
            granted_by = v_actor_uid,
            granted_at = now(),
            grant_reason = v_reason,
            revoked_at = NULL,
            revoked_by = NULL,
            revoke_reason = NULL,
            updated_at = now()
        WHERE id = v_existing.id;
    END IF;
    v_action := 'extra_permission_granted';
  ELSE
    IF v_existing.id IS NULL OR NOT v_was_active THEN
      RAISE EXCEPTION 'Permissão já está inativa para este usuário.';
    END IF;
    UPDATE public.user_extra_permissions
      SET active = false,
          revoked_at = now(),
          revoked_by = v_actor_uid,
          revoke_reason = v_reason,
          updated_at = now()
      WHERE id = v_existing.id;
    v_action := 'extra_permission_revoked';
  END IF;

  INSERT INTO public.user_audit_log
    (actor_user_id, actor_profile_id, action, target_user_profile_id, details)
  VALUES (
    v_actor_uid, v_actor_profile, v_action, _target_profile_id,
    jsonb_build_object(
      'reason', v_reason,
      'permission', _permission,
      'target_role', v_target.role::text,
      'before', jsonb_build_object('active', v_was_active),
      'after',  jsonb_build_object('active', _grant)
    )
  );

  RETURN jsonb_build_object('ok', true, 'permission', _permission, 'active', _grant);
END $function$;

REVOKE ALL ON FUNCTION public.rpc_admin_extra_permission_set(uuid, text, boolean, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.rpc_admin_extra_permission_set(uuid, text, boolean, text) TO authenticated;

-- RPC: list extra permissions of a target profile (admin-only)
CREATE OR REPLACE FUNCTION public.rpc_admin_extra_permission_list(_target_profile_id uuid)
RETURNS TABLE(
  permission text,
  active boolean,
  grant_reason text,
  granted_by uuid,
  granted_at timestamptz,
  revoke_reason text,
  revoked_by uuid,
  revoked_at timestamptz,
  updated_at timestamptz
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = 'pg_catalog', 'public'
AS $function$
BEGIN
  IF NOT public.is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Somente Admin pode listar permissões extras.';
  END IF;
  RETURN QUERY
    SELECT uep.permission, uep.active, uep.grant_reason, uep.granted_by, uep.granted_at,
           uep.revoke_reason, uep.revoked_by, uep.revoked_at, uep.updated_at
      FROM public.user_extra_permissions uep
     WHERE uep.user_profile_id = _target_profile_id
     ORDER BY uep.updated_at DESC;
END $function$;

REVOKE ALL ON FUNCTION public.rpc_admin_extra_permission_list(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.rpc_admin_extra_permission_list(uuid) TO authenticated;
