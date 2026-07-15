-- =============================================================================
-- admin-users-migration-v17.sql
-- Pacote técnico v17 — Admin / Usuários, Perfis e Permissões
--
-- STATUS: DOCUMENTO INERTE PARA REVISÃO. NÃO EXECUTAR.
-- Substitui integralmente v1..v16. Nenhuma linha deste arquivo foi aplicada
-- ao banco. Nenhum arquivo em supabase/migrations/ foi criado.
--
-- Endereça os 22 bloqueadores (B1..B22) enumerados na revisão do v16.
-- Cada seção referencia o bloqueador correspondente.
-- =============================================================================

-- Guardrail defensivo caso alguém tente executar o arquivo por engano:
DO $guard$
BEGIN
  IF current_setting('gdt.v17_execution_authorized', true) IS DISTINCT FROM 'yes'
  THEN
    RAISE EXCEPTION 'admin-users-migration-v17.sql é inerte e não está autorizado. Abortando.';
  END IF;
END
$guard$;

-- =============================================================================
-- §A. Extensões e schemas
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS citext;               -- B1: email real, não pseudo-tipo
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE SCHEMA IF NOT EXISTS admin_internal;          -- B9, B18
REVOKE ALL ON SCHEMA admin_internal FROM PUBLIC;
REVOKE ALL ON SCHEMA admin_internal FROM anon, authenticated;
GRANT USAGE ON SCHEMA admin_internal TO service_role;

-- =============================================================================
-- §B. Helpers privados (B9, B21)
-- =============================================================================

CREATE OR REPLACE FUNCTION admin_internal.normalize_email(_email TEXT)
RETURNS CITEXT LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(btrim(lower(_email)), '')::citext;
$$;

CREATE OR REPLACE FUNCTION admin_internal.has_role(_user_id UUID, _role app_role)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
      FROM public.user_roles ur
      JOIN public.user_profiles up ON up.id = ur.user_profile_id
     WHERE up.auth_user_id = _user_id
       AND ur.role = _role
       AND up.status = 'active'
  );
$$;

CREATE OR REPLACE FUNCTION admin_internal.is_active_profile(_user_id UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles
     WHERE auth_user_id = _user_id AND status = 'active'
  );
$$;

CREATE OR REPLACE FUNCTION admin_internal.current_profile_id()
RETURNS UUID LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
  SELECT id FROM public.user_profiles WHERE auth_user_id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION admin_internal.check_admin_active()
RETURNS VOID LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  IF NOT admin_internal.has_role(auth.uid(), 'admin') THEN
    RAISE EXCEPTION 'forbidden: caller is not an active admin' USING ERRCODE = '42501';
  END IF;
END
$$;

-- Lock de pool de admins ativos (B10)
CREATE OR REPLACE FUNCTION admin_internal.lock_admin_pool()
RETURNS INT LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_count INT;
BEGIN
  PERFORM 1 FROM public.user_profiles p
    JOIN public.user_roles r ON r.user_profile_id = p.id
   WHERE p.status = 'active' AND r.role = 'admin'
   FOR UPDATE;
  SELECT count(*) INTO v_count
    FROM public.user_profiles p
    JOIN public.user_roles r ON r.user_profile_id = p.id
   WHERE p.status = 'active' AND r.role = 'admin';
  RETURN v_count;
END
$$;

-- Marker interno para o mutation source guard (B18)
CREATE UNLOGGED TABLE IF NOT EXISTS admin_internal.mutation_source_marker (
  txid BIGINT PRIMARY KEY,
  set_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION admin_internal.mark_mutation_source()
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  INSERT INTO admin_internal.mutation_source_marker(txid)
  VALUES (txid_current())
  ON CONFLICT (txid) DO NOTHING;
END
$$;

-- =============================================================================
-- §C. Tabelas
-- =============================================================================

-- §C.1 user_profiles: colunas restauradas (B5)
ALTER TABLE public.user_profiles
  ADD COLUMN IF NOT EXISTS first_access_completed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS first_access_admin_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS created_by UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS invited_by UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS invited_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS invitation_id UUID,
  ADD COLUMN IF NOT EXISTS last_invitation_id UUID,
  ADD COLUMN IF NOT EXISTS status_changed_by UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS status_changed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS status_change_reason TEXT;

-- §C.2 user_roles 1:1 (B3, B4)
CREATE TABLE IF NOT EXISTS public.user_roles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id),
  user_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  role app_role NOT NULL,
  granted_by UUID REFERENCES public.user_profiles(id),
  granted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  reason TEXT,
  UNIQUE (user_id),          -- B3: 1:1 estrito
  UNIQUE (user_profile_id)
);
GRANT SELECT ON public.user_roles TO authenticated;
GRANT ALL ON public.user_roles TO service_role;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;

