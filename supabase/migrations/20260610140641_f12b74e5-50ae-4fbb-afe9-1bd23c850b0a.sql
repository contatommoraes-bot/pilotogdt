-- Migration: Add geographical snapshots to operational_visits
-- Purpose: Ensure historical immutability of operational visits data

ALTER TABLE public.operational_visits 
ADD COLUMN IF NOT EXISTS snapshot_latitude NUMERIC,
ADD COLUMN IF NOT EXISTS snapshot_longitude NUMERIC,
ADD COLUMN IF NOT EXISTS snapshot_address TEXT,
ADD COLUMN IF NOT EXISTS geo_source TEXT DEFAULT 'pending';

-- Add comments for clarity
COMMENT ON COLUMN public.operational_visits.snapshot_latitude IS 'Latitude snapshots captured at the time of consolidation or initial geocoding.';
COMMENT ON COLUMN public.operational_visits.snapshot_longitude IS 'Longitude snapshots captured at the time of consolidation or initial geocoding.';
COMMENT ON COLUMN public.operational_visits.snapshot_address IS 'Full address snapshot used at the time of the operation.';
COMMENT ON COLUMN public.operational_visits.geo_source IS 'Source of the coordinates used (e.g., "geocoded", "manual", "pending").';

-- Create index to accelerate search for visits pending geocoding
CREATE INDEX IF NOT EXISTS idx_visits_geo_pending ON public.operational_visits(geo_source) 
WHERE geo_source = 'pending';

-- Create index for performance on historical reporting
CREATE INDEX IF NOT EXISTS idx_visits_snapshots ON public.operational_visits(snapshot_latitude, snapshot_longitude) 
WHERE snapshot_latitude IS NOT NULL;
