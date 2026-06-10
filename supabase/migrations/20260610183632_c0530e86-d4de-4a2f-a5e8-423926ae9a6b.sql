-- 1. Função para extrair o número da porta de uma string formatada (ex: "415 - MARACACUERA")
CREATE OR REPLACE FUNCTION public.extract_door_number(raw_numero TEXT)
RETURNS TEXT AS $$
BEGIN
  IF raw_numero IS NULL THEN RETURN NULL; END IF;
  IF raw_numero LIKE '%-%' THEN
    RETURN TRIM(split_part(raw_numero, '-', 1));
  ELSE
    RETURN TRIM(raw_numero);
  END IF;
END;
$$ LANGUAGE plpgsql;

-- 2. Função para extrair o bairro de uma string formatada (ex: "415 - MARACACUERA")
CREATE OR REPLACE FUNCTION public.extract_neighborhood_from_number(raw_numero TEXT)
RETURNS TEXT AS $$
BEGIN
  IF raw_numero IS NULL THEN RETURN NULL; END IF;
  IF raw_numero LIKE '%-%' THEN
    RETURN TRIM(SUBSTRING(raw_numero FROM POSITION('-' IN raw_numero) + 1));
  ELSE
    RETURN NULL;
  END IF;
END;
$$ LANGUAGE plpgsql;

-- 3. Função para montar o endereço completo formatado
CREATE OR REPLACE FUNCTION public.format_full_address_v2(
  p_endereco TEXT,
  p_numero TEXT,
  p_bairro TEXT,
  p_cidade TEXT,
  p_uf TEXT,
  p_cep TEXT
)
RETURNS TEXT AS $$
DECLARE
  v_parts TEXT[];
  v_base_addr TEXT;
BEGIN
  v_parts := ARRAY[]::TEXT[];
  
  IF p_endereco IS NOT NULL AND p_endereco <> '' THEN v_parts := array_append(v_parts, p_endereco); END IF;
  IF p_numero IS NOT NULL AND p_numero <> '' THEN v_parts := array_append(v_parts, p_numero); END IF;
  IF p_bairro IS NOT NULL AND p_bairro <> '' THEN v_parts := array_append(v_parts, p_bairro); END IF;
  IF p_cidade IS NOT NULL AND p_cidade <> '' THEN v_parts := array_append(v_parts, p_cidade); END IF;
  IF p_uf IS NOT NULL AND p_uf <> '' THEN v_parts := array_append(v_parts, p_uf); END IF;
  
  v_base_addr := array_to_string(v_parts, ', ') || ', BRASIL';
  
  IF p_cep IS NOT NULL AND p_cep <> '' THEN
    RETURN v_base_addr || ', ' || p_cep;
  ELSE
    RETURN v_base_addr;
  END IF;
END;
$$ LANGUAGE plpgsql;

-- 4. Executar reconstrução em raw_attendances
DO $$
DECLARE
    r RECORD;
    v_new_num TEXT;
    v_new_bairro TEXT;
    v_new_full_addr TEXT;
BEGIN
    FOR r IN (SELECT id, destination_address, numero, bairro, cidade, uf, cep, (SELECT endereco FROM UNNEST(ARRAY[split_part(destination_address, ',', 1)]) AS endereco) as original_logradouro FROM public.raw_attendances) LOOP
        v_new_num := public.extract_door_number(r.numero);
        v_new_bairro := COALESCE(public.extract_neighborhood_from_number(r.numero), r.bairro);
        
        v_new_full_addr := public.format_full_address_v2(
            r.original_logradouro,
            v_new_num,
            v_new_bairro,
            r.cidade,
            r.uf,
            r.cep
        );

        UPDATE public.raw_attendances
        SET 
            destination_address = v_new_full_addr,
            normalized_address = UPPER(v_new_full_addr)
        WHERE id = r.id;
    END LOOP;
END $$;

-- 5. Executar reconstrução em operational_visits e addresses sincronizados
DO $$
DECLARE
    r RECORD;
    v_new_num TEXT;
    v_new_bairro TEXT;
    v_new_full_addr TEXT;
    v_addr_id UUID;
BEGIN
    FOR r IN (
        SELECT 
            ov.id as visit_id, 
            ov.address_id,
            ov.destination_address,
            ra.numero,
            ra.bairro,
            ra.cidade,
            ra.uf,
            ra.cep,
            (SELECT endereco FROM UNNEST(ARRAY[split_part(ov.destination_address, ',', 1)]) AS endereco) as original_logradouro
        FROM public.operational_visits ov
        JOIN public.raw_attendances ra ON ra.operational_visit_id = ov.id
        -- Pega apenas uma linha do raw por visita para extrair os campos do Excel
        WHERE ra.id = (SELECT id FROM public.raw_attendances WHERE operational_visit_id = ov.id LIMIT 1)
    ) LOOP
        v_new_num := public.extract_door_number(r.numero);
        v_new_bairro := COALESCE(public.extract_neighborhood_from_number(r.numero), r.bairro);
        
        v_new_full_addr := public.format_full_address_v2(
            r.original_logradouro,
            v_new_num,
            v_new_bairro,
            r.cidade,
            r.uf,
            r.cep
        );

        -- Atualiza Visita
        UPDATE public.operational_visits
        SET 
            destination_address = v_new_full_addr,
            normalized_address = UPPER(v_new_full_addr)
        WHERE id = r.visit_id;

        -- Atualiza Endereço Mestre se for geocodificação automática (não manual)
        IF r.address_id IS NOT NULL THEN
            UPDATE public.addresses
            SET 
                full_address = v_new_full_addr,
                normalized_address = UPPER(v_new_full_addr),
                geocoding_status = CASE 
                    WHEN geocoding_status = 'manual' THEN 'manual' 
                    ELSE 'pending' 
                END,
                retry_count = CASE 
                    WHEN geocoding_status = 'manual' THEN retry_count 
                    ELSE 0 
                END,
                latitude = CASE WHEN geocoding_status = 'manual' THEN latitude ELSE NULL END,
                longitude = CASE WHEN geocoding_status = 'manual' THEN longitude ELSE NULL END
            WHERE id = r.address_id;
        END IF;
    END LOOP;
END $$;

-- 6. Limpeza final de snapshots nulos nas visitas
UPDATE public.operational_visits ov
SET 
    snapshot_latitude = a.latitude,
    snapshot_longitude = a.longitude
FROM public.addresses a
WHERE ov.address_id = a.id
AND (ov.snapshot_latitude IS NULL OR ov.snapshot_longitude IS NULL)
AND a.latitude IS NOT NULL;
