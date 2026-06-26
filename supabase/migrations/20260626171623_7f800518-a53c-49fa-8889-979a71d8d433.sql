
-- 1) Triggers e utilitárias internas → server-only (revogar de PUBLIC, anon e authenticated)
DO $$
DECLARE
  fn text;
  fns text[] := ARRAY[
    'public.handle_new_auth_user()',
    'public.gdt_set_updated_at()',
    'public.fn_enforce_route_lock()',
    'public.fn_check_route_lock_on_waypoints()',
    'public.fn_fill_route_base_snapshot()',
    'public.fn_fill_visit_snapshot()',
    'public.fn_enforce_visit_snapshot_immutability()',
    'public.extract_door_number(text)',
    'public.extract_neighborhood_from_number(text)',
    'public.parse_excel_number(text)',
    'public.format_full_address_v2(text,text,text,text,text,text)',
    'public.detect_city_from_address(text)'
  ];
BEGIN
  FOREACH fn IN ARRAY fns LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', fn);
  END LOOP;
END $$;

-- 2) Funções operacionais/admin → revogar anon, manter authenticated + service_role
DO $$
DECLARE
  fn text;
  fns text[] := ARRAY[
    'public.is_admin(uuid)',
    'public.is_active_operator(uuid)',
    'public.backfill_address_coords_to_visits(uuid,double precision,double precision)',
    'public.fn_backfill_visit_snapshots()',
    'public.execute_global_backfill()',
    'public.get_global_audit_stats()'
  ];
BEGIN
  FOREACH fn IN ARRAY fns LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', fn);
  END LOOP;
END $$;