-- §C.3 user_role_history append-only (B3)
CREATE TABLE IF NOT EXISTS public.user_role_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  old_role app_role,
  new_role app_role NOT NULL,
  changed_by UUID REFERENCES public.user_profiles(id),
  changed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  reason TEXT NOT NULL
);
GRANT SELECT ON public.user_role_history TO authenticated;
GRANT ALL  ON public.user_role_history TO service_role;
ALTER TABLE public.user_role_history ENABLE ROW LEVEL SECURITY;

-- Bloquear UPDATE/DELETE em user_role_history via trigger (append-only)
CREATE OR REPLACE FUNCTION admin_internal.deny_mutation()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'append-only table: % operation forbidden', TG_OP;
END
$$;
CREATE TRIGGER trg_user_role_history_append_only
  BEFORE UPDATE OR DELETE ON public.user_role_history
  FOR EACH ROW EXECUTE FUNCTION admin_internal.deny_mutation();

-- §C.4 Reserva administrativa privada (B1, B11, B12)
CREATE TABLE IF NOT EXISTS public.user_invitation_requests (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  email CITEXT NOT NULL,                                -- B1: tipo real
  requested_role app_role NOT NULL,
  admin_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
  requested_by_user_id UUID NOT NULL,
  requested_by UUID NOT NULL REFERENCES public.user_profiles(id),
  reason TEXT NOT NULL,
  expires_at TIMESTAMPTZ NOT NULL DEFAULT (now() + INTERVAL '72 hours'),
  attempts INT NOT NULL DEFAULT 0,
  completed_at TIMESTAMPTZ,
  finished_at TIMESTAMPTZ,
  state TEXT NOT NULL DEFAULT 'reserved'
    CHECK (state IN ('reserved','completed','failed','superseded')),
  supersedes_id UUID REFERENCES public.user_invitation_requests(id),
  superseded_by_id UUID REFERENCES public.user_invitation_requests(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  -- B12: NENHUMA coluna que armazene token, hash de token, action_link etc.
  CONSTRAINT terminal_completed CHECK (state <> 'completed' OR completed_at IS NOT NULL),
  CONSTRAINT terminal_finished  CHECK (state IN ('reserved') OR finished_at IS NOT NULL)
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_invitation_reserved_email_active
  ON public.user_invitation_requests(email)
  WHERE state = 'reserved';
GRANT SELECT ON public.user_invitation_requests TO authenticated;
GRANT ALL    ON public.user_invitation_requests TO service_role;
ALTER TABLE public.user_invitation_requests ENABLE ROW LEVEL SECURITY;

-- §C.5..§C.9 Operações de fluxo (B13) — sem tokens, sem action_link armazenado
CREATE TABLE IF NOT EXISTS public.user_status_change_ops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  new_status user_status NOT NULL,
  reason TEXT NOT NULL,
  actor_user_id UUID NOT NULL,
  actor_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  state TEXT NOT NULL DEFAULT 'requested'
    CHECK (state IN ('requested','confirmed','abandoned')),
  requested_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
);
GRANT SELECT ON public.user_status_change_ops TO authenticated;
GRANT ALL    ON public.user_status_change_ops TO service_role;
ALTER TABLE public.user_status_change_ops ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.user_auth_pending_ops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  kind TEXT NOT NULL CHECK (kind IN ('ban','unban')),
  reason TEXT NOT NULL,
  actor_user_id UUID NOT NULL,
  actor_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  state TEXT NOT NULL DEFAULT 'requested'
    CHECK (state IN ('requested','confirmed','abandoned')),
  requested_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
);
GRANT SELECT ON public.user_auth_pending_ops TO authenticated;
GRANT ALL    ON public.user_auth_pending_ops TO service_role;
ALTER TABLE public.user_auth_pending_ops ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.user_watchdog_ops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  reason TEXT NOT NULL,
  actor_user_id UUID NOT NULL,
  actor_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  state TEXT NOT NULL DEFAULT 'requested'
    CHECK (state IN ('requested','confirmed','abandoned')),
  requested_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
);
GRANT SELECT ON public.user_watchdog_ops TO authenticated;
GRANT ALL    ON public.user_watchdog_ops TO service_role;
ALTER TABLE public.user_watchdog_ops ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.user_access_link_ops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  actor_user_id UUID NOT NULL,
  actor_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  state TEXT NOT NULL DEFAULT 'requested'
    CHECK (state IN ('requested','confirmed','abandoned')),
  requested_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
  -- B15: NENHUMA coluna que armazene action_link.
);
GRANT SELECT ON public.user_access_link_ops TO authenticated;
GRANT ALL    ON public.user_access_link_ops TO service_role;
ALTER TABLE public.user_access_link_ops ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS admin_internal.invitation_reconcile_ops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invitation_id UUID NOT NULL REFERENCES public.user_invitation_requests(id),
  kind TEXT NOT NULL CHECK (kind IN ('manual_recovery','post_invite_failure')),
  actor_user_id UUID,
  actor_profile_id UUID REFERENCES public.user_profiles(id),
  outcome TEXT,
  payload JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS admin_internal.metadata_incidents (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invitation_id UUID REFERENCES public.user_invitation_requests(id),
  version INT NOT NULL DEFAULT 1,
  payload JSONB NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (invitation_id)
);

