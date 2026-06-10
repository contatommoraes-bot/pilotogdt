-- Atualiza operational_visits com os novos endereços do raw_attendances
UPDATE public.operational_visits ov
SET 
  destination_address = ra.destination_address,
  normalized_address = ra.normalized_address,
  snapshot_latitude = NULL,
  snapshot_longitude = NULL,
  geo_source = NULL
FROM public.raw_attendances ra
WHERE ov.id = ra.operational_visit_id;

-- Limpa coordenadas dos endereços mestre vinculados às visitas para forçar re-geocodificação
UPDATE public.addresses
SET 
  latitude = NULL, 
  longitude = NULL, 
  geocoding_status = 'pending'
WHERE id IN (SELECT address_id FROM public.operational_visits);