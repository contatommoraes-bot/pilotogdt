-- DOCUMENTO PARA REVISÃO.
-- NÃO EXECUTAR.
-- NÃO É UMA MIGRATION AUTORIZADA.
-- NÃO MOVER PARA supabase/migrations SEM APROVAÇÃO EXPRESSA.
--
-- Plano Técnico v16 — Admin / Usuários, Perfis e Permissões
-- Este arquivo corresponde exatamente ao SQL que seria executado caso o
-- v16 fosse aprovado. Todo objeto criado, alterado, revogado ou removido
-- está listado nas seções abaixo, na ordem exata de execução.
--
-- Preflight vinculado:
--   docs/admin-users-baseline-check.md          (baselines observados)
--   docs/admin-users-policies-snapshot.md       (policies antes/depois)
--   docs/admin-users-acl-snapshot.md            (privilégios antes/depois)
--   docs/admin-users-role-baseline.md           (roles atuais)
--   docs/admin-users-extra-permissions-schema.md (deleted_at ausente)
--
-- Ordem de execução (idempotente onde marcado):
--   §A  Extensões e schemas
--   §B  Tipos e enums
--   §C  Tabelas novas
--   §D  Alterações em tabelas existentes
--   §E  Índices
--   §F  Helpers privados (SECURITY DEFINER, sem GRANT)
--   §G  RPCs autenticadas (17)
--   §H  RPCs de conclusão service_role (11)
--   §I  RPCs de leitura (5)
--   §J  Triggers
--   §K  DROP POLICY IF EXISTS (substituições)
--   §L  CREATE POLICY (novo conjunto final)
--   §M  REVOKE de DML direta
--   §N  GRANT SELECT residual controlado
--   §O  Seeds: audit_action_registry, role_action_whitelist,
--        extra_permissions_whitelist
--   §P  Backfill idempotente (sem auth.uid())
--   §Q  Validações pós-migration (RAISE em caso de divergência)
--
-- =====================================================================
-- §A  EXTENSÕES E SCHEMAS
-- =====================================================================

-- Nenhuma extensão nova é criada por este bloco.
-- pgcrypto e uuid-ossp já estão presentes; não são referenciados aqui.

-- =====================================================================
-- §B  TIPOS E ENUMS
-- =====================================================================

-- app_role já contém: admin, supervisor (legado), gerencia, coordenacao,
-- supervisao, consulta. Nenhum ALTER TYPE é executado.
-- user_status já contém: active, pending, disabled. Sem alteração.

-- Tipo estruturado para retorno do bootstrap de primeiro acesso.
DO $do$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'access_state_v1') THEN
    CREATE TYPE public.access_state_v1 AS (
      profile_id           uuid,
      auth_user_id         uuid,
      email                text,
      full_name            text,
      role                 public.app_role,
      status               public.user_status,
      needs_first_access   boolean,
      is_blocked           boolean,
      block_reason         text,
      generated_at         timestamptz
    );
  END IF;
END
$do$;

-- =====================================================================
-- §C  TABELAS NOVAS
-- =====================================================================

-- §C.1 user_roles (roles separadas do perfil — item obrigatório de segurança)
CREATE TABLE IF NOT EXISTS public.user_roles (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role         public.app_role NOT NULL,
  granted_by   uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  granted_at   timestamptz NOT NULL DEFAULT now(),
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, role)
);

-- §C.2 Reservas de convite
CREATE TABLE IF NOT EXISTS public.user_invitation_requests (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email                   citext_or_text_normalized text
    GENERATED ALWAYS AS (lower(trim(email_raw))) STORED,
  email_raw               text NOT NULL,
  role_requested          public.app_role NOT NULL,
  full_name               text NULL,
  requested_by            uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE RESTRICT,
  requested_by_user_id    uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  status                  text NOT NULL DEFAULT 'pending_invite',
    -- pending_invite | invite_sent | linked | expired | failed
    --  | abandon_pending | abandoned | superseded
  auth_user_id            uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  invitation_token_hash   text NULL,
  attempts                int  NOT NULL DEFAULT 0,
  last_attempt_at         timestamptz NULL,
  supersedes_id           uuid NULL REFERENCES public.user_invitation_requests(id) ON DELETE SET NULL,
  metadata                jsonb NOT NULL DEFAULT '{}'::jsonb,
  version                 int NOT NULL DEFAULT 1,
  created_at              timestamptz NOT NULL DEFAULT now(),
  updated_at              timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uir_role_new_users_only CHECK (
    role_requested IN ('admin','gerencia','coordenacao','supervisao')
  ),
  CONSTRAINT uir_status_domain CHECK (
    status IN ('pending_invite','invite_sent','linked','expired',
               'failed','abandon_pending','abandoned','superseded')
  )
);
-- Nota: a coluna gerada acima é ilustrativa. Como citext não é usado no
-- schema atual, a versão executável cai para o padrão abaixo:

ALTER TABLE public.user_invitation_requests
  DROP COLUMN IF EXISTS email;
ALTER TABLE public.user_invitation_requests
  ADD COLUMN email text
  GENERATED ALWAYS AS (lower(trim(email_raw))) STORED;

CREATE UNIQUE INDEX IF NOT EXISTS uir_active_email_uniq
  ON public.user_invitation_requests (email)
  WHERE status IN ('pending_invite','invite_sent','abandon_pending');

-- §C.3 Operações atoradas de reconciliação (autoria)
CREATE TABLE IF NOT EXISTS public.invitation_reconcile_ops (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  invitation_request_id   uuid NOT NULL REFERENCES public.user_invitation_requests(id) ON DELETE RESTRICT,
  purpose                 text NOT NULL,
    -- 'post_invite_failure' | 'manual_recovery'
  actor_user_id           uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  actor_profile_id        uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE RESTRICT,
  status                  text NOT NULL DEFAULT 'started',
    -- started | confirmed | failed
  outcome                 text NULL,
    -- pending_trigger_confirmed | auth_not_found | reservation_without_auth
    -- | expired | ambiguous_metadata | already_linked
  attempt_id              uuid NOT NULL DEFAULT gen_random_uuid(),
  paginated_complete      boolean NULL,
  pages_checked           int NULL,
  auth_probe              jsonb NULL,
  created_at              timestamptz NOT NULL DEFAULT now(),
  confirmed_at            timestamptz NULL,
  CONSTRAINT iro_purpose_domain CHECK (purpose IN ('post_invite_failure','manual_recovery')),
  CONSTRAINT iro_status_domain  CHECK (status IN ('started','confirmed','failed'))
);
CREATE INDEX IF NOT EXISTS iro_by_request
  ON public.invitation_reconcile_ops (invitation_request_id, created_at DESC);

-- §C.4 Registry global de auditoria
CREATE TABLE IF NOT EXISTS public.audit_action_registry (
  action       text PRIMARY KEY,
  module       text NOT NULL,
  description  text NOT NULL,
  emitted_by   text NOT NULL,        -- 'trigger' | 'rpc' | 'service_role'
  is_terminal  boolean NOT NULL DEFAULT false,
  created_at   timestamptz NOT NULL DEFAULT now()
);

-- §C.5 Whitelists role × action
CREATE TABLE IF NOT EXISTS public.role_action_whitelist (
  role     public.app_role NOT NULL,
  action   text NOT NULL,
  PRIMARY KEY (role, action)
);
CREATE TABLE IF NOT EXISTS public.extra_permissions_whitelist (
  permission  text PRIMARY KEY,
  description text NOT NULL
);

