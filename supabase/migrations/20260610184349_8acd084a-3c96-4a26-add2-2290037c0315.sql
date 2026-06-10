-- Add columns to raw_attendances
ALTER TABLE public.raw_attendances 
ADD COLUMN IF NOT EXISTS street_name TEXT,
ADD COLUMN IF NOT EXISTS number_raw TEXT,
ADD COLUMN IF NOT EXISTS house_number TEXT,
ADD COLUMN IF NOT EXISTS neighborhood TEXT,
ADD COLUMN IF NOT EXISTS full_geocode_address TEXT;

-- Add columns to operational_visits
ALTER TABLE public.operational_visits 
ADD COLUMN IF NOT EXISTS street_name TEXT,
ADD COLUMN IF NOT EXISTS house_number TEXT,
ADD COLUMN IF NOT EXISTS neighborhood TEXT,
ADD COLUMN IF NOT EXISTS city TEXT,
ADD COLUMN IF NOT EXISTS state TEXT,
ADD COLUMN IF NOT EXISTS postal_code TEXT,
ADD COLUMN IF NOT EXISTS full_geocode_address TEXT;

-- Grant permissions (standard procedure)
GRANT SELECT, INSERT, UPDATE, DELETE ON public.raw_attendances TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.raw_attendances TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.operational_visits TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.operational_visits TO service_role;
