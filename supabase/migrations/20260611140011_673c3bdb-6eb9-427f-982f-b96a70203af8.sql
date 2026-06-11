ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS geocoding_city TEXT;

-- Função para tentar identificar a cidade real pelo endereço completo
CREATE OR REPLACE FUNCTION public.detect_city_from_address(p_full_address TEXT)
RETURNS TEXT AS $$
BEGIN
    IF p_full_address ILIKE '%BELEM%' OR p_full_address ILIKE '%TENONE%' OR p_full_address ILIKE '%ICOARACI%' OR p_full_address ILIKE '%VAL DE CANS%' OR p_full_address ILIKE '%BENGUI%' OR p_full_address ILIKE '%MARCO%' OR p_full_address ILIKE '%PEDREIRA%' THEN
        RETURN 'BELEM';
    ELSIF p_full_address ILIKE '%ANANINDEUA%' OR p_full_address ILIKE '%CIDADE NOVA%' OR p_full_address ILIKE '%COQUEIRO%' OR p_full_address ILIKE '%GUANABARA%' THEN
        RETURN 'ANANINDEUA';
    ELSIF p_full_address ILIKE '%MARITUBA%' THEN
        RETURN 'MARITUBA';
    ELSE
        RETURN NULL;
    END IF;
END;
$$ LANGUAGE plpgsql IMMUTABLE;

-- Limpeza de geocodificações automáticas suspeitas (Ananindeua indevido)
-- Apenas para registros que não foram corrigidos manualmente
UPDATE public.addresses
SET 
    geocoding_status = 'pending',
    latitude = NULL,
    longitude = NULL,
    lat = NULL,
    lng = NULL,
    last_error = 'Resetado: suspeita de cidade (Ananindeua) incorreta no fallback anterior.',
    city = COALESCE(public.detect_city_from_address(full_address), city)
WHERE 
    geocoding_status = 'completed' 
    AND manual_correction = false
    AND city = 'ANANINDEUA'
    AND (full_address ILIKE '%BELEM%' OR full_address ILIKE '%TENONE%' OR full_address ILIKE '%ICOARACI%' OR full_address ILIKE '%AUGUSTO MONTENEGRO%');

-- Sincronizar as cidades corrigidas de volta para raw_attendances e operational_visits
UPDATE public.raw_attendances r
SET cidade = a.city
FROM public.addresses a
WHERE r.address_id = a.id AND a.city IS NOT NULL AND r.cidade = 'ANANINDEUA';

UPDATE public.operational_visits o
SET city = a.city
FROM public.addresses a
WHERE o.address_id = a.id AND a.city IS NOT NULL AND o.city = 'ANANINDEUA';