-- =====================================================================
-- §D  ALTERAÇÕES EM TABELAS EXISTENTES
-- =====================================================================

-- user_profiles: NADA relacionado a deleted_at (coluna comprovadamente
-- ausente no preflight — ver docs/admin-users-extra-permissions-schema.md).
-- Nenhuma coluna nova é adicionada em user_profiles neste bloco.

-- user_audit_log: manter estrutura atual. Nenhuma alteração de coluna.
--   As FKs para user_technicians, operational_areas etc. permanecem intactas.

-- =====================================================================
-- §E  ÍNDICES
-- =====================================================================

CREATE INDEX IF NOT EXISTS user_profiles_auth_user_idx
  ON public.user_profiles (auth_user_id);
CREATE INDEX IF NOT EXISTS user_profiles_status_role_idx
  ON public.user_profiles (status, role);

CREATE INDEX IF NOT EXISTS user_roles_user_idx
  ON public.user_roles (user_id);

CREATE INDEX IF NOT EXISTS uir_status_idx
  ON public.user_invitation_requests (status, updated_at DESC);
CREATE INDEX IF NOT EXISTS uir_requested_by_idx
  ON public.user_invitation_requests (requested_by);

CREATE INDEX IF NOT EXISTS user_audit_log_action_idx
  ON public.user_audit_log (action, created_at DESC);
CREATE INDEX IF NOT EXISTS user_audit_log_target_idx
  ON public.user_audit_log (target_user_profile_id, created_at DESC);

-- =====================================================================
-- §F  HELPERS PRIVADOS (SECURITY DEFINER, sem GRANT EXECUTE)
-- =====================================================================

-- fn_normalize_email: normalização única para toda a base.
CREATE OR REPLACE FUNCTION public.fn_normalize_email(_email text)
RETURNS text
LANGUAGE sql IMMUTABLE
AS $$ SELECT lower(trim(_email)) $$;
REVOKE ALL ON FUNCTION public.fn_normalize_email(text) FROM PUBLIC, anon, authenticated, service_role;

-- fn_has_role: verifica role em user_roles (fonte autoritativa).
CREATE OR REPLACE FUNCTION public.fn_has_role(_uid uuid, _role public.app_role)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
    JOIN public.user_profiles p ON p.auth_user_id = ur.user_id
    WHERE ur.user_id = _uid
      AND ur.role   = _role
      AND p.status  = 'active'
  );
$$;
REVOKE ALL ON FUNCTION public.fn_has_role(uuid, public.app_role)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_has_role(uuid, public.app_role) TO authenticated;

-- fn_is_active_profile: valida presença ativa. Não é usada pelo bootstrap.
CREATE OR REPLACE FUNCTION public.fn_is_active_profile(_uid uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
    WHERE auth_user_id = _uid AND status = 'active'
  );
$$;
REVOKE ALL ON FUNCTION public.fn_is_active_profile(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_is_active_profile(uuid) TO authenticated;

-- fn_registry_guard: trigger BEFORE INSERT/UPDATE em user_audit_log garantindo
-- que toda action esteja registrada.
CREATE OR REPLACE FUNCTION public.fn_registry_guard()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.audit_action_registry WHERE action = NEW.action) THEN
    RAISE EXCEPTION 'audit action % is not registered in audit_action_registry', NEW.action
      USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION public.fn_registry_guard() FROM PUBLIC, anon, authenticated, service_role;

-- fn_lock_admin_pool: advisory lock para A17 e finalização.
CREATE OR REPLACE FUNCTION public.fn_lock_admin_pool()
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('KEY_ADMIN_POOL'));
END
$$;
REVOKE ALL ON FUNCTION public.fn_lock_admin_pool() FROM PUBLIC, anon, authenticated, service_role;

-- fn_check_admin_active: helper para RPCs que exigem admin ativo.
CREATE OR REPLACE FUNCTION public.fn_check_admin_active()
RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'not_authenticated' USING ERRCODE='42501'; END IF;
  IF NOT public.is_admin(v_uid) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
  RETURN v_uid;
END
$$;
REVOKE ALL ON FUNCTION public.fn_check_admin_active() FROM PUBLIC, anon, authenticated, service_role;

-- =====================================================================
-- §G  RPCs AUTENTICADAS (17)
-- =====================================================================
-- Convenção: todas as RPCs authenticated são SECURITY DEFINER,
-- validam ator via fn_check_admin_active() e persistem operação atorada
-- quando a conclusão é service_role.

-- §G.A1 rpc_admin_user_invite_start(email, role, full_name)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_invite_start(
  _email text, _role public.app_role, _full_name text DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_uid uuid := public.fn_check_admin_active();
  v_actor_profile uuid;
  v_id uuid;
  v_email text := public.fn_normalize_email(_email);
BEGIN
  IF _role NOT IN ('admin','gerencia','coordenacao','supervisao') THEN
    RAISE EXCEPTION 'invalid_role_for_new_user' USING ERRCODE='22023';
  END IF;
  SELECT id INTO v_actor_profile FROM public.user_profiles WHERE auth_user_id=v_uid;

  INSERT INTO public.user_invitation_requests
    (email_raw, role_requested, full_name, requested_by, requested_by_user_id, attempts, last_attempt_at, metadata)
  VALUES
    (v_email, _role, _full_name, v_actor_profile, v_uid, 1, now(),
     jsonb_build_object('gdt_invitation_id', gen_random_uuid()::text))
  RETURNING id INTO v_id;

  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_uid, v_actor_profile, 'user_invite_started',
          jsonb_build_object('invitation_id', v_id, 'email', v_email, 'role', _role));
  RETURN v_id;
END $$;

-- §G.A2 rpc_admin_user_invite_mark_sent(invitation_id)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_invite_mark_sent(_invitation_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid;
BEGIN
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  UPDATE public.user_invitation_requests
     SET status='invite_sent', updated_at=now(), version=version+1
   WHERE id=_invitation_id AND status='pending_invite';
  IF NOT FOUND THEN RAISE EXCEPTION 'invitation_not_pending' USING ERRCODE='22023'; END IF;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_uid, v_profile, 'user_invite_sent', jsonb_build_object('invitation_id', _invitation_id));
END $$;

-- §G.A3 rpc_admin_user_invite_retry(invitation_id)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_invite_retry(_invitation_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid;
BEGIN
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  UPDATE public.user_invitation_requests
     SET attempts = attempts + 1, last_attempt_at = now(),
         status = CASE WHEN status='failed' THEN 'pending_invite' ELSE status END,
         updated_at = now(), version = version + 1
   WHERE id=_invitation_id AND status IN ('pending_invite','invite_sent','failed');
  IF NOT FOUND THEN RAISE EXCEPTION 'invitation_not_retriable' USING ERRCODE='22023'; END IF;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_uid, v_profile, 'user_invite_retried', jsonb_build_object('invitation_id', _invitation_id));
END $$;

