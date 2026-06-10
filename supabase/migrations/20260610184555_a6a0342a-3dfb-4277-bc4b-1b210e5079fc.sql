-- Update Jefferson's raw attendances for 08/06/2026
UPDATE public.raw_attendances 
SET 
  house_number = '684', 
  neighborhood = 'CRUZEIRO', 
  cidade = 'BELEM', 
  cep = '66812-450',
  full_geocode_address = 'R DOIS DE DEZEMBRO, 684, CRUZEIRO, BELEM, PA, BRASIL, 66812-450',
  destination_address = 'R DOIS DE DEZEMBRO, 684, CRUZEIRO, BELEM, PA, BRASIL, 66812-450',
  address_id = NULL
WHERE technician_name_original = 'JEFFERSON CORREA LOUREIRO' 
AND registration_date = '2026-06-08' 
AND destination_address LIKE '%R DOIS DE DEZEMBRO%';

UPDATE public.raw_attendances 
SET 
  house_number = '426', 
  neighborhood = 'CRUZEIRO', 
  cidade = 'BELEM', 
  cep = '66810-080',
  full_geocode_address = 'R CEL JUVENCIO SARMENTO, 426, CRUZEIRO, BELEM, PA, BRASIL, 66810-080',
  destination_address = 'R CEL JUVENCIO SARMENTO, 426, CRUZEIRO, BELEM, PA, BRASIL, 66810-080',
  address_id = NULL
WHERE technician_name_original = 'JEFFERSON CORREA LOUREIRO' 
AND registration_date = '2026-06-08' 
AND destination_address LIKE '%R CEL JUVENCIO SARMENTO%';

UPDATE public.raw_attendances 
SET 
  house_number = '415', 
  neighborhood = 'MARACACUERA (ICOARACI)', 
  cidade = 'BELEM', 
  full_geocode_address = 'EST DA MARACACUERA, 415, MARACACUERA (ICOARACI), BELEM, PA, BRASIL',
  destination_address = 'EST DA MARACACUERA, 415, MARACACUERA (ICOARACI), BELEM, PA, BRASIL',
  address_id = NULL
WHERE technician_name_original = 'JEFFERSON CORREA LOUREIRO' 
AND registration_date = '2026-06-08' 
AND destination_address LIKE '%EST DA MARACACUERA%';

UPDATE public.raw_attendances 
SET 
  cidade = 'BELEM', 
  full_geocode_address = 'PSG SANTA MARIA, BELEM, PA, BRASIL',
  destination_address = 'PSG SANTA MARIA, BELEM, PA, BRASIL',
  address_id = NULL
WHERE technician_name_original = 'JEFFERSON CORREA LOUREIRO' 
AND registration_date = '2026-06-08' 
AND destination_address LIKE '%PSG SANTA MARIA%';

-- Now update operational_visits
UPDATE public.operational_visits ov
SET 
  house_number = ra.house_number,
  neighborhood = ra.neighborhood,
  city = ra.cidade,
  postal_code = ra.cep,
  full_geocode_address = ra.full_geocode_address,
  destination_address = ra.destination_address,
  address_id = NULL, -- Force re-geocoding in Phase 5 test
  snapshot_latitude = NULL, -- Clear old snapshots to force backfill
  snapshot_longitude = NULL
FROM public.raw_attendances ra
WHERE ov.id = ra.operational_visit_id
AND ra.technician_name_original = 'JEFFERSON CORREA LOUREIRO'
AND ra.registration_date = '2026-06-08';
