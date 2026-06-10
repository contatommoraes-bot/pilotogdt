UPDATE public.raw_attendances
SET 
  cidade = COALESCE(cidade, 'ANANINDEUA'),
  uf = COALESCE(uf, 'PA'),
  pais = COALESCE(pais, 'BRASIL'),
  destination_address = CASE 
    WHEN destination_address NOT LIKE '%, BRASIL' THEN 
      destination_address || ', ' || COALESCE(numero, '') || ', ' || COALESCE(bairro, '') || ', ' || COALESCE(cidade, 'ANANINDEUA') || ', ' || COALESCE(uf, 'PA') || ', BRASIL'
    ELSE destination_address
  END,
  normalized_address = UPPER(CASE 
    WHEN destination_address NOT LIKE '%, BRASIL' THEN 
      destination_address || ', ' || COALESCE(numero, '') || ', ' || COALESCE(bairro, '') || ', ' || COALESCE(cidade, 'ANANINDEUA') || ', ' || COALESCE(uf, 'PA') || ', BRASIL'
    ELSE destination_address
  END);