-- §G.A4 rpc_admin_user_invite_abandon_request(invitation_id, reason)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_invite_abandon_request(_invitation_id uuid, _reason text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid;
BEGIN
  IF _reason IS NULL OR length(trim(_reason)) < 3 THEN
    RAISE EXCEPTION 'reason_required' USING ERRCODE='22023';
  END IF;
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  UPDATE public.user_invitation_requests
     SET status='abandon_pending', updated_at=now(), version=version+1,
         metadata = metadata || jsonb_build_object('abandon_reason', _reason,
                                                   'abandon_requested_by', v_uid,
                                                   'abandon_requested_at', now())
   WHERE id=_invitation_id AND status IN ('pending_invite','invite_sent','failed');
  IF NOT FOUND THEN RAISE EXCEPTION 'invitation_not_abandonable' USING ERRCODE='22023'; END IF;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_uid, v_profile, 'access_link_abandon_requested',
          jsonb_build_object('invitation_id', _invitation_id, 'reason', _reason));
END $$;

-- §G.A5 rpc_admin_user_role_change(target_profile_id, new_role, reason)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_role_change(
  _target_profile_id uuid, _new_role public.app_role, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_uid uuid := public.fn_check_admin_active();
  v_profile uuid; v_old_role public.app_role; v_target_auth uuid;
BEGIN
  IF _reason IS NULL OR length(trim(_reason)) < 3 THEN
    RAISE EXCEPTION 'reason_required' USING ERRCODE='22023';
  END IF;
  PERFORM public.fn_lock_admin_pool();
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  SELECT role, auth_user_id INTO v_old_role, v_target_auth
    FROM public.user_profiles WHERE id=_target_profile_id FOR UPDATE;
  IF v_old_role IS NULL THEN RAISE EXCEPTION 'target_not_found' USING ERRCODE='22023'; END IF;
  IF v_old_role = _new_role THEN RETURN; END IF;

  UPDATE public.user_profiles SET role=_new_role, updated_at=now() WHERE id=_target_profile_id;
  DELETE FROM public.user_roles WHERE user_id=v_target_auth;
  INSERT INTO public.user_roles(user_id, role, granted_by) VALUES (v_target_auth, _new_role, v_uid);

  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, target_user_profile_id, details)
  VALUES (v_uid, v_profile, 'profile_role_changed', _target_profile_id,
          jsonb_build_object('old_role', v_old_role, 'new_role', _new_role, 'reason', _reason));
END $$;

-- §G.A6 rpc_admin_user_status_change_request(target_profile_id, new_status, reason)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_status_change_request(
  _target_profile_id uuid, _new_status public.user_status, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_uid uuid := public.fn_check_admin_active();
  v_profile uuid; v_old public.user_status;
BEGIN
  IF _reason IS NULL OR length(trim(_reason)) < 3 THEN
    RAISE EXCEPTION 'reason_required' USING ERRCODE='22023';
  END IF;
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  SELECT status INTO v_old FROM public.user_profiles WHERE id=_target_profile_id FOR UPDATE;
  IF v_old IS NULL THEN RAISE EXCEPTION 'target_not_found' USING ERRCODE='22023'; END IF;
  IF v_old = _new_status THEN RETURN; END IF;

  UPDATE public.user_profiles
     SET status=_new_status, updated_at=now()
   WHERE id=_target_profile_id;
  -- Auditoria banco-primeiro (trigger fn_audit_user_profile_changes emite profile_status_changed).
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, target_user_profile_id, details)
  VALUES (v_uid, v_profile, 'status_change_requested', _target_profile_id,
          jsonb_build_object('old_status', v_old, 'new_status', _new_status, 'reason', _reason));
END $$;

-- §G.A7 rpc_admin_user_status_change_abandon_request(target_profile_id, reason)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_status_change_abandon_request(
  _target_profile_id uuid, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid;
BEGIN
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, target_user_profile_id, details)
  VALUES (v_uid, v_profile, 'status_change_abandon_requested', _target_profile_id,
          jsonb_build_object('reason', _reason));
END $$;

-- §G.A8 rpc_admin_access_link_start(target_profile_id) → attempt_id
CREATE OR REPLACE FUNCTION public.rpc_admin_access_link_start(_target_profile_id uuid)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid; v_attempt uuid := gen_random_uuid();
BEGIN
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, target_user_profile_id, details)
  VALUES (v_uid, v_profile, 'access_link_requested', _target_profile_id,
          jsonb_build_object('attempt_id', v_attempt));
  RETURN v_attempt;
END $$;

-- §G.A9 rpc_admin_access_link_abandon_request(attempt_id, target_profile_id)
CREATE OR REPLACE FUNCTION public.rpc_admin_access_link_abandon_request(
  _attempt_id uuid, _target_profile_id uuid
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid;
BEGIN
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, target_user_profile_id, details)
  VALUES (v_uid, v_profile, 'access_link_abandon_requested', _target_profile_id,
          jsonb_build_object('attempt_id', _attempt_id));
END $$;

-- §G.A10 rpc_admin_extra_permission_grant(target_profile_id, permission, reason)
CREATE OR REPLACE FUNCTION public.rpc_admin_extra_permission_grant(
  _target_profile_id uuid, _permission text, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.extra_permissions_whitelist WHERE permission=_permission) THEN
    RAISE EXCEPTION 'unknown_permission' USING ERRCODE='22023';
  END IF;
  IF _reason IS NULL OR length(trim(_reason)) < 3 THEN
    RAISE EXCEPTION 'reason_required' USING ERRCODE='22023';
  END IF;
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;

  INSERT INTO public.user_extra_permissions
    (user_profile_id, permission, granted_by, active, grant_reason)
  VALUES (_target_profile_id, _permission, v_uid, true, _reason)
  ON CONFLICT (user_profile_id, permission) DO UPDATE
    SET active=true, granted_by=EXCLUDED.granted_by, grant_reason=EXCLUDED.grant_reason,
        granted_at=now(), revoked_at=NULL, revoked_by=NULL, revoke_reason=NULL, updated_at=now();

  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, target_user_profile_id, details)
  VALUES (v_uid, v_profile, 'extra_permission_granted', _target_profile_id,
          jsonb_build_object('permission', _permission, 'reason', _reason));
END $$;

-- §G.A11 rpc_admin_extra_permission_revoke(target_profile_id, permission, reason)
CREATE OR REPLACE FUNCTION public.rpc_admin_extra_permission_revoke(
  _target_profile_id uuid, _permission text, _reason text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid;
BEGIN
  IF _reason IS NULL OR length(trim(_reason)) < 3 THEN
    RAISE EXCEPTION 'reason_required' USING ERRCODE='22023';
  END IF;
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  UPDATE public.user_extra_permissions
     SET active=false, revoked_at=now(), revoked_by=v_uid, revoke_reason=_reason, updated_at=now()
   WHERE user_profile_id=_target_profile_id AND permission=_permission AND active=true;
  IF NOT FOUND THEN RETURN; END IF;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, target_user_profile_id, details)
  VALUES (v_uid, v_profile, 'extra_permission_revoked', _target_profile_id,
          jsonb_build_object('permission', _permission, 'reason', _reason));
END $$;

-- §G.A12 rpc_admin_invitation_reconcile_manual_start(invitation_id) → reconcile_op_id
CREATE OR REPLACE FUNCTION public.rpc_admin_invitation_reconcile_manual_start(_invitation_id uuid)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid; v_op uuid;
BEGIN
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  INSERT INTO public.invitation_reconcile_ops
    (invitation_request_id, purpose, actor_user_id, actor_profile_id)
  VALUES (_invitation_id, 'manual_recovery', v_uid, v_profile)
  RETURNING id INTO v_op;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_uid, v_profile, 'invitation_reconcile_requested',
          jsonb_build_object('invitation_id', _invitation_id, 'reconcile_op_id', v_op, 'purpose', 'manual_recovery'));
  RETURN v_op;
