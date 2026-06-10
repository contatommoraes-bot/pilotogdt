-- 1. Função para preenchimento automático de snapshots em visitas
CREATE OR REPLACE FUNCTION public.fn_fill_visit_snapshot()
RETURNS TRIGGER AS $$
BEGIN
    -- Se a visita for associada a um endereço mestre, captura o snapshot atual
    IF NEW.address_id IS NOT NULL THEN
        SELECT 
            latitude, 
            longitude, 
            full_address 
        INTO 
            NEW.snapshot_latitude, 
            NEW.snapshot_longitude, 
            NEW.snapshot_address
        FROM public.addresses 
        WHERE id = NEW.address_id;
        
        -- Se o endereço mestre tiver coordenadas, marca o snapshot como preenchido
        IF NEW.snapshot_latitude IS NOT NULL THEN
            NEW.geo_source = 'master_snapshot';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- 2. Trigger de snapshot
DROP TRIGGER IF EXISTS trg_fill_visit_snapshot ON public.operational_visits;
CREATE TRIGGER trg_fill_visit_snapshot
BEFORE INSERT ON public.operational_visits
FOR EACH ROW EXECUTE FUNCTION public.fn_fill_visit_snapshot();

-- 3. Adicionar colunas faltantes em routes
ALTER TABLE public.routes
ADD COLUMN IF NOT EXISTS total_operational_visits INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS total_manual_stops INTEGER DEFAULT 0;

-- 4. Ajustar colunas em route_waypoints para padrão de trechos (leg)
ALTER TABLE public.route_waypoints
RENAME COLUMN calculated_distance_meters TO leg_calculated_distance_meters;

ALTER TABLE public.route_waypoints
RENAME COLUMN calculated_duration_seconds TO leg_calculated_duration_seconds;

ALTER TABLE public.route_waypoints
ADD COLUMN IF NOT EXISTS leg_approved_distance_meters NUMERIC(10,3);

-- 5. Reforçar integridade de endereços manuais
ALTER TABLE public.addresses
DROP CONSTRAINT IF EXISTS addresses_manual_lock_check;

ALTER TABLE public.addresses
ADD CONSTRAINT addresses_manual_lock_check 
CHECK (
    (manual_correction = false) OR 
    (manual_correction = true AND geocoding_status = 'manual')
);

-- 6. Garantir que técnicos sem base_address_id sejam identificados
-- Criar um índice para otimizar busca de técnicos pendentes de base
CREATE INDEX IF NOT EXISTS idx_technicians_pending_base 
ON public.technicians (id) 
WHERE base_address_id IS NULL;