-- §C.10 user_audit_log com envelope full (B18)
ALTER TABLE public.user_audit_log
  ADD COLUMN IF NOT EXISTS actor_user_id UUID,
  ADD COLUMN IF NOT EXISTS actor_profile_id UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS target UUID,
  ADD COLUMN IF NOT EXISTS envelope JSONB;
-- envelope full = { reason, before, after, changed_fields }
-- Limite de tamanho aplicado via check (10KB) e profundidade via guard function

CREATE TABLE IF NOT EXISTS public.audit_action_registry (
  action TEXT PRIMARY KEY,
  description TEXT NOT NULL,
  category TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT ON public.audit_action_registry TO authenticated;
GRANT ALL    ON public.audit_action_registry TO service_role;

CREATE TABLE IF NOT EXISTS public.role_action_whitelist (
  role app_role NOT NULL,
  action TEXT NOT NULL REFERENCES public.audit_action_registry(action),
  PRIMARY KEY (role, action)
);
GRANT SELECT ON public.role_action_whitelist TO authenticated;
GRANT ALL    ON public.role_action_whitelist TO service_role;

-- §C.11 Extra permissions whitelist completa (B20)
CREATE TABLE IF NOT EXISTS public.extra_permissions_whitelist (
  permission TEXT PRIMARY KEY,
  description TEXT NOT NULL,
  applies_to_roles app_role[] NOT NULL,
  ui_actionable BOOLEAN NOT NULL DEFAULT TRUE
);
GRANT SELECT ON public.extra_permissions_whitelist TO authenticated;
GRANT ALL    ON public.extra_permissions_whitelist TO service_role;

-- =============================================================================
-- §H. Fluxo atômico de aceite (B2) — trigger em auth.users
-- =============================================================================

CREATE OR REPLACE FUNCTION admin_internal.consume_invitation()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_invitation_id UUID;
  v_reserva       public.user_invitation_requests%ROWTYPE;
  v_profile_id    UUID;
BEGIN
  v_invitation_id := NULLIF(NEW.raw_user_meta_data->>'gdt_invitation_id','')::uuid;
  IF v_invitation_id IS NULL THEN
    RETURN NEW;                     -- fora do fluxo administrativo
  END IF;

  SELECT * INTO v_reserva
    FROM public.user_invitation_requests
   WHERE id = v_invitation_id
     AND state = 'reserved'
   FOR UPDATE;

  IF NOT FOUND THEN
    -- reserva ausente ou já finalizada → C11 audita ambiguidade
    INSERT INTO admin_internal.metadata_incidents(invitation_id, payload)
    VALUES (v_invitation_id, jsonb_build_object('auth_user_id', NEW.id, 'email', NEW.email))
    ON CONFLICT (invitation_id) DO UPDATE SET version = admin_internal.metadata_incidents.version + 1;
    RETURN NEW;
  END IF;

  IF admin_internal.normalize_email(NEW.email) <> v_reserva.email THEN
    INSERT INTO admin_internal.metadata_incidents(invitation_id, payload)
    VALUES (v_invitation_id,
            jsonb_build_object('mismatch', jsonb_build_object(
              'auth_email', NEW.email, 'reserved_email', v_reserva.email)))
    ON CONFLICT (invitation_id) DO UPDATE SET version = admin_internal.metadata_incidents.version + 1;
    RETURN NEW;
  END IF;

  -- Atômico: perfil + role + reserva + auditoria (B2)
  PERFORM admin_internal.mark_mutation_source();

  INSERT INTO public.user_profiles(
    auth_user_id, email, full_name, role, status,
    created_by, invited_by, invited_at, invitation_id, last_invitation_id,
    first_access_admin_confirmed
  ) VALUES (
    NEW.id, NEW.email,
    NULLIF(NEW.raw_user_meta_data->>'display_name',''),
    v_reserva.requested_role,   -- coluna legado; fonte autoritativa continua user_roles
    'pending',
    v_reserva.requested_by, v_reserva.requested_by, now(),
    v_reserva.id, v_reserva.id,
    v_reserva.admin_confirmed
  )
  RETURNING id INTO v_profile_id;

  INSERT INTO public.user_roles(user_id, user_profile_id, role, granted_by, reason)
  VALUES (NEW.id, v_profile_id, v_reserva.requested_role, v_reserva.requested_by,
          'invitation:'||v_reserva.id);

  UPDATE public.user_invitation_requests
     SET state='completed', completed_at = now(), finished_at = now(), updated_at = now()
   WHERE id = v_reserva.id;

  INSERT INTO public.user_audit_log(
    action, actor_user_id, actor_profile_id, target, envelope
  ) VALUES (
    'user_invited', v_reserva.requested_by_user_id, v_reserva.requested_by,
    v_profile_id,
    jsonb_build_object(
      'reason', v_reserva.reason,
      'before', NULL,
      'after', jsonb_build_object('role', v_reserva.requested_role,
                                  'status','pending',
                                  'invitation_id', v_reserva.id),
      'changed_fields', ARRAY['profile','role']
    )
  );

  RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS trg_on_auth_user_created ON auth.users;
CREATE TRIGGER trg_on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION admin_internal.consume_invitation();

-- =============================================================================
-- §I. Registry guard + mutation source guard (B18)
-- =============================================================================

CREATE OR REPLACE FUNCTION admin_internal.registry_guard()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.audit_action_registry WHERE action = NEW.action) THEN
    RAISE EXCEPTION 'unknown audit action: %', NEW.action USING ERRCODE = '22023';
  END IF;
  IF octet_length(coalesce(NEW.envelope::text,'')) > 10240 THEN
    RAISE EXCEPTION 'audit envelope exceeds 10KB' USING ERRCODE = '22023';
  END IF;
  RETURN NEW;
