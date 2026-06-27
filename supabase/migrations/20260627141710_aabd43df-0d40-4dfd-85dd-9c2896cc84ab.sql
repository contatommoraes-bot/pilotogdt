
-- ============================================================================
-- Helper: can_mutate_technician (escopo + perfil não-consulta + ativo)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.can_mutate_technician(_uid uuid, _tech_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles p
    WHERE p.auth_user_id = _uid
      AND p.status = 'active'
      AND p.role::text <> 'consulta'
  )
  AND public.can_see_technician(_uid, _tech_id);
$$;

REVOKE ALL ON FUNCTION public.can_mutate_technician(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_mutate_technician(uuid, uuid) TO authenticated, service_role;

-- ============================================================================
-- Helper: is_active_non_consulta (perfil ativo, qualquer role exceto consulta)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.is_active_non_consulta(_uid uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles p
    WHERE p.auth_user_id = _uid
      AND p.status = 'active'
      AND p.role::text <> 'consulta'
  );
$$;

REVOKE ALL ON FUNCTION public.is_active_non_consulta(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_active_non_consulta(uuid) TO authenticated, service_role;

-- ============================================================================
-- Helper: is_active_profile (qualquer role ativo, inclui consulta — para SELECT)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.is_active_profile(_uid uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_profiles p
    WHERE p.auth_user_id = _uid AND p.status = 'active'
  );
$$;

REVOKE ALL ON FUNCTION public.is_active_profile(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_active_profile(uuid) TO authenticated, service_role;

-- ============================================================================
-- Trigger: reabrir rota exige permissão reopen_route (alem do reopen_reason)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.fn_enforce_route_lock()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    -- Se a rota já está bloqueada e tentarem alterar algo que não seja o status
    IF OLD.status = 'LOCKED' AND NEW.status = 'LOCKED' THEN
        RAISE EXCEPTION 'A rota está bloqueada (LOCKED) e não pode ser alterada. Reabra a rota para fazer ajustes.';
    END IF;

    -- Se estiver reabrindo a rota (LOCKED -> qualquer outro)
    IF OLD.status = 'LOCKED' AND NEW.status != 'LOCKED' THEN
        IF NEW.reopen_reason IS NULL OR NEW.reopened_by_id IS NULL THEN
            RAISE EXCEPTION 'Para reabrir uma rota, é obrigatório informar o motivo e o responsável (reopen_reason, reopened_by_id).';
        END IF;
        -- Exigir permissão explícita de reopen_route (admin/gerência/coordenação)
        IF auth.uid() IS NOT NULL
           AND NOT public.can_perform_action('reopen_route', auth.uid()) THEN
            RAISE EXCEPTION 'Seu perfil não tem permissão para reabrir rotas bloqueadas.';
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;

-- ============================================================================
-- DROP policies antigas (permissivas) e CRIA novas
-- ============================================================================

-- technicians ----------------------------------------------------------------
DROP POLICY IF EXISTS "Authenticated users can read technicians" ON public.technicians;
DROP POLICY IF EXISTS "Authenticated users can insert technicians" ON public.technicians;
DROP POLICY IF EXISTS "Authenticated users can update technicians" ON public.technicians;
DROP POLICY IF EXISTS "Authenticated users can delete technicians" ON public.technicians;

CREATE POLICY "technicians_select_scope" ON public.technicians
  FOR SELECT TO authenticated
  USING (public.can_see_technician(auth.uid(), id));

CREATE POLICY "technicians_insert_import" ON public.technicians
  FOR INSERT TO authenticated
  WITH CHECK (public.can_perform_action('import', auth.uid()));

CREATE POLICY "technicians_update_manage_base" ON public.technicians
  FOR UPDATE TO authenticated
  USING (
    public.can_see_technician(auth.uid(), id)
    AND (
      public.can_perform_action('manage_base', auth.uid())
      OR public.can_perform_action('import', auth.uid())
    )
  )
  WITH CHECK (
    public.can_see_technician(auth.uid(), id)
    AND (
      public.can_perform_action('manage_base', auth.uid())
      OR public.can_perform_action('import', auth.uid())
    )
  );

CREATE POLICY "technicians_delete_admin" ON public.technicians
  FOR DELETE TO authenticated
  USING (public.is_admin(auth.uid()));

-- addresses ------------------------------------------------------------------
DROP POLICY IF EXISTS "Authenticated users can read addresses" ON public.addresses;
DROP POLICY IF EXISTS "Authenticated users can insert addresses" ON public.addresses;
DROP POLICY IF EXISTS "Authenticated users can update addresses" ON public.addresses;
DROP POLICY IF EXISTS "Authenticated users can delete addresses" ON public.addresses;

CREATE POLICY "addresses_select_active" ON public.addresses
  FOR SELECT TO authenticated
  USING (public.is_active_profile(auth.uid()));

CREATE POLICY "addresses_insert_operational" ON public.addresses
  FOR INSERT TO authenticated
  WITH CHECK (
    public.can_perform_action('import', auth.uid())
    OR public.can_perform_action('manage_base', auth.uid())
    OR public.can_perform_action('fix_geo', auth.uid())
    OR public.can_perform_action('retry_geocode', auth.uid())
    OR public.can_perform_action('add_manual_stop', auth.uid())
    OR public.can_perform_action('consolidate', auth.uid())
  );

CREATE POLICY "addresses_update_operational" ON public.addresses
  FOR UPDATE TO authenticated
  USING (
    public.can_perform_action('import', auth.uid())
    OR public.can_perform_action('manage_base', auth.uid())
    OR public.can_perform_action('fix_geo', auth.uid())
    OR public.can_perform_action('retry_geocode', auth.uid())
    OR public.can_perform_action('add_manual_stop', auth.uid())
    OR public.can_perform_action('consolidate', auth.uid())
  )
  WITH CHECK (
    public.can_perform_action('import', auth.uid())
    OR public.can_perform_action('manage_base', auth.uid())
    OR public.can_perform_action('fix_geo', auth.uid())
    OR public.can_perform_action('retry_geocode', auth.uid())
    OR public.can_perform_action('add_manual_stop', auth.uid())
    OR public.can_perform_action('consolidate', auth.uid())
  );

CREATE POLICY "addresses_delete_admin" ON public.addresses
  FOR DELETE TO authenticated
  USING (public.is_admin(auth.uid()));

-- address_corrections --------------------------------------------------------
DROP POLICY IF EXISTS "Permitir leitura de correções para usuários autenticados" ON public.address_corrections;
DROP POLICY IF EXISTS "Permitir inserção de correções para usuários autenticados" ON public.address_corrections;

CREATE POLICY "address_corrections_select_active" ON public.address_corrections
  FOR SELECT TO authenticated
  USING (public.is_active_profile(auth.uid()));

CREATE POLICY "address_corrections_insert_fix_geo" ON public.address_corrections
  FOR INSERT TO authenticated
  WITH CHECK (public.can_perform_action('fix_geo', auth.uid()));

CREATE POLICY "address_corrections_update_admin" ON public.address_corrections
  FOR UPDATE TO authenticated
  USING (public.is_admin(auth.uid()))
  WITH CHECK (public.is_admin(auth.uid()));

CREATE POLICY "address_corrections_delete_admin" ON public.address_corrections
  FOR DELETE TO authenticated
  USING (public.is_admin(auth.uid()));

-- raw_attendances ------------------------------------------------------------
DROP POLICY IF EXISTS "Authenticated users can read raw_attendances" ON public.raw_attendances;
DROP POLICY IF EXISTS "Authenticated users can insert raw_attendances" ON public.raw_attendances;
DROP POLICY IF EXISTS "Authenticated users can update raw_attendances" ON public.raw_attendances;
DROP POLICY IF EXISTS "Authenticated users can delete raw_attendances" ON public.raw_attendances;

CREATE POLICY "raw_attendances_select_scope" ON public.raw_attendances
  FOR SELECT TO authenticated
  USING (
    public.is_management(auth.uid())
    OR technician_id IS NULL
    OR public.can_see_technician(auth.uid(), technician_id)
  );

CREATE POLICY "raw_attendances_insert_import" ON public.raw_attendances
  FOR INSERT TO authenticated
  WITH CHECK (public.can_perform_action('import', auth.uid()));

CREATE POLICY "raw_attendances_update_pipeline" ON public.raw_attendances
  FOR UPDATE TO authenticated
  USING (
    public.can_perform_action('import', auth.uid())
    OR public.can_perform_action('consolidate', auth.uid())
  )
  WITH CHECK (
    public.can_perform_action('import', auth.uid())
    OR public.can_perform_action('consolidate', auth.uid())
  );

CREATE POLICY "raw_attendances_delete_admin" ON public.raw_attendances
  FOR DELETE TO authenticated
  USING (public.is_admin(auth.uid()));

-- operational_visits ---------------------------------------------------------
DROP POLICY IF EXISTS "Authenticated users can read operational_visits" ON public.operational_visits;
DROP POLICY IF EXISTS "Authenticated users can insert operational_visits" ON public.operational_visits;
DROP POLICY IF EXISTS "Authenticated users can update operational_visits" ON public.operational_visits;
DROP POLICY IF EXISTS "Authenticated users can delete operational_visits" ON public.operational_visits;

CREATE POLICY "operational_visits_select_scope" ON public.operational_visits
  FOR SELECT TO authenticated
  USING (
    public.is_management(auth.uid())
    OR technician_id IS NULL
    OR public.can_see_technician(auth.uid(), technician_id)
  );

CREATE POLICY "operational_visits_insert_pipeline" ON public.operational_visits
  FOR INSERT TO authenticated
  WITH CHECK (
    public.can_perform_action('import', auth.uid())
    OR public.can_perform_action('consolidate', auth.uid())
  );

CREATE POLICY "operational_visits_update_scope" ON public.operational_visits
  FOR UPDATE TO authenticated
  USING (
    public.can_perform_action('consolidate', auth.uid())
    OR (
      (
        public.can_perform_action('fix_geo', auth.uid())
        OR public.can_perform_action('retry_geocode', auth.uid())
        OR public.can_perform_action('edit_sequence', auth.uid())
      )
      AND (technician_id IS NULL OR public.can_see_technician(auth.uid(), technician_id))
    )
  )
  WITH CHECK (
    public.can_perform_action('consolidate', auth.uid())
    OR (
      (
        public.can_perform_action('fix_geo', auth.uid())
        OR public.can_perform_action('retry_geocode', auth.uid())
        OR public.can_perform_action('edit_sequence', auth.uid())
      )
      AND (technician_id IS NULL OR public.can_see_technician(auth.uid(), technician_id))
    )
  );

CREATE POLICY "operational_visits_delete_admin" ON public.operational_visits
  FOR DELETE TO authenticated
  USING (public.is_admin(auth.uid()));

-- routes ---------------------------------------------------------------------
DROP POLICY IF EXISTS "Authenticated users can read routes" ON public.routes;
DROP POLICY IF EXISTS "Authenticated users can insert routes" ON public.routes;
DROP POLICY IF EXISTS "Authenticated users can update routes" ON public.routes;
DROP POLICY IF EXISTS "Authenticated users can delete routes" ON public.routes;

CREATE POLICY "routes_select_scope" ON public.routes
  FOR SELECT TO authenticated
  USING (
    public.is_management(auth.uid())
    OR public.can_see_technician(auth.uid(), technician_id)
  );

CREATE POLICY "routes_insert_scope" ON public.routes
  FOR INSERT TO authenticated
  WITH CHECK (
    public.can_mutate_technician(auth.uid(), technician_id)
    AND public.can_perform_action('calculate_route', auth.uid())
  );

CREATE POLICY "routes_update_scope" ON public.routes
  FOR UPDATE TO authenticated
  USING (public.can_mutate_technician(auth.uid(), technician_id))
  WITH CHECK (public.can_mutate_technician(auth.uid(), technician_id));

CREATE POLICY "routes_delete_admin" ON public.routes
  FOR DELETE TO authenticated
  USING (public.is_admin(auth.uid()));

-- route_waypoints ------------------------------------------------------------
DROP POLICY IF EXISTS "Authenticated users can read route_waypoints" ON public.route_waypoints;
DROP POLICY IF EXISTS "Authenticated users can insert route_waypoints" ON public.route_waypoints;
DROP POLICY IF EXISTS "Authenticated users can update route_waypoints" ON public.route_waypoints;
DROP POLICY IF EXISTS "Authenticated users can delete route_waypoints" ON public.route_waypoints;

CREATE POLICY "route_waypoints_select_scope" ON public.route_waypoints
  FOR SELECT TO authenticated
  USING (
    public.is_management(auth.uid())
    OR EXISTS (
      SELECT 1 FROM public.routes r
      WHERE r.id = route_waypoints.route_id
        AND public.can_see_technician(auth.uid(), r.technician_id)
    )
  );

CREATE POLICY "route_waypoints_insert_scope" ON public.route_waypoints
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.routes r
      WHERE r.id = route_waypoints.route_id
        AND public.can_mutate_technician(auth.uid(), r.technician_id)
    )
  );

CREATE POLICY "route_waypoints_update_scope" ON public.route_waypoints
  FOR UPDATE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.routes r
      WHERE r.id = route_waypoints.route_id
        AND public.can_mutate_technician(auth.uid(), r.technician_id)
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.routes r
      WHERE r.id = route_waypoints.route_id
        AND public.can_mutate_technician(auth.uid(), r.technician_id)
    )
  );

CREATE POLICY "route_waypoints_delete_scope" ON public.route_waypoints
  FOR DELETE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.routes r
      WHERE r.id = route_waypoints.route_id
        AND public.can_mutate_technician(auth.uid(), r.technician_id)
    )
  );
