ALTER TABLE public.routes 
ADD COLUMN IF NOT EXISTS total_visits_found INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS has_geocoding_failures BOOLEAN DEFAULT FALSE,
ADD COLUMN IF NOT EXISTS has_geocoding_warnings BOOLEAN DEFAULT FALSE;

-- Grant permissions (standard procedure)
GRANT SELECT, INSERT, UPDATE, DELETE ON public.routes TO authenticated;
GRANT ALL ON public.routes TO service_role;