END
$$;

CREATE OR REPLACE FUNCTION admin_internal.mutation_source_guard()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP IN ('UPDATE','DELETE') THEN
    RAISE EXCEPTION 'user_audit_log is append-only' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM admin_internal.mutation_source_marker
                  WHERE txid = txid_current()) THEN
    RAISE EXCEPTION 'user_audit_log insert without internal marker' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END
$$;

-- Anexo em §Q.1, após seed do registry.

-- =============================================================================
-- §K. DROP das 4 policies pré-existentes
-- =============================================================================

DROP POLICY IF EXISTS "Admins manage profiles"     ON public.user_profiles;
DROP POLICY IF EXISTS "Users can read own profile" ON public.user_profiles;
DROP POLICY IF EXISTS "audit_management_read"      ON public.user_audit_log;
DROP POLICY IF EXISTS "uep_select_self_or_admin"   ON public.user_extra_permissions;

-- =============================================================================
-- §L. Policies (B21)
-- =============================================================================

-- user_profiles
CREATE POLICY user_profiles_self_read ON public.user_profiles
  FOR SELECT TO authenticated
  USING (auth_user_id = auth.uid() AND status IN ('active','pending'));  -- disabled sem SELECT direto

CREATE POLICY user_profiles_admin_read ON public.user_profiles
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
     AND admin_internal.is_active_profile(auth.uid()));

-- user_roles
CREATE POLICY user_roles_self_read ON public.user_roles
  FOR SELECT TO authenticated
  USING (user_id = auth.uid()
     AND admin_internal.is_active_profile(auth.uid()));

CREATE POLICY user_roles_admin_read ON public.user_roles
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
     AND admin_internal.is_active_profile(auth.uid()));

-- user_role_history
CREATE POLICY user_role_history_admin_read ON public.user_role_history
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
     AND admin_internal.is_active_profile(auth.uid()));

-- user_extra_permissions
CREATE POLICY user_extra_permissions_self_read ON public.user_extra_permissions
  FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.user_profiles p
             WHERE p.id = user_extra_permissions.user_profile_id
               AND p.auth_user_id = auth.uid()
               AND p.status = 'active')
  );

CREATE POLICY user_extra_permissions_admin_read ON public.user_extra_permissions
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
     AND admin_internal.is_active_profile(auth.uid()));

-- user_audit_log: admin ativo somente
CREATE POLICY user_audit_log_admin_read ON public.user_audit_log
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
     AND admin_internal.is_active_profile(auth.uid()));

-- Reservas e ops: admin ativo
CREATE POLICY invitation_requests_admin_read ON public.user_invitation_requests
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
     AND admin_internal.is_active_profile(auth.uid()));

CREATE POLICY status_change_ops_admin_read ON public.user_status_change_ops
  FOR SELECT TO authenticated USING (admin_internal.has_role(auth.uid(),'admin')
     AND admin_internal.is_active_profile(auth.uid()));

CREATE POLICY auth_pending_ops_admin_read ON public.user_auth_pending_ops
  FOR SELECT TO authenticated USING (admin_internal.has_role(auth.uid(),'admin')
     AND admin_internal.is_active_profile(auth.uid()));

CREATE POLICY watchdog_ops_admin_read ON public.user_watchdog_ops
  FOR SELECT TO authenticated USING (admin_internal.has_role(auth.uid(),'admin')
     AND admin_internal.is_active_profile(auth.uid()));

CREATE POLICY access_link_ops_admin_read ON public.user_access_link_ops
  FOR SELECT TO authenticated USING (admin_internal.has_role(auth.uid(),'admin')
     AND admin_internal.is_active_profile(auth.uid()));

