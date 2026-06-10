-- 1. Vincular raw_attendances a operational_visits
ALTER TABLE public.raw_attendances 
  ADD COLUMN operational_visit_id UUID REFERENCES public.operational_visits(id) ON DELETE SET NULL;

CREATE INDEX idx_raw_attendances_operational_visit_id ON public.raw_attendances (operational_visit_id);

-- 2. Expandir operational_visits para atender às Regras 9 e 11
ALTER TABLE public.operational_visits
  RENAME COLUMN visit_date TO registration_date;

ALTER TABLE public.operational_visits
  ADD COLUMN destination_address TEXT,
  ADD COLUMN normalized_address TEXT,
  ADD COLUMN visit_anomaly BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN anomaly_reason TEXT,
  ADD COLUMN updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- 3. Atualizar endereços existentes em operational_visits se houver dados (opcional, mas bom para consistência)
-- Como a fase de consolidação ainda vai rodar, novos dados preencherão isso.

-- 4. Adicionar gatilho de updated_at
CREATE TRIGGER trg_operational_visits_updated_at
  BEFORE UPDATE ON public.operational_visits
  FOR EACH ROW EXECUTE FUNCTION public.gdt_set_updated_at();

-- 5. Ajustar comentários
COMMENT ON COLUMN public.operational_visits.visit_anomaly IS 'Indica se a visita possui anomalias operacionais (ex: WO com > 10 OS).';
COMMENT ON COLUMN public.operational_visits.anomaly_reason IS 'Motivo da anomalia detectada.';
COMMENT ON COLUMN public.raw_attendances.operational_visit_id IS 'Vínculo explícito com a visita operacional consolidada.';
