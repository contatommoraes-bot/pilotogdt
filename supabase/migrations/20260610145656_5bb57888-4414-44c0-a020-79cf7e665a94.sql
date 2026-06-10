-- 1. Create Google API Cache table
CREATE TABLE IF NOT EXISTS public.google_api_cache (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    request_hash TEXT NOT NULL UNIQUE,
    provider TEXT NOT NULL DEFAULT 'google_routes_v2',
    response_data JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at TIMESTAMPTZ -- Optional: cleanup policy
);

GRANT SELECT, INSERT ON public.google_api_cache TO authenticated;
GRANT ALL ON public.google_api_cache TO service_role;
ALTER TABLE public.google_api_cache ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Allow read access to authenticated users" ON public.google_api_cache FOR SELECT TO authenticated USING (true);

-- 2. Add recalculation fields to routes
ALTER TABLE public.routes 
ADD COLUMN IF NOT EXISTS recalculation_requested_at TIMESTAMPTZ,
ADD COLUMN IF NOT EXISTS recalculation_reason TEXT;

-- 3. Enhance waypoints for total immutability
ALTER TABLE public.route_waypoints
ADD COLUMN IF NOT EXISTS snapshot_latitude DOUBLE PRECISION,
ADD COLUMN IF NOT EXISTS snapshot_longitude DOUBLE PRECISION;

-- 4. Update fn_fill_visit_snapshot to also handle waypoints if needed or ensure they are filled during route generation
-- This function will be called by the route generation logic in Phase 5 to lock coordinates in the waypoint record itself.

-- 5. Refine Audit Checks (Fortalecimento)
ALTER TABLE public.routes DROP CONSTRAINT IF EXISTS routes_approval_audit_check;
ALTER TABLE public.routes ADD CONSTRAINT routes_approval_audit_check 
CHECK (
    (approved_by_id IS NULL AND approved_by_name IS NULL AND approved_at IS NULL) OR 
    (approved_by_id IS NOT NULL AND approved_by_name IS NOT NULL AND approved_at IS NOT NULL)
);

ALTER TABLE public.routes DROP CONSTRAINT IF EXISTS routes_lock_audit_check;
ALTER TABLE public.routes ADD CONSTRAINT routes_lock_audit_check 
CHECK (
    (locked_by_id IS NULL AND locked_by_name IS NULL AND locked_at IS NULL) OR 
    (locked_by_id IS NOT NULL AND locked_by_name IS NOT NULL AND locked_at IS NOT NULL)
);