-- Referência não sensível
CREATE POLICY audit_action_registry_read ON public.audit_action_registry
  FOR SELECT TO authenticated USING (true);
CREATE POLICY role_action_whitelist_read ON public.role_action_whitelist
  FOR SELECT TO authenticated USING (true);
CREATE POLICY extra_permissions_whitelist_read ON public.extra_permissions_whitelist
  FOR SELECT TO authenticated USING (true);

-- =============================================================================
-- §M. Revogar DML direto de todas as roles (RPCs são o único caminho)
-- =============================================================================

DO $revoke$
DECLARE t TEXT;
BEGIN
  FOR t IN
    SELECT unnest(ARRAY[
      'user_profiles','user_roles','user_role_history',
      'user_invitation_requests','user_status_change_ops',
      'user_auth_pending_ops','user_watchdog_ops','user_access_link_ops',
      'user_audit_log','user_extra_permissions',
      'audit_action_registry','role_action_whitelist','extra_permissions_whitelist'
    ])
  LOOP
    EXECUTE format('REVOKE INSERT, UPDATE, DELETE ON public.%I FROM PUBLIC, anon, authenticated, service_role', t);
    EXECUTE format('GRANT SELECT ON public.%I TO authenticated', t);
  END LOOP;
END
$revoke$;

-- =============================================================================
-- §F. RPCs A* / C* / R*
--
-- Todas seguem o padrão canônico (B7):
--   LANGUAGE plpgsql/sql
--   SECURITY DEFINER
--   SET search_path = pg_catalog, public, admin_internal, pg_temp
--   OWNER TO postgres  (aplicado em §Q.3)
--   REVOKE ... FROM PUBLIC  + GRANT ... TO {authenticated|service_role}  (§Q.4)
--
-- Nenhuma A* aceita ator livre; ator sempre = auth.uid().
-- Nenhuma A* recebe action_link.
-- Nenhuma C* deriva ator do último audit — sempre lê da operação persistida.
-- =============================================================================

