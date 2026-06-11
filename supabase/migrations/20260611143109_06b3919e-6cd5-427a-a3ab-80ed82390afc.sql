-- Adicionar colunas de auditoria na tabela addresses
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS geocoding_details JSONB;
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS nominatim_city TEXT;
ALTER TABLE public.addresses ADD COLUMN IF NOT EXISTS nominatim_suburb TEXT;

-- Comentários para documentação
COMMENT ON COLUMN public.addresses.geocoding_details IS 'Retorno completo do Nominatim (addressdetails=1)';
COMMENT ON COLUMN public.addresses.nominatim_city IS 'Cidade extraída do retorno do Nominatim';
COMMENT ON COLUMN public.addresses.nominatim_suburb IS 'Bairro extraído do retorno do Nominatim';

-- Garantir que o status possa ser expandido (se for um check constraint, precisamos atualizar)
-- No momento parece ser livre ou controlado pelo app, mas vamos garantir que não haja restrição impeditiva.
-- Se houver um enum, precisaríamos de ALTER TYPE, mas geralmente usamos TEXT com políticas.
