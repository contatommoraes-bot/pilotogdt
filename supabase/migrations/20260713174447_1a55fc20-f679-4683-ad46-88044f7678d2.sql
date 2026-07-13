
-- Etapa 3: identidade de origem em raw_attendances (aditivo)
ALTER TABLE public.raw_attendances
  ADD COLUMN IF NOT EXISTS data_source_id uuid NULL REFERENCES public.data_sources(id),
  ADD COLUMN IF NOT EXISTS source_record_id text NULL,
  ADD COLUMN IF NOT EXISTS source_layout_version text NULL;

-- Índices parciais (diagnóstico/consulta futura). Nenhum UNIQUE nesta etapa.
CREATE INDEX IF NOT EXISTS idx_raw_att_source_extid
  ON public.raw_attendances (data_source_id, source_record_id)
  WHERE data_source_id IS NOT NULL AND source_record_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_raw_att_source_layout
  ON public.raw_attendances (data_source_id, source_layout_version)
  WHERE data_source_id IS NOT NULL;

-- Backfill: apenas nos novos campos, a partir do lote de importação.
UPDATE public.raw_attendances r
   SET data_source_id = ib.data_source_id,
       source_layout_version = COALESCE(ib.layout_version, r.source_layout_version)
  FROM public.import_batches ib
 WHERE r.import_batch_id = ib.id
   AND r.data_source_id IS NULL;
