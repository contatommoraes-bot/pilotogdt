ALTER TABLE public.routes ADD COLUMN route_geometry text;
COMMENT ON COLUMN public.routes.route_geometry IS 'Polyline representation of the calculated route path.';
