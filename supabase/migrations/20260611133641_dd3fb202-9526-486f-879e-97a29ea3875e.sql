-- Ensure addresses table has necessary columns for audit and geocoding
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS street_name TEXT;
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS house_number TEXT;
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS neighborhood TEXT;
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS city TEXT;
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS state TEXT;
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS postal_code TEXT;
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS geocoding_query TEXT;
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS audit_query TEXT;

-- Function to parse Excel "Numero" column into house_number and neighborhood
CREATE OR REPLACE FUNCTION public.parse_excel_number(p_numero_raw TEXT) 
RETURNS TABLE (house_number TEXT, neighborhood TEXT) AS $$
DECLARE
    v_clean TEXT;
BEGIN
    IF p_numero_raw IS NULL OR p_numero_raw = '' THEN
        RETURN QUERY SELECT NULL::TEXT, NULL::TEXT;
        RETURN;
    END IF;

    -- Example: "415 - MARACACUERA (ICOARACI)"
    IF p_numero_raw ~ '^[0-9]+ - .+' THEN
        RETURN QUERY SELECT 
            split_part(p_numero_raw, ' - ', 1),
            substring(p_numero_raw from ' - (.+)$');
    ELSIF p_numero_raw ~ '^[0-9]+' THEN
        RETURN QUERY SELECT 
            (regexp_matches(p_numero_raw, '^[0-9]+'))[1],
            NULL::TEXT;
    ELSE
        RETURN QUERY SELECT NULL::TEXT, p_numero_raw;
    END IF;
END;
$$ LANGUAGE plpgsql;

-- Global backfill function
CREATE OR REPLACE FUNCTION public.execute_global_backfill() 
RETURNS JSON AS $$
DECLARE
    v_updated_raw INTEGER := 0;
    v_updated_visits INTEGER := 0;
    v_created_addresses INTEGER := 0;
    v_rec RECORD;
    v_addr_id UUID;
    v_parsed RECORD;
BEGIN
    -- 1. For all raw_attendances, rebuild address data and link to addresses table
    FOR v_rec IN 
        SELECT r.id, r.destination_address, r.numero, r.cidade, r.uf, r.pais, r.cep, r.neighborhood as existing_nb, r.street_name as existing_sn
        FROM public.raw_attendances r
        WHERE r.address_id IS NULL
    LOOP
        -- Parse numero
        SELECT * INTO v_parsed FROM public.parse_excel_number(v_rec.numero);
        
        -- Try to find or create address
        SELECT id INTO v_addr_id FROM public.addresses 
        WHERE normalized_address = v_rec.destination_address 
           OR original_address = v_rec.destination_address
        LIMIT 1;
        
        IF v_addr_id IS NULL THEN
            INSERT INTO public.addresses (
                original_address, 
                full_address, 
                normalized_address,
                street_name,
                house_number,
                neighborhood,
                city,
                state,
                postal_code,
                geocoding_status
            ) VALUES (
                v_rec.destination_address,
                v_rec.destination_address,
                v_rec.destination_address,
                COALESCE(v_rec.existing_sn, split_part(v_rec.destination_address, ',', 1)),
                v_parsed.house_number,
                COALESCE(v_rec.existing_nb, v_parsed.neighborhood),
                v_rec.cidade,
                v_rec.uf,
                v_rec.cep,
                'pending'
            ) RETURNING id INTO v_addr_id;
            v_created_addresses := v_created_addresses + 1;
        END IF;
        
        UPDATE public.raw_attendances SET address_id = v_addr_id WHERE id = v_rec.id;
        v_updated_raw := v_updated_raw + 1;
    END LOOP;

    -- 2. Link operational_visits to addresses and sync components
    FOR v_rec IN 
        SELECT ov.id, r.address_id, r.numero, r.cidade, r.uf, r.pais, r.cep, r.destination_address
        FROM public.operational_visits ov
        JOIN public.raw_attendances r ON r.operational_visit_id = ov.id
        WHERE ov.address_id IS NULL
    LOOP
        SELECT * INTO v_parsed FROM public.parse_excel_number(v_rec.numero);
        
        UPDATE public.operational_visits 
        SET address_id = v_rec.address_id,
            street_name = split_part(v_rec.destination_address, ',', 1),
            house_number = v_parsed.house_number,
            neighborhood = v_parsed.neighborhood,
            city = v_rec.cidade,
            state = v_rec.uf,
            postal_code = v_rec.cep,
            updated_at = NOW()
        WHERE id = v_rec.id;
        v_updated_visits := v_updated_visits + 1;
    END LOOP;

    -- 3. Sync snapshots for visits that have address_id but no coords
    FOR v_rec IN
        SELECT ov.id, a.latitude, a.longitude
        FROM public.operational_visits ov
        JOIN public.addresses a ON ov.address_id = a.id
        WHERE (ov.snapshot_latitude IS NULL OR ov.snapshot_longitude IS NULL)
          AND a.latitude IS NOT NULL AND a.longitude IS NOT NULL
    LOOP
        UPDATE public.operational_visits
        SET snapshot_latitude = v_rec.latitude,
            snapshot_longitude = v_rec.longitude,
            geo_source = 'global_backfill'
        WHERE id = v_rec.id;
    END LOOP;

    RETURN json_build_object(
        'updated_raw_attendances', v_updated_raw,
        'updated_operational_visits', v_updated_visits,
        'new_addresses_created', v_created_addresses
    );
