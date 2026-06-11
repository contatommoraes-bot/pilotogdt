ALTER TABLE public.addresses 
ADD COLUMN IF NOT EXISTS original_address TEXT,
ADD COLUMN IF NOT EXISTS full_geocode_address TEXT,
ADD COLUMN IF NOT EXISTS geocoding_query TEXT;

-- Sync existing data if needed (full_address is usually the original)
UPDATE public.addresses SET original_address = full_address WHERE original_address IS NULL;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.addresses TO authenticated;
GRANT ALL ON public.addresses TO service_role;