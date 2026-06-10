-- 1. Evolução da tabela addresses para Gestão de Fila e Retries
ALTER TABLE public.addresses
ADD COLUMN IF NOT EXISTS retry_count INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS last_error TEXT,
ADD COLUMN IF NOT EXISTS last_attempt_at TIMESTAMP WITH TIME ZONE;

-- Atualizar o CHECK de geocoding_status para incluir 'processing' (prevenção de concorrência)
ALTER TABLE public.addresses DROP CONSTRAINT IF EXISTS addresses_geocoding_status_check;
ALTER TABLE public.addresses ADD CONSTRAINT addresses_geocoding_status_check 
CHECK (geocoding_status = ANY (ARRAY['pending'::text, 'processing'::text, 'completed'::text, 'failed'::text, 'manual'::text]));

-- 2. Imutabilidade Estrita de Snapshots em Visitas
CREATE OR REPLACE FUNCTION public.fn_enforce_visit_snapshot_immutability()
RETURNS TRIGGER AS $$
BEGIN
    -- Se o snapshot já estava preenchido, não permite alteração de NENHUM campo do snapshot
    IF OLD.snapshot_latitude IS NOT NULL AND (
        NEW.snapshot_latitude IS DISTINCT FROM OLD.snapshot_latitude OR
        NEW.snapshot_longitude IS DISTINCT FROM OLD.snapshot_longitude OR
        NEW.snapshot_address IS DISTINCT FROM OLD.snapshot_address OR
        NEW.geo_source IS DISTINCT FROM OLD.geo_source
    ) THEN
        RAISE EXCEPTION 'Imutabilidade violada: Snapshots geográficos e de endereço não podem ser alterados após consolidados.';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_enforce_visit_snapshot_immutability ON public.operational_visits;
CREATE TRIGGER trg_enforce_visit_snapshot_immutability
BEFORE UPDATE ON public.operational_visits
FOR EACH ROW EXECUTE FUNCTION public.fn_enforce_visit_snapshot_immutability();

-- 3. Função de Backfill para preencher snapshots assim que o endereço mestre for geocodificado
CREATE OR REPLACE FUNCTION public.fn_backfill_visit_snapshots()
RETURNS TABLE (updated_count INTEGER) AS $$
DECLARE
    row_count INTEGER;
BEGIN
    UPDATE public.operational_visits v
    SET 
        snapshot_latitude = a.latitude,
        snapshot_longitude = a.longitude,
        snapshot_address = a.full_address,
        geo_source = 'master_snapshot_backfill',
        updated_at = now()
    FROM public.addresses a
    WHERE v.address_id = a.id
      AND v.snapshot_latitude IS NULL -- Só preenche o que está vazio
      AND a.latitude IS NOT NULL      -- Só se o endereço mestre tiver sido geocodificado
      AND a.geocoding_status IN ('completed', 'manual');
    
    GET DIAGNOSTICS row_count = ROW_COUNT;
    RETURN QUERY SELECT row_count;
END;
$$ LANGUAGE plpgsql;

-- 4. Ajuste de Snapshots de Base em Routes
-- Renomear colunas para manter semântica com base_address_id
DO $$ 
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='routes' AND column_name='home_address_snapshot') THEN
        ALTER TABLE public.routes RENAME COLUMN home_address_snapshot TO base_address_snapshot;
        ALTER TABLE public.routes RENAME COLUMN home_lat_snapshot TO base_lat_snapshot;
        ALTER TABLE public.routes RENAME COLUMN home_lng_snapshot TO base_lng_snapshot;
    END IF;
END $$;

-- 5. Trigger para capturar snapshot da base no momento da criação da rota
CREATE OR REPLACE FUNCTION public.fn_fill_route_base_snapshot()
RETURNS TRIGGER AS $$
BEGIN
    -- Busca o endereço base atual do técnico
    SELECT 
        a.full_address, a.latitude, a.longitude 
    INTO 
        NEW.base_address_snapshot, NEW.base_lat_snapshot, NEW.base_lng_snapshot
    FROM public.technicians t
    JOIN public.addresses a ON t.base_address_id = a.id
    WHERE t.id = NEW.technician_id;
    
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_fill_route_base_snapshot ON public.routes;
CREATE TRIGGER trg_fill_route_base_snapshot
BEFORE INSERT ON public.routes
FOR EACH ROW EXECUTE FUNCTION public.fn_fill_route_base_snapshot();
