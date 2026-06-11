ALTER TABLE public.routes 
ADD COLUMN IF NOT EXISTS recalculated_at TIMESTAMP WITH TIME ZONE,
ADD COLUMN IF NOT EXISTS recalculated_by_id UUID REFERENCES auth.users(id),
ADD COLUMN IF NOT EXISTS recalculated_by_name TEXT,
ADD COLUMN IF NOT EXISTS calculation_log TEXT,
ADD COLUMN IF NOT EXISTS total_km NUMERIC,
ADD COLUMN IF NOT EXISTS calculated_distance_meters NUMERIC,
ADD COLUMN IF NOT EXISTS calculated_duration_seconds NUMERIC;

COMMENT ON COLUMN public.routes.recalculated_at IS 'Data/hora do último recálculo manual ou automático da rota';
COMMENT ON COLUMN public.routes.calculation_log IS 'Histórico ou logs do último processo de cálculo via OSRM/Provedor';
COMMENT ON COLUMN public.routes.total_km IS 'Distância total calculada em quilômetros';