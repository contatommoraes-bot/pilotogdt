-- Drop the existing strict unique constraint
ALTER TABLE public.route_waypoints DROP CONSTRAINT IF EXISTS route_waypoints_route_visit_unique;

-- Create a partial unique index that allows multiple NULLs for operational_visit_id
CREATE UNIQUE INDEX route_waypoints_route_visit_partial_unique 
ON public.route_waypoints (route_id, operational_visit_id) 
WHERE (operational_visit_id IS NOT NULL);
