DO $$ 
BEGIN 
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'route_waypoints' AND column_name = 'geo_source') THEN
        ALTER TABLE public.route_waypoints ADD COLUMN geo_source TEXT;
    END IF;
END $$;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.route_waypoints TO authenticated;
GRANT ALL ON public.route_waypoints TO service_role;
