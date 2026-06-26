
-- 1. Enum: adicionar novos perfis (sem usar valores na mesma transação)
ALTER TYPE public.app_role ADD VALUE IF NOT EXISTS 'gerencia';
ALTER TYPE public.app_role ADD VALUE IF NOT EXISTS 'coordenacao';
ALTER TYPE public.app_role ADD VALUE IF NOT EXISTS 'supervisao';
ALTER TYPE public.app_role ADD VALUE IF NOT EXISTS 'consulta';

-- 2. Tabela de vínculo usuário x técnico
CREATE TABLE IF NOT EXISTS public.user_technician_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_profile_id uuid NOT NULL REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  technician_id uuid NOT NULL REFERENCES public.technicians(id) ON DELETE CASCADE,
  active boolean NOT NULL DEFAULT true,
  assigned_by uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_profile_id, technician_id)
);

CREATE INDEX IF NOT EXISTS idx_uta_user_profile ON public.user_technician_assignments(user_profile_id) WHERE active;
CREATE INDEX IF NOT EXISTS idx_uta_technician   ON public.user_technician_assignments(technician_id)   WHERE active;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_technician_assignments TO authenticated;
GRANT ALL ON public.user_technician_assignments TO service_role;
ALTER TABLE public.user_technician_assignments ENABLE ROW LEVEL SECURITY;

CREATE TRIGGER trg_uta_updated_at BEFORE UPDATE ON public.user_technician_assignments
  FOR EACH ROW EXECUTE FUNCTION public.gdt_set_updated_at();

-- 3. Auditoria
CREATE TABLE IF NOT EXISTS public.user_audit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid,                      -- auth.uid() do executor
  actor_profile_id uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  action text NOT NULL,                    -- profile_role_changed, profile_status_changed, technician_assigned, technician_unassigned, technician_reactivated
  target_user_profile_id uuid REFERENCES public.user_profiles(id) ON DELETE SET NULL,
  target_technician_id uuid REFERENCES public.technicians(id) ON DELETE SET NULL,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_user_audit_log_created_at ON public.user_audit_log(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_user_audit_log_target_profile ON public.user_audit_log(target_user_profile_id);

GRANT SELECT ON public.user_audit_log TO authenticated;
GRANT ALL    ON public.user_audit_log TO service_role;
ALTER TABLE public.user_audit_log ENABLE ROW LEVEL SECURITY;

-- 4. Helpers (usam comparação textual para evitar referência a novos valores do enum nesta tx)
CREATE OR REPLACE FUNCTION public.has_role(_uid uuid, _role text)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles p
    WHERE p.auth_user_id = _uid
      AND p.status = 'active'
      AND (
        p.role::text = _role
        OR p.role::text = 'admin'                              -- admin satisfaz qualquer papel
        OR (_role = 'supervisao' AND p.role::text = 'supervisor')  -- legado
      )
  );
