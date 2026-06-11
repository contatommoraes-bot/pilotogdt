-- 1. Atualizar função de imutabilidade para permitir NULLing out
CREATE OR REPLACE FUNCTION public.fn_enforce_visit_snapshot_immutability()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    -- Permitir limpar (setar para NULL) se necessário para reprocessamento de erros
    IF NEW.snapshot_latitude IS NULL AND OLD.snapshot_latitude IS NOT NULL THEN
        RETURN NEW;
    END IF;

    -- Se o snapshot já estava preenchido, não permite alteração de campos consolidados
    -- EXCETO se for para corrigir uma coordenada que está claramente fora da área operacional (validação de segurança)
    IF OLD.snapshot_latitude IS NOT NULL AND (
        NEW.snapshot_latitude IS DISTINCT FROM OLD.snapshot_latitude OR
        NEW.snapshot_longitude IS DISTINCT FROM OLD.snapshot_longitude OR
        NEW.snapshot_address IS DISTINCT FROM OLD.snapshot_address OR
        NEW.geo_source IS DISTINCT FROM OLD.geo_source
    ) THEN
        -- Se a coordenada antiga for inválida (fora da Grande Belém), permitimos a atualização
        IF NOT (OLD.snapshot_latitude >= -1.70 AND OLD.snapshot_latitude <= -1.00 AND OLD.snapshot_longitude >= -48.80 AND OLD.snapshot_longitude <= -48.20) THEN
            RETURN NEW;
        END IF;

        RAISE EXCEPTION 'Imutabilidade violada: Snapshots geográficos e de endereço não podem ser alterados após consolidados.';
    END IF;
    RETURN NEW;
END;
$function$;

-- 2. Atualizar função de backfill para permitir correção de coordenadas inválidas
CREATE OR REPLACE FUNCTION public.backfill_address_coords_to_visits(p_address_id uuid, p_lat double precision, p_lng double precision)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
BEGIN
    UPDATE public.operational_visits
    SET 
        snapshot_latitude = p_lat,
        snapshot_longitude = p_lng,
        geo_source = 'manual_backfill_correction'
    WHERE 
        address_id = p_address_id 
        AND (
            snapshot_latitude IS NULL 
            OR snapshot_longitude IS NULL
            -- Permitir sobrescrever se a coordenada atual estiver fora da área operacional
            OR NOT (snapshot_latitude >= -1.70 AND snapshot_latitude <= -1.00 AND snapshot_longitude >= -48.80 AND snapshot_longitude <= -48.20)
        );
END;
$function$;

-- 3. Limpar os dados incorretos conhecidos para forçar re-geocodificação ou correção manual
-- Primeiro nas visitas (agora permitido pela nova função de imutabilidade)
UPDATE public.operational_visits 
SET snapshot_latitude = NULL, snapshot_longitude = NULL, geo_source = 'rejected_by_validation'
WHERE address_id IN ('afb3c493-3d80-4eae-830c-0a496ceca81d', '3adf6753-4ed0-4a7d-aa88-e6b55d119037');

-- Depois nos endereços mestre
UPDATE public.addresses 
SET 
  geocoding_status = 'failed', 
  latitude = NULL, 
  longitude = NULL, 
  lat = NULL, 
  lng = NULL, 
  last_error = 'Coordenada anterior rejeitada: resultado fora da área operacional esperada (-4.74, -52.89).',
  retry_count = 0
WHERE id IN ('afb3c493-3d80-4eae-830c-0a496ceca81d', '3adf6753-4ed0-4a7d-aa88-e6b55d119037');