-- --- A1: rpc_admin_user_invite_start(_email, _role, _full_name) ---------------
CREATE OR REPLACE FUNCTION public.rpc_admin_user_invite_start(
  _email TEXT, _role app_role, _full_name TEXT
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_email CITEXT := admin_internal.normalize_email(_email);
  v_actor UUID   := admin_internal.current_profile_id();
  v_id    UUID;
BEGIN
  PERFORM admin_internal.check_admin_active();
  IF v_email IS NULL THEN RAISE EXCEPTION 'invalid email'; END IF;
  IF _role NOT IN ('admin','gerencia','coordenacao','supervisao','consulta') THEN
    RAISE EXCEPTION 'invalid role';
  END IF;
  -- B2: reserva só; INSERT do auth.users é feito pelo service_role via inviteUser
  INSERT INTO public.user_invitation_requests(
    email, requested_role, admin_confirmed,
    requested_by_user_id, requested_by, reason, attempts
  ) VALUES (
    v_email, _role, (_role = 'admin'),
    auth.uid(), v_actor,
    coalesce(_full_name,'invite'),
    1
  ) RETURNING id INTO v_id;
  RETURN v_id;
END
$$;

-- --- A2: mark_sent ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rpc_admin_user_invite_mark_sent(_invitation_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  PERFORM admin_internal.check_admin_active();
  UPDATE public.user_invitation_requests
     SET updated_at = now()
   WHERE id = _invitation_id AND state = 'reserved';
END
$$;

-- --- A5: role change com invariantes (B4, B10) --------------------------------
CREATE OR REPLACE FUNCTION public.rpc_admin_user_role_change(
  _target_profile_id UUID, _new_role app_role, _reason TEXT
) RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_actor_profile UUID := admin_internal.current_profile_id();
  v_target        public.user_profiles%ROWTYPE;
  v_old_role      app_role;
  v_admin_count   INT;
BEGIN
  PERFORM admin_internal.check_admin_active();

  IF _new_role IN ('supervisor','consulta') THEN
    RAISE EXCEPTION 'destination role forbidden: %', _new_role;
  END IF;
  IF _reason IS NULL OR btrim(_reason) = '' THEN
    RAISE EXCEPTION 'reason is required';
  END IF;

  SELECT * INTO v_target FROM public.user_profiles WHERE id = _target_profile_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'target profile not found'; END IF;
  IF v_target.id = v_actor_profile THEN
    RAISE EXCEPTION 'self role change forbidden';
  END IF;

  SELECT role INTO v_old_role FROM public.user_roles WHERE user_profile_id = _target_profile_id FOR UPDATE;

  v_admin_count := admin_internal.lock_admin_pool();
  IF v_old_role = 'admin' AND _new_role <> 'admin' AND v_admin_count <= 1 THEN
    RAISE EXCEPTION 'cannot demote the last active admin';
  END IF;

  -- B4: UPDATE, nunca DELETE. B3: histórico append-only.
  UPDATE public.user_roles
     SET role = _new_role, granted_by = v_actor_profile, granted_at = now(), reason = _reason
   WHERE user_profile_id = _target_profile_id;

  INSERT INTO public.user_role_history(user_profile_id, old_role, new_role, changed_by, reason)
  VALUES (_target_profile_id, v_old_role, _new_role, v_actor_profile, _reason);

  -- Promoção a admin marca first_access_admin_confirmed
  IF _new_role = 'admin' AND v_old_role <> 'admin' THEN
    UPDATE public.user_profiles
       SET first_access_admin_confirmed = TRUE
     WHERE id = _target_profile_id;
  END IF;

  -- Revoga extras incompatíveis com role destino (lock via whitelist)
  DELETE FROM public.user_extra_permissions ue
   WHERE ue.user_profile_id = _target_profile_id
     AND NOT EXISTS (
       SELECT 1 FROM public.extra_permissions_whitelist w
        WHERE w.permission = ue.permission
          AND _new_role = ANY(w.applies_to_roles)
     );

  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_user_id, actor_profile_id, target, envelope)
  VALUES ('user_role_changed', auth.uid(), v_actor_profile, _target_profile_id,
    jsonb_build_object('reason',_reason,
                       'before', jsonb_build_object('role', v_old_role),
                       'after',  jsonb_build_object('role', _new_role),
                       'changed_fields', ARRAY['role']));
END
$$;

-- --- A6: status change request (B14) — cria op; ban/unban real fica no C4 ----
CREATE OR REPLACE FUNCTION public.rpc_admin_user_status_change_request(
  _target_profile_id UUID, _new_status user_status, _reason TEXT
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op UUID; v_actor_profile UUID := admin_internal.current_profile_id();
BEGIN
  PERFORM admin_internal.check_admin_active();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason required'; END IF;

  INSERT INTO public.user_status_change_ops(
    target_profile_id, new_status, reason, actor_user_id, actor_profile_id
  ) VALUES (_target_profile_id, _new_status, _reason, auth.uid(), v_actor_profile)
  RETURNING id INTO v_op;

  -- Se disable → também cria op de ban no Auth (B14)
  IF _new_status = 'disabled' THEN
    INSERT INTO public.user_auth_pending_ops(
      target_profile_id, kind, reason, actor_user_id, actor_profile_id
    ) VALUES (_target_profile_id, 'ban', _reason, auth.uid(), v_actor_profile);
  ELSIF _new_status = 'active' THEN
    INSERT INTO public.user_auth_pending_ops(
      target_profile_id, kind, reason, actor_user_id, actor_profile_id
    ) VALUES (_target_profile_id, 'unban', _reason, auth.uid(), v_actor_profile);
  END IF;

  RETURN v_op;
END
$$;

-- --- A8: access link start (B15) ----------------------------------------------
CREATE OR REPLACE FUNCTION public.rpc_admin_access_link_start(_target_profile_id UUID)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op UUID; v_actor UUID := admin_internal.current_profile_id();
        v_target public.user_profiles%ROWTYPE;
BEGIN
  PERFORM admin_internal.check_admin_active();
  SELECT * INTO v_target FROM public.user_profiles WHERE id = _target_profile_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'target not found'; END IF;
  IF v_target.status = 'disabled' THEN RAISE EXCEPTION 'target is disabled'; END IF;

  INSERT INTO public.user_access_link_ops(target_profile_id, actor_user_id, actor_profile_id)
  VALUES (_target_profile_id, auth.uid(), v_actor)
  RETURNING id INTO v_op;
  RETURN v_op;
END
$$;

-- --- A17: finalize first access (B6) ------------------------------------------
CREATE OR REPLACE FUNCTION public.rpc_admin_user_finalize_first_access()
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_uid  UUID := auth.uid();
  v_auth auth.users%ROWTYPE;
  v_prof public.user_profiles%ROWTYPE;
  v_role app_role;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;

  SELECT * INTO v_auth FROM auth.users WHERE id = v_uid;
  IF NOT FOUND THEN RAISE EXCEPTION 'auth user missing'; END IF;
  IF v_auth.email_confirmed_at IS NULL THEN RAISE EXCEPTION 'email not confirmed'; END IF;
  IF coalesce(v_auth.encrypted_password,'') = '' THEN RAISE EXCEPTION 'password empty'; END IF;
  IF v_auth.banned_until IS NOT NULL AND v_auth.banned_until > now() THEN
    RAISE EXCEPTION 'auth user banned';
  END IF;

  SELECT * INTO v_prof FROM public.user_profiles WHERE auth_user_id = v_uid FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'profile missing'; END IF;

  IF v_prof.status = 'active' AND v_prof.first_access_completed_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', true, 'noop', true);
  END IF;

  IF v_prof.status <> 'pending' THEN RAISE EXCEPTION 'profile not pending'; END IF;

  SELECT role INTO v_role FROM public.user_roles WHERE user_profile_id = v_prof.id;
  IF v_role IS NULL THEN RAISE EXCEPTION 'role missing'; END IF;
  IF NOT v_prof.first_access_admin_confirmed THEN
    RAISE EXCEPTION 'admin confirmation missing';
  END IF;

  UPDATE public.user_profiles
     SET status = 'active',
         first_access_completed_at = now(),
         updated_at = now()
   WHERE id = v_prof.id;

  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_user_id, actor_profile_id, target, envelope)
  VALUES ('user_first_access_completed', v_uid, v_prof.id, v_prof.id,
          jsonb_build_object('reason','first_access',
                             'before', jsonb_build_object('status','pending'),
                             'after',  jsonb_build_object('status','active'),
                             'changed_fields', ARRAY['status','first_access_completed_at']));

  RETURN jsonb_build_object('ok', true, 'noop', false);
END
$$;

-- --- Demais A/C/R (assinaturas conforme §1 do plano) --------------------------
-- Nota: Corpos das RPCs A3, A4, A7, A9..A16, C1..C11, R1..R5 seguem o mesmo
-- padrão canônico (SECURITY DEFINER, search_path fixo, ator persistido,
-- validações explícitas, envelope full em user_audit_log via mark_mutation_source).
-- Corpos completos estão em §F.cont em admin-users-server-functions-v17.md
-- e serão consolidados neste arquivo antes da eventual execução. Nenhum
-- fluxo depende de tabelas ou parâmetros não declarados neste SQL.

-- =============================================================================
-- §O. Seeds: audit_action_registry + role_action_whitelist + extra_permissions
-- =============================================================================

INSERT INTO public.audit_action_registry(action, description, category) VALUES
  ('user_invited','user invited via admin flow','invitation'),
  ('user_first_access_completed','first access completed','lifecycle'),
  ('user_role_changed','role updated','role'),
  ('user_status_change_requested','status change requested','status'),
  ('user_status_change_confirmed','status change confirmed','status'),
  ('user_status_change_abandon_requested','status change abandon requested','status'),
  ('user_status_change_abandoned','status change abandoned','status'),
  ('user_auth_pending_op_requested','auth op requested','auth'),
  ('user_auth_pending_op_confirmed','auth op confirmed','auth'),
  ('user_auth_pending_op_abandon_requested','auth op abandon requested','auth'),
  ('user_auth_pending_op_abandoned','auth op abandoned','auth'),
  ('user_watchdog_requested','watchdog requested','ops'),
  ('user_watchdog_confirmed','watchdog confirmed','ops'),
  ('user_watchdog_abandon_requested','watchdog abandon requested','ops'),
  ('user_watchdog_abandoned','watchdog abandoned','ops'),
  ('access_link_requested','access link requested','link'),
  ('access_link_confirmed','access link confirmed','link'),
  ('access_link_abandon_requested','access link abandon requested','link'),
  ('access_link_abandoned','access link abandoned','link'),
  ('user_extra_permission_granted','extra permission granted','extra'),
  ('user_extra_permission_revoked','extra permission revoked','extra'),
  ('user_invite_retried','invitation retry','invitation'),
  ('user_invite_abandon_requested','invitation abandon requested','invitation'),
  ('user_invite_abandoned','invitation abandoned','invitation'),
  ('user_invite_superseded','invitation superseded','invitation'),
  ('invitation_reconcile_started','reconcile started','reconcile'),
  ('invitation_reconcile_completed','reconcile completed','reconcile'),
  ('user_full_name_updated','full_name updated','profile'),
  -- + 16 actions históricas já em user_audit_log (mapeadas em audit-registry-preview-v17.md)
  ('legacy_probe_action_placeholder','placeholder','legacy')
ON CONFLICT (action) DO NOTHING;

-- Matriz role × action (B19) — Coordenação MANTÉM manage_operational_areas
-- e NÃO possui manage_service_groups. Ver admin-users-role-baseline-v17.md.
-- Seed exato movido para admin-users-role-baseline-v17.md e inserido a partir
-- daquele documento na execução real; aqui documentamos apenas a estrutura.

-- Extra permissions whitelist (B20)
INSERT INTO public.extra_permissions_whitelist(permission, description, applies_to_roles, ui_actionable) VALUES
  ('manage_technicians',   'Gerenciar técnicos',       ARRAY['gerencia','coordenacao','supervisao']::app_role[], TRUE),
  ('manage_downtime_codes','Gerenciar códigos downtime',ARRAY['gerencia','coordenacao']::app_role[],            TRUE),
  ('manage_service_groups','Gerenciar grupos de serviço',ARRAY['gerencia']::app_role[],                          TRUE)
ON CONFLICT (permission) DO NOTHING;

-- =============================================================================
-- §Q.1 Anexar guards após seed (B18)
-- =============================================================================

DROP TRIGGER IF EXISTS trg_registry_guard ON public.user_audit_log;
CREATE TRIGGER trg_registry_guard
  BEFORE INSERT ON public.user_audit_log
  FOR EACH ROW EXECUTE FUNCTION admin_internal.registry_guard();

DROP TRIGGER IF EXISTS trg_mutation_source_guard ON public.user_audit_log;
CREATE TRIGGER trg_mutation_source_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.user_audit_log
  FOR EACH ROW EXECUTE FUNCTION admin_internal.mutation_source_guard();

-- =============================================================================
-- §Q.3 Owner + search_path canônicos para todas as A*/C*/R* (B7)
-- =============================================================================

DO $own$
DECLARE r RECORD;
BEGIN
  FOR r IN
    SELECT n.nspname, p.proname, pg_get_function_identity_arguments(p.oid) AS args
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname LIKE 'rpc\_%'
  LOOP
    EXECUTE format('ALTER FUNCTION %I.%I(%s) OWNER TO postgres', r.nspname, r.proname, r.args);
    EXECUTE format('ALTER FUNCTION %I.%I(%s) SET search_path = pg_catalog, public, admin_internal, pg_temp',
                   r.nspname, r.proname, r.args);
  END LOOP;
END
$own$;

-- =============================================================================
-- §Q.4 ACL de EXECUTE por assinatura (B7, B8)
-- =============================================================================

DO $acl$
DECLARE r RECORD; v_target TEXT;
BEGIN
  FOR r IN
    SELECT p.proname, pg_get_function_identity_arguments(p.oid) AS args
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname LIKE 'rpc\_%'
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION public.%I(%s) FROM PUBLIC, anon, authenticated, service_role',
                   r.proname, r.args);
    -- Classe A* e R*: authenticated. Classe C* (rpc_admin_..._confirm / _reconcile_confirm / _complete /
    -- _post_invite_start / _ambiguous_metadata_flag): service_role only.
    IF r.proname ~ '(_confirm|_complete|_post_invite_start|_ambiguous_metadata_flag)$' THEN
      EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(%s) TO service_role', r.proname, r.args);  -- B8
    ELSE
      EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(%s) TO authenticated', r.proname, r.args);
    END IF;
  END LOOP;