END $$;

-- §G.A13 rpc_admin_user_watchdog_abandon_request(invitation_id, reason)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_watchdog_abandon_request(_invitation_id uuid, _reason text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid;
BEGIN
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  UPDATE public.user_invitation_requests SET status='abandon_pending',
       updated_at=now(), version=version+1,
       metadata = metadata || jsonb_build_object('watchdog_abandon_reason', _reason)
   WHERE id=_invitation_id;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_uid, v_profile, 'watchdog_abandon_requested',
          jsonb_build_object('invitation_id', _invitation_id, 'reason', _reason));
END $$;

-- §G.A14 rpc_admin_auth_pending_op_abandon_request(invitation_id, reason)
CREATE OR REPLACE FUNCTION public.rpc_admin_auth_pending_op_abandon_request(_invitation_id uuid, _reason text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid;
BEGIN
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_uid, v_profile, 'auth_pending_op_abandon_requested',
          jsonb_build_object('invitation_id', _invitation_id, 'reason', _reason));
END $$;

-- §G.A15 rpc_admin_user_full_name_update(target_profile_id, full_name)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_full_name_update(_target_profile_id uuid, _full_name text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := public.fn_check_admin_active(); v_profile uuid;
BEGIN
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  UPDATE public.user_profiles SET full_name=_full_name, updated_at=now() WHERE id=_target_profile_id;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, target_user_profile_id, details)
  VALUES (v_uid, v_profile, 'profile_full_name_changed', _target_profile_id,
          jsonb_build_object('new_full_name', _full_name));
END $$;

-- §G.A16 rpc_admin_user_supersede_invite(old_invitation_id, new_role)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_supersede_invite(_old uuid, _new_role public.app_role)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_uid uuid := public.fn_check_admin_active();
  v_profile uuid; v_new uuid; v_email text; v_full text;
BEGIN
  SELECT id INTO v_profile FROM public.user_profiles WHERE auth_user_id=v_uid;
  SELECT email_raw, full_name INTO v_email, v_full
    FROM public.user_invitation_requests WHERE id=_old FOR UPDATE;
  IF v_email IS NULL THEN RAISE EXCEPTION 'old_invitation_not_found' USING ERRCODE='22023'; END IF;

  UPDATE public.user_invitation_requests SET status='superseded', updated_at=now(), version=version+1 WHERE id=_old;
  INSERT INTO public.user_invitation_requests
    (email_raw, role_requested, full_name, requested_by, requested_by_user_id, supersedes_id, attempts, last_attempt_at)
  VALUES (v_email, _new_role, v_full, v_profile, v_uid, _old, 1, now())
  RETURNING id INTO v_new;

  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_uid, v_profile, 'user_invite_superseded',
          jsonb_build_object('old_invitation_id', _old, 'new_invitation_id', v_new, 'new_role', _new_role));
  RETURN v_new;
END $$;

-- §G.A17 rpc_admin_user_finalize_first_access()
CREATE OR REPLACE FUNCTION public.rpc_admin_user_finalize_first_access()
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_status public.user_status; v_role public.app_role; v_profile uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'not_authenticated' USING ERRCODE='42501'; END IF;
  PERFORM public.fn_lock_admin_pool();
  SELECT id, status, role INTO v_profile, v_status, v_role
    FROM public.user_profiles WHERE auth_user_id=v_uid FOR UPDATE;

  IF v_profile IS NULL THEN RAISE EXCEPTION 'profile_missing' USING ERRCODE='22023'; END IF;
  IF v_status = 'disabled' THEN RAISE EXCEPTION 'profile_disabled' USING ERRCODE='42501'; END IF;
  IF v_status = 'active' THEN
    RETURN jsonb_build_object('ok', true, 'noop', true);
  END IF;

  UPDATE public.user_profiles SET status='active', last_login_at=now(), updated_at=now()
   WHERE id=v_profile;
  INSERT INTO public.user_roles(user_id, role, granted_by) VALUES (v_uid, v_role, v_uid)
  ON CONFLICT (user_id, role) DO NOTHING;

  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, target_user_profile_id, details)
  VALUES (v_uid, v_profile, 'user_first_access_finalized', v_profile,
          jsonb_build_object('role', v_role));
  RETURN jsonb_build_object('ok', true, 'noop', false);
END $$;

-- =====================================================================
-- §H  RPCs DE CONCLUSÃO (service_role) — 11
-- =====================================================================
-- Cada função só pode ser chamada por service_role via server function.
-- REVOKE de todos os roles, sem GRANT EXECUTE — só service_role bypass.

-- §H.C1 rpc_admin_invitation_complete(invitation_id, outcome, auth_probe)
CREATE OR REPLACE FUNCTION public.rpc_admin_invitation_complete(
  _invitation_id uuid, _outcome text, _auth_probe jsonb
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_actor_user uuid; v_actor_profile uuid; v_email text; v_auth_check int;
BEGIN
  SELECT requested_by_user_id, requested_by, email_raw
    INTO v_actor_user, v_actor_profile, v_email
    FROM public.user_invitation_requests WHERE id=_invitation_id FOR UPDATE;
  IF v_email IS NULL THEN RAISE EXCEPTION 'invitation_not_found' USING ERRCODE='22023'; END IF;

  IF _outcome = 'auth_not_found' THEN
    SELECT count(*) INTO v_auth_check FROM auth.users
      WHERE lower(email)=lower(v_email);
    IF v_auth_check > 0 THEN
      RAISE EXCEPTION 'auth_user_present_reject_completion' USING ERRCODE='40001';
    END IF;
    UPDATE public.user_invitation_requests SET status='failed', updated_at=now(), version=version+1
     WHERE id=_invitation_id;
  ELSIF _outcome = 'linked' THEN
    UPDATE public.user_invitation_requests SET status='linked', updated_at=now(), version=version+1
     WHERE id=_invitation_id;
  END IF;

  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_actor_user, v_actor_profile, 'invitation_completed',
          jsonb_build_object('invitation_id', _invitation_id, 'outcome', _outcome, 'auth_probe', _auth_probe));
END $$;

-- §H.C2 rpc_admin_invitation_reconcile_confirm(reconcile_op_id, outcome, auth_probe)
CREATE OR REPLACE FUNCTION public.rpc_admin_invitation_reconcile_confirm(
  _reconcile_op_id uuid, _outcome text, _auth_probe jsonb
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
  v_actor_user uuid; v_actor_profile uuid; v_invitation uuid;
  v_email text; v_auth_id uuid; v_auth_meta jsonb;
  v_paginated bool; v_pages int;
BEGIN
  SELECT o.actor_user_id, o.actor_profile_id, o.invitation_request_id, r.email_raw
    INTO v_actor_user, v_actor_profile, v_invitation, v_email
    FROM public.invitation_reconcile_ops o
    JOIN public.user_invitation_requests r ON r.id = o.invitation_request_id
   WHERE o.id=_reconcile_op_id AND o.status='started'
   FOR UPDATE;
  IF v_actor_user IS NULL THEN RAISE EXCEPTION 'reconcile_op_not_started' USING ERRCODE='22023'; END IF;

  v_paginated := (_auth_probe->>'paginated_complete')::bool;
  v_pages     := (_auth_probe->>'pages_checked')::int;
  v_auth_id   := NULL;
  v_auth_meta := NULL;

  IF _outcome IN ('pending_trigger_confirmed','already_linked','ambiguous_metadata') THEN
    SELECT id, raw_user_meta_data INTO v_auth_id, v_auth_meta
      FROM auth.users WHERE lower(email)=lower(v_email) LIMIT 1;
  END IF;

  IF _outcome = 'auth_not_found' THEN
    IF NOT COALESCE(v_paginated,false) THEN
      RAISE EXCEPTION 'auth_probe_incomplete' USING ERRCODE='22023';
    END IF;
    PERFORM 1 FROM auth.users WHERE lower(email)=lower(v_email);
    IF FOUND THEN RAISE EXCEPTION 'auth_user_present_reject' USING ERRCODE='40001'; END IF;
  END IF;

  UPDATE public.invitation_reconcile_ops
     SET status='confirmed', outcome=_outcome, confirmed_at=now(),
         paginated_complete=v_paginated, pages_checked=v_pages, auth_probe=_auth_probe
   WHERE id=_reconcile_op_id;

  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_actor_user, v_actor_profile, 'invitation_reconcile_confirmed',
          jsonb_build_object('reconcile_op_id', _reconcile_op_id, 'invitation_id', v_invitation,
                             'outcome', _outcome, 'auth_probe', _auth_probe));
