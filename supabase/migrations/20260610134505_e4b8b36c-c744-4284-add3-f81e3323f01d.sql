-- 1. Evolução da tabela addresses para suportar geocodificação e status
ALTER TABLE public.addresses 
ADD COLUMN IF NOT EXISTS latitude DOUBLE PRECISION,
ADD COLUMN IF NOT EXISTS longitude DOUBLE PRECISION,
ADD COLUMN IF NOT EXISTS geocoding_status TEXT DEFAULT 'pending' CHECK (geocoding_status IN ('pending', 'completed', 'failed', 'manual')),
ADD COLUMN IF NOT EXISTS last_geocoded_at TIMESTAMP WITH TIME ZONE,
ADD COLUMN IF NOT EXISTS manual_correction BOOLEAN DEFAULT false;

-- 2. Tabela de histórico/auditoria de correções de endereços
CREATE TABLE IF NOT EXISTS public.address_corrections (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    address_id UUID NOT NULL REFERENCES public.addresses(id),
    old_latitude DOUBLE PRECISION,
    old_longitude DOUBLE PRECISION,
    new_latitude DOUBLE PRECISION,
    new_longitude DOUBLE PRECISION,
    correction_reason TEXT,
    corrected_by UUID, -- Referência a auth.users (opcional se não houver auth completo ainda)
    created_at TIMESTAMP WITH TIME ZONE DEFAULT now()
);

GRANT SELECT, INSERT ON public.address_corrections TO authenticated;
GRANT ALL ON public.address_corrections TO service_role;
ALTER TABLE public.address_corrections ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Permitir leitura de correções para usuários autenticados" ON public.address_corrections FOR SELECT TO authenticated USING (true);
CREATE POLICY "Permitir inserção de correções para usuários autenticados" ON public.address_corrections FOR INSERT TO authenticated WITH CHECK (true);

-- 3. Adição de endereço base para técnicos
ALTER TABLE public.technicians
ADD COLUMN IF NOT EXISTS base_address_id UUID REFERENCES public.addresses(id);

-- 4. Preparação de operational_visits para paradas manuais
-- Adicionando coluna para diferenciar visitas de sistema de paradas manuais
ALTER TABLE public.operational_visits
ADD COLUMN IF NOT EXISTS visit_type TEXT DEFAULT 'system_visit' CHECK (visit_type IN ('system_visit', 'manual_stop')),
ADD COLUMN IF NOT EXISTS stop_reason TEXT CHECK (stop_reason IN (
    'APOIO_A_OUTRO_TECNICO',
    'RETORNO_A_BASE',
    'BUSCA_DE_MATERIAL',
    'ATIVIDADE_DESATRIBUIDA',
    'ATIVIDADE_FORA_TOA',
    'CORRECAO_DE_GEO',
    'OUTROS'
));

-- 5. Índices para performance em geocodificação
CREATE INDEX IF NOT EXISTS idx_addresses_geocoding_status ON public.addresses(geocoding_status);
CREATE INDEX IF NOT EXISTS idx_addresses_normalized_address ON public.addresses(normalized_address);