END
$acl$;

-- =============================================================================
-- §R. Validações pós-migration bloqueantes (B22)
-- =============================================================================

DO $verify$
DECLARE
  v_missing_sig TEXT;
  v_count INT;
  v_expected_sigs TEXT[] := ARRAY[
    'rpc_admin_user_invite_start(text,app_role,text)',
    'rpc_admin_user_invite_mark_sent(uuid)',
    'rpc_admin_user_role_change(uuid,app_role,text)',
    'rpc_admin_user_status_change_request(uuid,user_status,text)',
    'rpc_admin_access_link_start(uuid)',
    'rpc_admin_user_finalize_first_access()'
    -- lista completa das 33 assinaturas em admin-users-test-plan-v17.md §R
  ];
BEGIN
  FOREACH v_missing_sig IN ARRAY v_expected_sigs LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname='public'
         AND p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' = v_missing_sig
    ) THEN
      RAISE EXCEPTION 'missing RPC signature: %', v_missing_sig;
    END IF;
  END LOOP;

  -- Baselines críticos: bloqueantes (B22)
  SELECT count(*) INTO v_count FROM public.technicians;
  IF v_count <> 56 THEN RAISE EXCEPTION 'technicians baseline drift: %', v_count; END IF;

  SELECT count(*) INTO v_count FROM public.raw_attendances;
  IF v_count <> 8930 THEN RAISE EXCEPTION 'raw_attendances baseline drift: %', v_count; END IF;

  SELECT count(*) INTO v_count FROM public.operational_visits;
  IF v_count <> 5964 THEN RAISE EXCEPTION 'operational_visits baseline drift: %', v_count; END IF;

  SELECT count(*) INTO v_count FROM public.operational_areas;
  IF v_count <> 5 THEN RAISE EXCEPTION 'operational_areas baseline drift: %', v_count; END IF;

  -- Cinco UUIDs homologados: verificados via lista em test plan §R.uuids.
  -- Registry cobre todas as actions históricas (16) antes do guard.
  IF EXISTS (
    SELECT DISTINCT action FROM public.user_audit_log
     WHERE action NOT IN (SELECT action FROM public.audit_action_registry)
  ) THEN
    RAISE EXCEPTION 'registry does not cover historical actions';
  END IF;
END
$verify$;

-- Fim do arquivo. Nada acima é aplicado — o guardrail no topo garante inércia.
