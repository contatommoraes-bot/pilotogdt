-- Admin Essencial v1 — RPCs aditivas mínimas (NÃO APLICADA).
--
-- IMPORTANTE: Este arquivo é documental. Ele NÃO foi aplicado no banco.
-- Para aplicar, o operador humano deve rodar via ferramenta oficial de
-- migrations do projeto (supabase--migration) com autorização explícita.
--
-- Escopo: cria SOMENTE três RPCs SECURITY DEFINER usadas pelo Admin Essencial:
--   * rpc_admin_essential_change_role
--   * rpc_admin_essential_disable_user
--   * rpc_admin_essential_reactivate_user
--
-- NÃO altera tabelas consolidadas, NÃO cria user_roles, NÃO cria convites,
-- NÃO faz ban/unban no Supabase Auth, NÃO implementa retries/watchdog/reconciliação.
--
-- Autoridade temporária de role/status: public.user_profiles.role / status.
-- Proteção do último admin: role='admin' AND status='active'.
--
-- Advisory lock (transacional) do admin pool: 738001 (chave fixa documentada).
-- Auditoria em public.user_audit_log com actions:
--   user_role_changed, user_disabled, user_enabled
--
-- Ajustes vs. schema real:
--   * app_role é ENUM ('admin','supervisor','gerencia','coordenacao','supervisao','consulta');
--     conversão via _new_role::app_role com tratamento de invalid_text_representation.
--   * user_status é ENUM ('active','pending','disabled'); usamos literais.
--   * user_audit_log.details é jsonb NOT NULL DEFAULT '{}'::jsonb — preenchido
--     integralmente com o contrato { source, reason, before, after }.

