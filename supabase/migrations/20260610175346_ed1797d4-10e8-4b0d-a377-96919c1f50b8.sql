-- Function to backfill coordinates to operational_visits
CREATE OR REPLACE FUNCTION public.backfill_address_coords_to_visits(p_address_id UUID, p_lat DOUBLE PRECISION, p_lng DOUBLE PRECISION)
RETURNS void AS $$
BEGIN
    UPDATE public.operational_visits
    SET 
        snapshot_latitude = p_lat,
        snapshot_longitude = p_lng,
        geo_source = 'manual_backfill'
    WHERE 
        address_id = p_address_id 
        AND (snapshot_latitude IS NULL OR snapshot_longitude IS NULL);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

GRANT EXECUTE ON FUNCTION public.backfill_address_coords_to_visits TO authenticated;
GRANT EXECUTE ON FUNCTION public.backfill_address_coords_to_visits TO service_role;