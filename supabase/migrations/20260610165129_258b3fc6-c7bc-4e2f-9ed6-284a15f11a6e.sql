-- Rename the table to be provider-agnostic
ALTER TABLE public.google_api_cache RENAME TO route_api_cache;

-- Update the provider default and check constraint if applicable
ALTER TABLE public.route_api_cache ALTER COLUMN provider SET DEFAULT 'osrm';

-- Rename the primary key constraint to match the new table name
ALTER TABLE public.route_api_cache RENAME CONSTRAINT google_api_cache_pkey TO route_api_cache_pkey;

-- Rename the unique constraint on request_hash
ALTER TABLE public.route_api_cache RENAME CONSTRAINT google_api_cache_request_hash_key TO route_api_cache_request_hash_key;

-- Grant permissions (standard procedure for renamed/new objects)
GRANT SELECT, INSERT, UPDATE, DELETE ON public.route_api_cache TO authenticated;
GRANT ALL ON public.route_api_cache TO service_role;