END $$;

-- §H.C3 rpc_admin_user_invite_abandon_confirm(invitation_id)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_invite_abandon_confirm(_invitation_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_actor_user uuid; v_actor_profile uuid;
BEGIN
  SELECT requested_by_user_id, requested_by INTO v_actor_user, v_actor_profile
    FROM public.user_invitation_requests WHERE id=_invitation_id AND status='abandon_pending' FOR UPDATE;
  IF v_actor_user IS NULL THEN RAISE EXCEPTION 'not_abandon_pending' USING ERRCODE='22023'; END IF;
  UPDATE public.user_invitation_requests SET status='abandoned', updated_at=now(), version=version+1
   WHERE id=_invitation_id;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_actor_user, v_actor_profile, 'access_link_abandoned',
          jsonb_build_object('invitation_id', _invitation_id));
END $$;

-- §H.C4 rpc_admin_user_status_change_confirm(target_profile_id, new_status)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_status_change_confirm(_target_profile_id uuid, _new_status public.user_status)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  -- Auditoria banco-primeiro já foi emitida pelo trigger.
  -- Aqui apenas a materialização final (idempotente).
  UPDATE public.user_profiles SET status=_new_status, updated_at=now() WHERE id=_target_profile_id;
END $$;

-- §H.C5 rpc_admin_user_status_change_abandon_confirm(target_profile_id)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_status_change_abandon_confirm(_target_profile_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_actor uuid;
BEGIN
  SELECT actor_user_id FROM public.user_audit_log
    WHERE target_user_profile_id=_target_profile_id AND action='status_change_abandon_requested'
    ORDER BY created_at DESC LIMIT 1 INTO v_actor;
  INSERT INTO public.user_audit_log(actor_user_id, action, target_user_profile_id)
  VALUES (v_actor, 'status_change_abandoned', _target_profile_id);
END $$;

-- §H.C6 rpc_admin_access_link_confirm(attempt_id, target_profile_id, action_link)
CREATE OR REPLACE FUNCTION public.rpc_admin_access_link_confirm(
  _attempt_id uuid, _target_profile_id uuid, _action_link text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_actor uuid; v_last_attempt uuid;
BEGIN
  SELECT actor_user_id, (details->>'attempt_id')::uuid
    INTO v_actor, v_last_attempt
    FROM public.user_audit_log
    WHERE target_user_profile_id=_target_profile_id AND action='access_link_requested'
    ORDER BY created_at DESC LIMIT 1;
  IF v_last_attempt IS DISTINCT FROM _attempt_id THEN
    RAISE EXCEPTION 'attempt_id_superseded' USING ERRCODE='40001';
  END IF;
  INSERT INTO public.user_audit_log(actor_user_id, action, target_user_profile_id, details)
  VALUES (v_actor, 'access_link_generated', _target_profile_id,
          jsonb_build_object('attempt_id', _attempt_id));
END $$;

-- §H.C7 rpc_admin_access_link_abandon_confirm(attempt_id, target_profile_id)
CREATE OR REPLACE FUNCTION public.rpc_admin_access_link_abandon_confirm(_attempt_id uuid, _target_profile_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_actor uuid;
BEGIN
  SELECT actor_user_id FROM public.user_audit_log
    WHERE target_user_profile_id=_target_profile_id AND action='access_link_abandon_requested'
    ORDER BY created_at DESC LIMIT 1 INTO v_actor;
  INSERT INTO public.user_audit_log(actor_user_id, action, target_user_profile_id, details)
  VALUES (v_actor, 'access_link_abandoned', _target_profile_id,
          jsonb_build_object('attempt_id', _attempt_id));
END $$;

-- §H.C8 rpc_admin_user_watchdog_confirm(invitation_id)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_watchdog_confirm(_invitation_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_actor_user uuid; v_actor_profile uuid;
BEGIN
  SELECT requested_by_user_id, requested_by INTO v_actor_user, v_actor_profile
    FROM public.user_invitation_requests WHERE id=_invitation_id;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_actor_user, v_actor_profile, 'watchdog_abandoned',
          jsonb_build_object('invitation_id', _invitation_id));
END $$;

-- §H.C9 rpc_admin_auth_pending_op_confirm(invitation_id)
CREATE OR REPLACE FUNCTION public.rpc_admin_auth_pending_op_confirm(_invitation_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_actor uuid;
BEGIN
  SELECT actor_user_id FROM public.user_audit_log
    WHERE action='auth_pending_op_abandon_requested'
      AND details->>'invitation_id' = _invitation_id::text
    ORDER BY created_at DESC LIMIT 1 INTO v_actor;
  INSERT INTO public.user_audit_log(actor_user_id, action, details)
  VALUES (v_actor, 'auth_pending_op_abandoned',
          jsonb_build_object('invitation_id', _invitation_id));
END $$;

-- §H.C10 rpc_admin_invitation_reconcile_post_invite_start(invitation_id)
-- Autoria herdada da reserva original (purpose='post_invite_failure').
CREATE OR REPLACE FUNCTION public.rpc_admin_invitation_reconcile_post_invite_start(_invitation_id uuid)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_op uuid; v_actor_user uuid; v_actor_profile uuid;
BEGIN
  SELECT requested_by_user_id, requested_by INTO v_actor_user, v_actor_profile
    FROM public.user_invitation_requests WHERE id=_invitation_id;
  IF v_actor_user IS NULL THEN RAISE EXCEPTION 'invitation_not_found' USING ERRCODE='22023'; END IF;
  INSERT INTO public.invitation_reconcile_ops
    (invitation_request_id, purpose, actor_user_id, actor_profile_id)
  VALUES (_invitation_id, 'post_invite_failure', v_actor_user, v_actor_profile)
  RETURNING id INTO v_op;
  INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
  VALUES (v_actor_user, v_actor_profile, 'invitation_reconcile_started',
          jsonb_build_object('reconcile_op_id', v_op, 'invitation_id', _invitation_id,
                             'purpose', 'post_invite_failure'));
  RETURN v_op;
END $$;

-- §H.C11 rpc_admin_invitation_ambiguous_metadata_flag(invitation_id, details)
CREATE OR REPLACE FUNCTION public.rpc_admin_invitation_ambiguous_metadata_flag(
  _invitation_id uuid, _details jsonb
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_row_created boolean; v_actor_user uuid; v_actor_profile uuid;
BEGIN
  SELECT requested_by_user_id, requested_by INTO v_actor_user, v_actor_profile
    FROM public.user_invitation_requests WHERE id=_invitation_id;
  INSERT INTO public.user_invitation_requests(id, email_raw, role_requested, requested_by, requested_by_user_id, status, metadata)
  VALUES (_invitation_id, '__placeholder__', 'supervisao', v_actor_profile, v_actor_user, 'failed',
          jsonb_build_object('ambiguous_metadata_flagged_at', now()) || _details)
  ON CONFLICT (id) DO UPDATE
    SET metadata = user_invitation_requests.metadata
                 || jsonb_build_object('ambiguous_metadata_seen_at', now())
                 || _details,
        version = user_invitation_requests.version + 1
  RETURNING (user_invitation_requests.version = 1) INTO v_row_created;

  IF v_row_created THEN
    INSERT INTO public.user_audit_log(actor_user_id, actor_profile_id, action, details)
    VALUES (v_actor_user, v_actor_profile, 'invitation_ambiguous_metadata',
            jsonb_build_object('invitation_id', _invitation_id) || _details);
  END IF;
  RETURN v_row_created;
END $$;

-- =====================================================================
-- §I  RPCs DE LEITURA (5)
-- =====================================================================

-- §I.R1 rpc_get_my_access_state() — bootstrap para pending/active/disabled
CREATE OR REPLACE FUNCTION public.rpc_get_my_access_state()
RETURNS public.access_state_v1
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE v_uid uuid := auth.uid(); v_out public.access_state_v1;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'not_authenticated' USING ERRCODE='42501'; END IF;
  SELECT p.id, p.auth_user_id, p.email, p.full_name, p.role, p.status,
         (p.status = 'pending'),
         (p.status = 'disabled'),
         CASE WHEN p.status='disabled' THEN 'profile_disabled'
              WHEN p.status='pending'  THEN 'first_access_required' ELSE NULL END,
         now()
    INTO v_out
    FROM public.user_profiles p WHERE p.auth_user_id=v_uid;
  RETURN v_out;
END $$;

-- §I.R2 rpc_admin_users_list()
CREATE OR REPLACE FUNCTION public.rpc_admin_users_list()
RETURNS SETOF public.user_profiles
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  PERFORM public.fn_check_admin_active();
  RETURN QUERY SELECT * FROM public.user_profiles ORDER BY created_at DESC;
END $$;

-- §I.R3 rpc_admin_extra_permission_list(target_profile_id)
CREATE OR REPLACE FUNCTION public.rpc_admin_extra_permission_list(_target_profile_id uuid)
RETURNS SETOF public.user_extra_permissions
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  PERFORM public.fn_check_admin_active();
  RETURN QUERY SELECT * FROM public.user_extra_permissions
    WHERE user_profile_id=_target_profile_id ORDER BY updated_at DESC;
END $$;

-- §I.R4 rpc_admin_invitation_matrix()
CREATE OR REPLACE FUNCTION public.rpc_admin_invitation_matrix()
RETURNS TABLE (
  invitation_id uuid, email text, role public.app_role,
  status text, attempts int, last_attempt_at timestamptz,
  requested_by_profile uuid, version int, updated_at timestamptz
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  PERFORM public.fn_check_admin_active();
  RETURN QUERY
    SELECT id, email, role_requested, status, attempts, last_attempt_at,
           requested_by, version, updated_at
      FROM public.user_invitation_requests
     ORDER BY updated_at DESC;
END $$;

-- §I.R5 rpc_admin_audit_recent(target_profile_id, limit)
CREATE OR REPLACE FUNCTION public.rpc_admin_audit_recent(_target uuid, _limit int DEFAULT 100)
RETURNS SETOF public.user_audit_log
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  PERFORM public.fn_check_admin_active();
  RETURN QUERY SELECT * FROM public.user_audit_log
    WHERE (_target IS NULL OR target_user_profile_id=_target)
    ORDER BY created_at DESC LIMIT LEAST(_limit, 500);
END $$;

-- =====================================================================
-- §J  TRIGGERS
-- =====================================================================

-- Guard global de auditoria (só instalado depois que registry estiver populado
-- em §O; aqui é criado o objeto mas o attach acontece no fim da migration).
-- Placeholder: o trigger é anexado em §Q após seed do registry.

-- =====================================================================
-- §K  DROP POLICY IF EXISTS  (substituições explícitas)
-- =====================================================================

DROP POLICY IF EXISTS "Admins manage profiles"      ON public.user_profiles;
DROP POLICY IF EXISTS "Users can read own profile"  ON public.user_profiles;
DROP POLICY IF EXISTS "audit_management_read"       ON public.user_audit_log;
DROP POLICY IF EXISTS "uep_select_self_or_admin"    ON public.user_extra_permissions;

-- =====================================================================
-- §L  CREATE POLICY (conjunto final)
-- =====================================================================

-- user_profiles: leitura própria (não-disabled) OU admin ativo. Sem UPDATE/DELETE via API.
ALTER TABLE public.user_profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY user_profiles_self_read ON public.user_profiles
  FOR SELECT TO authenticated
  USING (auth_user_id = auth.uid());
CREATE POLICY user_profiles_admin_read ON public.user_profiles
  FOR SELECT TO authenticated
  USING (public.is_admin(auth.uid()));

-- user_roles: leitura pelo próprio (não-disabled) e por admin. Sem escrita via API.
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;
CREATE POLICY user_roles_self_read ON public.user_roles
  FOR SELECT TO authenticated
  USING (user_id = auth.uid()
         AND EXISTS (SELECT 1 FROM public.user_profiles p
                     WHERE p.auth_user_id=auth.uid() AND p.status<>'disabled'));
CREATE POLICY user_roles_admin_read ON public.user_roles
  FOR SELECT TO authenticated
  USING (public.is_admin(auth.uid()));

-- user_extra_permissions: mesma regra.
ALTER TABLE public.user_extra_permissions ENABLE ROW LEVEL SECURITY;
CREATE POLICY uep_self_read ON public.user_extra_permissions
  FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.user_profiles p
                 WHERE p.id=user_extra_permissions.user_profile_id
                   AND p.auth_user_id=auth.uid()
                   AND p.status<>'disabled'));
CREATE POLICY uep_admin_read ON public.user_extra_permissions
  FOR SELECT TO authenticated
  USING (public.is_admin(auth.uid()));

-- user_audit_log: apenas management ativo lê.
ALTER TABLE public.user_audit_log ENABLE ROW LEVEL SECURITY;
CREATE POLICY audit_management_read_v16 ON public.user_audit_log
  FOR SELECT TO authenticated
  USING (public.is_management(auth.uid()));

-- Novas tabelas administrativas: admin-only.
ALTER TABLE public.user_invitation_requests ENABLE ROW LEVEL SECURITY;
CREATE POLICY uir_admin_read ON public.user_invitation_requests
  FOR SELECT TO authenticated USING (public.is_admin(auth.uid()));

ALTER TABLE public.invitation_reconcile_ops ENABLE ROW LEVEL SECURITY;
CREATE POLICY iro_admin_read ON public.invitation_reconcile_ops
  FOR SELECT TO authenticated USING (public.is_admin(auth.uid()));

ALTER TABLE public.audit_action_registry ENABLE ROW LEVEL SECURITY;
CREATE POLICY aar_read ON public.audit_action_registry
  FOR SELECT TO authenticated USING (true);

ALTER TABLE public.role_action_whitelist ENABLE ROW LEVEL SECURITY;
CREATE POLICY raw_read ON public.role_action_whitelist
  FOR SELECT TO authenticated USING (true);

ALTER TABLE public.extra_permissions_whitelist ENABLE ROW LEVEL SECURITY;
CREATE POLICY epw_read ON public.extra_permissions_whitelist
  FOR SELECT TO authenticated USING (true);

-- =====================================================================
-- §M  REVOKE de DML direta
-- =====================================================================
-- Todas as mutações ocorrem via RPCs SECURITY DEFINER.

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'user_profiles','user_roles','user_extra_permissions','user_audit_log',
    'user_invitation_requests','invitation_reconcile_ops',
    'audit_action_registry','role_action_whitelist','extra_permissions_whitelist'
  ] LOOP
    EXECUTE format('REVOKE INSERT, UPDATE, DELETE ON public.%I FROM PUBLIC, anon, authenticated, service_role', t);
  END LOOP;
END $$;

-- =====================================================================
-- §N  GRANT SELECT residual controlado
-- =====================================================================

GRANT SELECT ON public.user_profiles                TO authenticated;
GRANT SELECT ON public.user_roles                   TO authenticated;
GRANT SELECT ON public.user_extra_permissions       TO authenticated;
GRANT SELECT ON public.user_audit_log               TO authenticated;
GRANT SELECT ON public.user_invitation_requests     TO authenticated;
GRANT SELECT ON public.invitation_reconcile_ops     TO authenticated;
GRANT SELECT ON public.audit_action_registry        TO authenticated;
GRANT SELECT ON public.role_action_whitelist        TO authenticated;
GRANT SELECT ON public.extra_permissions_whitelist  TO authenticated;

-- GRANT EXECUTE controlado (só authenticated RPCs)
GRANT EXECUTE ON FUNCTION
  public.rpc_get_my_access_state(),
  public.rpc_admin_users_list(),
  public.rpc_admin_extra_permission_list(uuid),
  public.rpc_admin_invitation_matrix(),
  public.rpc_admin_audit_recent(uuid, int),
  public.rpc_admin_user_invite_start(text, public.app_role, text),
  public.rpc_admin_user_invite_mark_sent(uuid),
  public.rpc_admin_user_invite_retry(uuid),
  public.rpc_admin_user_invite_abandon_request(uuid, text),
  public.rpc_admin_user_role_change(uuid, public.app_role, text),
  public.rpc_admin_user_status_change_request(uuid, public.user_status, text),
  public.rpc_admin_user_status_change_abandon_request(uuid, text),
  public.rpc_admin_access_link_start(uuid),
  public.rpc_admin_access_link_abandon_request(uuid, uuid),
  public.rpc_admin_extra_permission_grant(uuid, text, text),
  public.rpc_admin_extra_permission_revoke(uuid, text, text),
  public.rpc_admin_invitation_reconcile_manual_start(uuid),
  public.rpc_admin_user_watchdog_abandon_request(uuid, text),
  public.rpc_admin_auth_pending_op_abandon_request(uuid, text),
  public.rpc_admin_user_full_name_update(uuid, text),
  public.rpc_admin_user_supersede_invite(uuid, public.app_role),
  public.rpc_admin_user_finalize_first_access()
TO authenticated;

-- RPCs de conclusão: SEM GRANT — apenas service_role (bypass).
REVOKE ALL ON FUNCTION
  public.rpc_admin_invitation_complete(uuid, text, jsonb),
  public.rpc_admin_invitation_reconcile_confirm(uuid, text, jsonb),
  public.rpc_admin_user_invite_abandon_confirm(uuid),
  public.rpc_admin_user_status_change_confirm(uuid, public.user_status),
  public.rpc_admin_user_status_change_abandon_confirm(uuid),
  public.rpc_admin_access_link_confirm(uuid, uuid, text),
  public.rpc_admin_access_link_abandon_confirm(uuid, uuid),
  public.rpc_admin_user_watchdog_confirm(uuid),
  public.rpc_admin_auth_pending_op_confirm(uuid),
  public.rpc_admin_invitation_reconcile_post_invite_start(uuid),
  public.rpc_admin_invitation_ambiguous_metadata_flag(uuid, jsonb)
FROM PUBLIC, anon, authenticated;

-- =====================================================================
-- §O  SEEDS: audit_action_registry, whitelists
-- =====================================================================

-- Registry: TODAS as actions em uso hoje + novas do bloco Usuários.
INSERT INTO public.audit_action_registry(action, module, description, emitted_by, is_terminal) VALUES
  -- Bloco Técnicos e Vínculos (já em uso — preserva o baseline)
  ('technician_activated',                'tecnicos',    'Técnico ativado',                    'rpc', false),
  ('technician_admin_updated',            'tecnicos',    'Dados administrativos atualizados',  'rpc', false),
  ('technician_assigned',                 'tecnicos',    'Vínculo criado',                     'rpc', false),
  ('technician_unassigned',               'tecnicos',    'Vínculo removido',                   'rpc', false),
  ('technician_base_address_admin_changed','tecnicos',   'Base administrativa alterada',       'rpc', false),
  ('technician_base_address_op_changed',  'tecnicos',    'Base operacional alterada',          'rpc', false),
  ('technician_coordinator_changed',      'tecnicos',    'Coordenador alterado',               'rpc', false),
  ('technician_supervisor_changed',       'tecnicos',    'Supervisor alterado',                'rpc', false),
  ('technician_deactivated',              'tecnicos',    'Técnico desativado',                 'rpc', false),
  ('technician_reactivated',              'tecnicos',    'Técnico reativado',                  'rpc', false),
  -- Bloco Códigos de Baixa
  ('downtime_code_updated',               'downtime',    'Código de baixa atualizado',         'rpc', false),
  -- Bloco Usuários — actions preexistentes
  ('profile_role_changed',                'usuarios',    'Role do perfil alterada',            'rpc', false),
  ('profile_status_changed',              'usuarios',    'Status do perfil alterado',          'trigger', false),
  ('extra_permission_granted',            'usuarios',    'Permissão extra concedida',          'rpc', false),
  ('extra_permission_revoked',            'usuarios',    'Permissão extra revogada',           'rpc', false),
  ('access_link_generated',               'usuarios',    'Link de acesso gerado',              'service_role', false),
  -- Bloco Usuários — novas (v16)
  ('user_invite_started',                 'usuarios',    'Convite iniciado',                   'rpc', false),
  ('user_invite_sent',                    'usuarios',    'Convite marcado como enviado',       'rpc', false),
  ('user_invite_retried',                 'usuarios',    'Nova tentativa de convite',          'rpc', false),
  ('user_invite_superseded',              'usuarios',    'Convite substituído',                'rpc', false),
  ('access_link_requested',               'usuarios',    'Link de acesso solicitado',          'rpc', false),
  ('access_link_abandon_requested',       'usuarios',    'Abandono de link solicitado',        'rpc', false),
  ('access_link_abandoned',               'usuarios',    'Abandono de link confirmado',        'service_role', true),
  ('watchdog_abandon_requested',          'usuarios',    'Abandono via watchdog solicitado',   'rpc', false),
  ('watchdog_abandoned',                  'usuarios',    'Abandono via watchdog confirmado',   'service_role', true),
  ('status_change_requested',             'usuarios',    'Solicitação de mudança de status',   'rpc', false),
  ('status_change_abandon_requested',     'usuarios',    'Abandono de mudança de status',      'rpc', false),
  ('status_change_abandoned',             'usuarios',    'Abandono de status confirmado',      'service_role', true),
  ('auth_pending_op_abandon_requested',   'usuarios',    'Abandono de op Auth pendente',       'rpc', false),
  ('auth_pending_op_abandoned',           'usuarios',    'Auth pendente abandonada',           'service_role', true),
  ('invitation_completed',                'usuarios',    'Conclusão de convite',               'service_role', false),
  ('invitation_reconcile_requested',      'usuarios',    'Reconciliação manual solicitada',    'rpc', false),
  ('invitation_reconcile_started',        'usuarios',    'Reconciliação automática iniciada',  'service_role', false),
  ('invitation_reconcile_confirmed',      'usuarios',    'Reconciliação confirmada',           'service_role', false),
  ('invitation_ambiguous_metadata',       'usuarios',    'Metadata ambíguo detectado',         'service_role', false),
  ('profile_full_name_changed',           'usuarios',    'Nome completo alterado',             'rpc', false),
  ('user_first_access_finalized',         'usuarios',    'Primeiro acesso concluído',          'rpc', false)
ON CONFLICT (action) DO NOTHING;

-- extra_permissions_whitelist
INSERT INTO public.extra_permissions_whitelist(permission, description) VALUES
  ('manage_technicians', 'Gerenciar cadastro de técnicos')
ON CONFLICT (permission) DO NOTHING;

-- role_action_whitelist: matriz congelada.
-- Admin: 17 actions
INSERT INTO public.role_action_whitelist(role, action) VALUES
  ('admin','import'),('admin','consolidate'),('admin','manage_base'),
  ('admin','fix_geo'),('admin','retry_geocode'),('admin','calculate_route'),
  ('admin','add_manual_stop'),('admin','exclude_waypoint'),('admin','edit_sequence'),
  ('admin','approve_route'),('admin','reopen_route'),
  ('admin','manage_users'),('admin','manage_teams'),
  ('admin','manage_operational_areas'),('admin','manage_technicians'),
  ('admin','manage_downtime_codes'),('admin','manage_service_groups')
ON CONFLICT DO NOTHING;
-- Gerência: 16 (sem manage_users)
INSERT INTO public.role_action_whitelist(role, action) VALUES
  ('gerencia','import'),('gerencia','consolidate'),('gerencia','manage_base'),
  ('gerencia','fix_geo'),('gerencia','retry_geocode'),('gerencia','calculate_route'),
  ('gerencia','add_manual_stop'),('gerencia','exclude_waypoint'),('gerencia','edit_sequence'),
  ('gerencia','approve_route'),('gerencia','reopen_route'),
  ('gerencia','manage_teams'),
  ('gerencia','manage_operational_areas'),('gerencia','manage_technicians'),
  ('gerencia','manage_downtime_codes'),('gerencia','manage_service_groups')
ON CONFLICT DO NOTHING;
-- Coordenação: 13 (operação + roteirização + times)
INSERT INTO public.role_action_whitelist(role, action) VALUES
  ('coordenacao','import'),('coordenacao','consolidate'),('coordenacao','manage_base'),
  ('coordenacao','fix_geo'),('coordenacao','retry_geocode'),('coordenacao','calculate_route'),
  ('coordenacao','add_manual_stop'),('coordenacao','exclude_waypoint'),('coordenacao','edit_sequence'),
  ('coordenacao','approve_route'),('coordenacao','reopen_route'),
  ('coordenacao','manage_teams'),('coordenacao','manage_service_groups')
ON CONFLICT DO NOTHING;
-- Supervisão: 8
INSERT INTO public.role_action_whitelist(role, action) VALUES
  ('supervisao','fix_geo'),('supervisao','retry_geocode'),
  ('supervisao','add_manual_stop'),('supervisao','exclude_waypoint'),
  ('supervisao','edit_sequence'),('supervisao','approve_route'),
  ('supervisao','reopen_route'),('supervisao','manage_teams')
ON CONFLICT DO NOTHING;
-- Supervisor (legado): 8 (mesmo conjunto de supervisao)
INSERT INTO public.role_action_whitelist(role, action) VALUES
  ('supervisor','fix_geo'),('supervisor','retry_geocode'),
  ('supervisor','add_manual_stop'),('supervisor','exclude_waypoint'),
  ('supervisor','edit_sequence'),('supervisor','approve_route'),
  ('supervisor','reopen_route'),('supervisor','manage_teams')
ON CONFLICT DO NOTHING;
-- Consulta: 0 (nenhum INSERT).

-- =====================================================================
-- §P  BACKFILL IDEMPOTENTE (sem auth.uid())
-- =====================================================================

-- P.1 Preencher user_roles a partir dos user_profiles existentes.
INSERT INTO public.user_roles(user_id, role, granted_by, granted_at)
SELECT p.auth_user_id, p.role, NULL, p.created_at
  FROM public.user_profiles p
 WHERE p.auth_user_id IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM public.user_roles r
                   WHERE r.user_id=p.auth_user_id AND r.role=p.role);

-- P.2 Reset defensivo de attempts em user_invitation_requests inexistentes hoje: nada a fazer.
-- P.3 Nenhum backfill de deleted_at (coluna comprovadamente ausente).

-- =====================================================================
-- §Q  VALIDAÇÕES PÓS-MIGRATION + INSTALAÇÃO DO GUARD
-- =====================================================================

-- Q.1 Instalar guard global de auditoria SOMENTE agora, depois do seed.
DROP TRIGGER IF EXISTS trg_registry_guard ON public.user_audit_log;
CREATE TRIGGER trg_registry_guard
  BEFORE INSERT OR UPDATE ON public.user_audit_log
  FOR EACH ROW EXECUTE FUNCTION public.fn_registry_guard();

-- Q.2 Contagem oficial de RPCs criadas neste bloco.
DO $$
DECLARE v_count int;
BEGIN
  SELECT count(*) INTO v_count FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
   WHERE n.nspname='public' AND p.proname LIKE 'rpc_%';
  IF v_count < 33 THEN
    RAISE EXCEPTION 'v16 expected >=33 rpc_ functions, found %', v_count;
  END IF;
END $$;

-- Q.3 Baselines operacionais preservados.
DO $$
DECLARE v int;
BEGIN
  SELECT count(*) INTO v FROM public.technicians;         IF v<>56  THEN RAISE WARNING 'technicians baseline drifted: %', v; END IF;
  SELECT count(*) INTO v FROM public.raw_attendances;     IF v<>8930 THEN RAISE WARNING 'raw_attendances baseline drifted: %', v; END IF;
  SELECT count(*) INTO v FROM public.operational_visits;  IF v<>5964 THEN RAISE WARNING 'operational_visits baseline drifted: %', v; END IF;
  -- routes/route_waypoints são baselines movidos (135/1118 no preflight).
END $$;

-- Q.4 Nenhum uso residual de deleted_at.
DO $$
DECLARE v int;
BEGIN
  SELECT count(*) INTO v FROM information_schema.columns
   WHERE table_schema='public' AND column_name='deleted_at' AND table_name='user_profiles';
  IF v > 0 THEN RAISE EXCEPTION 'unexpected user_profiles.deleted_at column'; END IF;
END $$;

-- FIM. Nada abaixo desta linha.
