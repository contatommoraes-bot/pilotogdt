-- 1) Campos aditivos, todos nullable
ALTER TABLE public.raw_attendances
  ADD COLUMN IF NOT EXISTS consolidation_status text,
  ADD COLUMN IF NOT EXISTS consolidation_discard_reason text,
  ADD COLUMN IF NOT EXISTS consolidation_processed_at timestamptz;

-- 2) CHECK dos valores permitidos
ALTER TABLE public.raw_attendances
  DROP CONSTRAINT IF EXISTS raw_attendances_consolidation_status_check;

ALTER TABLE public.raw_attendances
  ADD CONSTRAINT raw_attendances_consolidation_status_check
  CHECK (
    consolidation_status IS NULL
    OR consolidation_status IN ('pending','consolidated','discarded')
  );

-- 3) Índice parcial para a fila de consolidação
CREATE INDEX IF NOT EXISTS idx_raw_attendances_consolidation_pending
  ON public.raw_attendances (registration_date)
  WHERE consolidation_status IS NULL OR consolidation_status = 'pending';

-- 4) Backfill inicial (só nos novos campos)
UPDATE public.raw_attendances
   SET consolidation_status = 'consolidated',
       consolidation_processed_at = COALESCE(imported_at, now())
 WHERE operational_visit_id IS NOT NULL
   AND consolidation_status IS NULL;

UPDATE public.raw_attendances
   SET consolidation_status = 'pending'
 WHERE operational_visit_id IS NULL
   AND consolidation_status IS NULL;
