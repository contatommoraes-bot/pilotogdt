REVOKE EXECUTE ON FUNCTION public.fn_is_coord_in_operational_area(text, text, double precision, double precision) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.fn_find_operational_area(text, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.fn_is_coord_in_operational_area(text, text, double precision, double precision) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_find_operational_area(text, text) TO authenticated, service_role;