$$;
REVOKE ALL ON FUNCTION public.has_role(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.has_role(uuid, text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.is_management(_uid uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles p
    WHERE p.auth_user_id = _uid
      AND p.status = 'active'
      AND p.role::text IN ('admin', 'gerencia', 'coordenacao')
  );
$$;
REVOKE ALL ON FUNCTION public.is_management(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_management(uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.can_see_technician(_uid uuid, _tech_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    -- Admin e Gerência veem tudo
    EXISTS (
      SELECT 1 FROM public.user_profiles p
      WHERE p.auth_user_id = _uid
        AND p.status = 'active'
        AND p.role::text IN ('admin', 'gerencia')
    )
    OR
    -- Coordenação, Supervisão, Consulta: somente via vínculo ativo
    EXISTS (
      SELECT 1
      FROM public.user_technician_assignments uta
      JOIN public.user_profiles p ON p.id = uta.user_profile_id
      WHERE p.auth_user_id = _uid
        AND p.status = 'active'
        AND uta.technician_id = _tech_id
        AND uta.active = true
    );
$$;
REVOKE ALL ON FUNCTION public.can_see_technician(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_see_technician(uuid, uuid) TO authenticated, service_role;

-- 5. Políticas RLS — vínculos
DROP POLICY IF EXISTS "uta_admin_coord_manage" ON public.user_technician_assignments;
CREATE POLICY "uta_admin_coord_manage"
  ON public.user_technician_assignments
  FOR ALL
  TO authenticated
  USING (public.is_management(auth.uid()))
  WITH CHECK (public.is_management(auth.uid()));

DROP POLICY IF EXISTS "uta_user_read_own" ON public.user_technician_assignments;
CREATE POLICY "uta_user_read_own"
  ON public.user_technician_assignments
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.user_profiles p
      WHERE p.id = user_technician_assignments.user_profile_id
        AND p.auth_user_id = auth.uid()
    )
  );

-- 6. Políticas RLS — auditoria (leitura para gestão; gravação via trigger/service_role)
DROP POLICY IF EXISTS "audit_management_read" ON public.user_audit_log;
CREATE POLICY "audit_management_read"
  ON public.user_audit_log
  FOR SELECT
  TO authenticated
  USING (public.is_management(auth.uid()));

-- 7. Triggers de auditoria
CREATE OR REPLACE FUNCTION public.fn_audit_user_profile_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_actor_profile_id uuid;
BEGIN
  SELECT id INTO v_actor_profile_id FROM public.user_profiles WHERE auth_user_id = auth.uid();

  IF NEW.role IS DISTINCT FROM OLD.role THEN
    INSERT INTO public.user_audit_log (actor_user_id, actor_profile_id, action, target_user_profile_id, details)
    VALUES (auth.uid(), v_actor_profile_id, 'profile_role_changed', NEW.id,
            jsonb_build_object('from', OLD.role::text, 'to', NEW.role::text));
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    INSERT INTO public.user_audit_log (actor_user_id, actor_profile_id, action, target_user_profile_id, details)
    VALUES (auth.uid(), v_actor_profile_id, 'profile_status_changed', NEW.id,
            jsonb_build_object('from', OLD.status::text, 'to', NEW.status::text));
  END IF;

  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.fn_audit_user_profile_changes() FROM PUBLIC;

DROP TRIGGER IF EXISTS trg_audit_user_profile ON public.user_profiles;
CREATE TRIGGER trg_audit_user_profile
  AFTER UPDATE ON public.user_profiles
  FOR EACH ROW EXECUTE FUNCTION public.fn_audit_user_profile_changes();

CREATE OR REPLACE FUNCTION public.fn_audit_user_technician_assignment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_actor_profile_id uuid;
  v_action text;
BEGIN
  SELECT id INTO v_actor_profile_id FROM public.user_profiles WHERE auth_user_id = auth.uid();

  IF TG_OP = 'INSERT' THEN
    v_action := CASE WHEN NEW.active THEN 'technician_assigned' ELSE 'technician_assigned_inactive' END;
    INSERT INTO public.user_audit_log (actor_user_id, actor_profile_id, action, target_user_profile_id, target_technician_id, details)
    VALUES (auth.uid(), v_actor_profile_id, v_action, NEW.user_profile_id, NEW.technician_id,
            jsonb_build_object('active', NEW.active));
    RETURN NEW;
  ELSIF TG_OP = 'UPDATE' THEN
    IF NEW.active IS DISTINCT FROM OLD.active THEN
      v_action := CASE WHEN NEW.active THEN 'technician_reactivated' ELSE 'technician_unassigned' END;
      INSERT INTO public.user_audit_log (actor_user_id, actor_profile_id, action, target_user_profile_id, target_technician_id, details)
      VALUES (auth.uid(), v_actor_profile_id, v_action, NEW.user_profile_id, NEW.technician_id,
              jsonb_build_object('from_active', OLD.active, 'to_active', NEW.active));
    END IF;
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    INSERT INTO public.user_audit_log (actor_user_id, actor_profile_id, action, target_user_profile_id, target_technician_id, details)
    VALUES (auth.uid(), v_actor_profile_id, 'technician_assignment_deleted', OLD.user_profile_id, OLD.technician_id,
            jsonb_build_object('was_active', OLD.active));
    RETURN OLD;
  END IF;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.fn_audit_user_technician_assignment() FROM PUBLIC;

DROP TRIGGER IF EXISTS trg_audit_uta ON public.user_technician_assignments;
CREATE TRIGGER trg_audit_uta
  AFTER INSERT OR UPDATE OR DELETE ON public.user_technician_assignments
  FOR EACH ROW EXECUTE FUNCTION public.fn_audit_user_technician_assignment();