END;
$$ LANGUAGE plpgsql;

-- Audit function
CREATE OR REPLACE FUNCTION public.get_global_audit_stats() 
RETURNS JSON AS $$
DECLARE
    v_tech_no_base INTEGER;
    v_tech_base_no_geo INTEGER;
    v_visits_no_addr INTEGER;
    v_visits_no_snap INTEGER;
    v_addr_pending INTEGER;
    v_addr_failed INTEGER;
    v_addr_manual INTEGER;
    v_addr_completed INTEGER;
BEGIN
    SELECT count(*) INTO v_tech_no_base FROM public.technicians WHERE base_address_id IS NULL;
    
    SELECT count(*) INTO v_tech_base_no_geo 
    FROM public.technicians t
    JOIN public.addresses a ON t.base_address_id = a.id
    WHERE a.latitude IS NULL OR a.longitude IS NULL;
    
    SELECT count(*) INTO v_visits_no_addr FROM public.operational_visits WHERE address_id IS NULL;
    
    SELECT count(*) INTO v_visits_no_snap FROM public.operational_visits WHERE snapshot_latitude IS NULL OR snapshot_longitude IS NULL;
    
    SELECT count(*) INTO v_addr_pending FROM public.addresses WHERE geocoding_status = 'pending';
    SELECT count(*) INTO v_addr_failed FROM public.addresses WHERE geocoding_status = 'failed';
    SELECT count(*) INTO v_addr_manual FROM public.addresses WHERE geocoding_status = 'manual';
    SELECT count(*) INTO v_addr_completed FROM public.addresses WHERE geocoding_status = 'completed';

    RETURN json_build_object(
        'technicians_no_base', v_tech_no_base,
        'technicians_base_no_geo', v_tech_base_no_geo,
        'visits_no_address_id', v_visits_no_addr,
        'visits_no_snapshot', v_visits_no_snap,
        'addresses_pending', v_addr_pending,
        'addresses_failed', v_addr_failed,
        'addresses_manual', v_addr_manual,
        'addresses_completed', v_addr_completed
    );
END;
$$ LANGUAGE plpgsql;

-- Grant permissions
GRANT EXECUTE ON FUNCTION public.parse_excel_number(TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.parse_excel_number(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.execute_global_backfill() TO authenticated;
GRANT EXECUTE ON FUNCTION public.execute_global_backfill() TO service_role;
GRANT EXECUTE ON FUNCTION public.get_global_audit_stats() TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_global_audit_stats() TO service_role;