-- ============================================================================
-- rpc_admin_essential_change_role
-- ============================================================================
CREATE OR REPLACE FUNCTION public.rpc_admin_essential_change_role(
  _target_profile_id uuid,
  _new_role          text,
  _reason            text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor_auth uuid := auth.uid();
  v_actor      record;
  v_target     record;
  v_new_role   app_role;
  v_reason     text := btrim(coalesce(_reason,''));
  v_active_admins int;
BEGIN
  IF v_actor_auth IS NULL THEN
    RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '28000';
  END IF;

  IF _target_profile_id IS NULL THEN
    RAISE EXCEPTION 'target_profile_id_required' USING ERRCODE = '22023';
  END IF;

  IF char_length(v_reason) < 3 OR char_length(v_reason) > 500 THEN
    RAISE EXCEPTION 'reason_length_invalid' USING ERRCODE = '22023';
  END IF;

  IF _new_role IS NULL OR _new_role NOT IN ('admin','gerencia','coordenacao','supervisao') THEN
    RAISE EXCEPTION 'role_not_assignable' USING ERRCODE = '22023';
  END IF;

  BEGIN
    v_new_role := _new_role::app_role;
  EXCEPTION WHEN invalid_text_representation THEN
    RAISE EXCEPTION 'role_not_assignable' USING ERRCODE = '22023';
  END;

  SELECT id, auth_user_id, role, status
    INTO v_actor
    FROM public.user_profiles
   WHERE auth_user_id = v_actor_auth;

  IF NOT FOUND OR v_actor.status <> 'active' OR v_actor.role <> 'admin' THEN
    RAISE EXCEPTION 'forbidden_actor' USING ERRCODE = '42501';
  END IF;

  -- Advisory lock do admin pool ANTES do lock de linha.
  PERFORM pg_advisory_xact_lock(738001);

  SELECT id, auth_user_id, role, status
    INTO v_target
    FROM public.user_profiles
   WHERE id = _target_profile_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'target_not_found' USING ERRCODE = 'P0002';
  END IF;

  -- No-op explícito: mesma role (sem auditoria).
  IF v_target.role = v_new_role THEN
    RETURN jsonb_build_object(
      'ok', true,
      'noop', true,
      'reason_code', 'same_role'
    );
  END IF;

  -- Se alvo é admin ativo e vai perder admin, validar admin pool.
  IF v_target.role = 'admin'
     AND v_target.status = 'active'
     AND v_new_role <> 'admin' THEN
    SELECT count(*) INTO v_active_admins
      FROM public.user_profiles
     WHERE role = 'admin' AND status = 'active';

    IF v_active_admins <= 1 THEN
      RAISE EXCEPTION 'admin_pool_would_be_empty' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  UPDATE public.user_profiles
     SET role = v_new_role,
         updated_at = now()
   WHERE id = v_target.id;

  INSERT INTO public.user_audit_log (
    actor_user_id, actor_profile_id, action,
    target_user_profile_id, details
  ) VALUES (
    v_actor_auth,
    v_actor.id,
    'user_role_changed',
    v_target.id,
    jsonb_build_object(
      'source', 'admin_users_essential_v1',
      'reason', v_reason,
      'before', jsonb_build_object('role', v_target.role::text),
      'after',  jsonb_build_object('role', v_new_role::text)
    )
  );

  RETURN jsonb_build_object(
    'ok', true,
    'noop', false,
    'target_profile_id', v_target.id,
    'before_role', v_target.role::text,
    'after_role',  v_new_role::text
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.rpc_admin_essential_change_role(uuid, text, text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.rpc_admin_essential_change_role(uuid, text, text) TO authenticated;

-- ============================================================================
-- rpc_admin_essential_disable_user
-- ============================================================================
CREATE OR REPLACE FUNCTION public.rpc_admin_essential_disable_user(
  _target_profile_id uuid,
  _reason            text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor_auth uuid := auth.uid();
  v_actor      record;
  v_target     record;
  v_reason     text := btrim(coalesce(_reason,''));
  v_active_admins int;
BEGIN
  IF v_actor_auth IS NULL THEN
    RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '28000';
  END IF;

  IF _target_profile_id IS NULL THEN
    RAISE EXCEPTION 'target_profile_id_required' USING ERRCODE = '22023';
  END IF;

  IF char_length(v_reason) < 3 OR char_length(v_reason) > 500 THEN
    RAISE EXCEPTION 'reason_length_invalid' USING ERRCODE = '22023';
  END IF;

  SELECT id, auth_user_id, role, status
    INTO v_actor
    FROM public.user_profiles
   WHERE auth_user_id = v_actor_auth;

  IF NOT FOUND OR v_actor.status <> 'active' OR v_actor.role <> 'admin' THEN
    RAISE EXCEPTION 'forbidden_actor' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(738001);

  SELECT id, auth_user_id, role, status
    INTO v_target
    FROM public.user_profiles
   WHERE id = _target_profile_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'target_not_found' USING ERRCODE = 'P0002';
  END IF;

  IF v_target.status = 'disabled' THEN
    RETURN jsonb_build_object(
      'ok', true,
      'noop', true,
      'reason_code', 'already_disabled'
    );
  END IF;

  IF v_target.role = 'admin' AND v_target.status = 'active' THEN
    SELECT count(*) INTO v_active_admins
      FROM public.user_profiles
     WHERE role = 'admin' AND status = 'active';

    IF v_active_admins <= 1 THEN
      RAISE EXCEPTION 'admin_pool_would_be_empty' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  UPDATE public.user_profiles
     SET status = 'disabled',
         updated_at = now()
   WHERE id = v_target.id;

  INSERT INTO public.user_audit_log (
    actor_user_id, actor_profile_id, action,
    target_user_profile_id, details
  ) VALUES (
    v_actor_auth,
    v_actor.id,
    'user_disabled',
    v_target.id,
    jsonb_build_object(
      'source', 'admin_users_essential_v1',
      'reason', v_reason,
      'before', jsonb_build_object('status', v_target.status::text),
      'after',  jsonb_build_object('status', 'disabled')
    )
  );

  RETURN jsonb_build_object(
    'ok', true,
    'noop', false,
    'target_profile_id', v_target.id,
    'before_status', v_target.status::text,
    'after_status',  'disabled'
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.rpc_admin_essential_disable_user(uuid, text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.rpc_admin_essential_disable_user(uuid, text) TO authenticated;

-- ============================================================================
-- rpc_admin_essential_reactivate_user
-- ============================================================================
CREATE OR REPLACE FUNCTION public.rpc_admin_essential_reactivate_user(
  _target_profile_id uuid,
  _reason            text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor_auth uuid := auth.uid();
  v_actor      record;
  v_target     record;
  v_reason     text := btrim(coalesce(_reason,''));
BEGIN
  IF v_actor_auth IS NULL THEN
    RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '28000';
  END IF;

  IF _target_profile_id IS NULL THEN
    RAISE EXCEPTION 'target_profile_id_required' USING ERRCODE = '22023';
  END IF;

  IF char_length(v_reason) < 3 OR char_length(v_reason) > 500 THEN
    RAISE EXCEPTION 'reason_length_invalid' USING ERRCODE = '22023';
  END IF;

  SELECT id, auth_user_id, role, status
    INTO v_actor
    FROM public.user_profiles
   WHERE auth_user_id = v_actor_auth;

  IF NOT FOUND OR v_actor.status <> 'active' OR v_actor.role <> 'admin' THEN
    RAISE EXCEPTION 'forbidden_actor' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(738001);

  SELECT id, auth_user_id, role, status
    INTO v_target
    FROM public.user_profiles
   WHERE id = _target_profile_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'target_not_found' USING ERRCODE = 'P0002';
  END IF;

  IF v_target.status = 'active' THEN
    RETURN jsonb_build_object(
      'ok', true,
      'noop', true,
      'reason_code', 'already_active'
    );
  END IF;

  UPDATE public.user_profiles
     SET status = 'active',
         updated_at = now()
   WHERE id = v_target.id;

  INSERT INTO public.user_audit_log (
    actor_user_id, actor_profile_id, action,
    target_user_profile_id, details
  ) VALUES (
    v_actor_auth,
    v_actor.id,
    'user_enabled',
    v_target.id,
    jsonb_build_object(
      'source', 'admin_users_essential_v1',
      'reason', v_reason,
      'before', jsonb_build_object('status', v_target.status::text),
      'after',  jsonb_build_object('status', 'active')
    )
  );

  RETURN jsonb_build_object(
    'ok', true,
    'noop', false,
    'target_profile_id', v_target.id,
    'before_status', v_target.status::text,
    'after_status',  'active'
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.rpc_admin_essential_reactivate_user(uuid, text) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.rpc_admin_essential_reactivate_user(uuid, text) TO authenticated;
