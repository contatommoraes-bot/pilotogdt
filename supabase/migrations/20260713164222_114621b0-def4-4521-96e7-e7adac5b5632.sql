
-- ============================================================
-- Etapa 2: Rastreabilidade de importações
-- Aditivo e reversível. Não altera hash, dedup, consolidação,
-- KM, snapshots, rotas ou telas.
-- ============================================================

-- 1) data_sources ---------------------------------------------
CREATE TABLE IF NOT EXISTS public.data_sources (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name         text NOT NULL,
  code         text NOT NULL UNIQUE,
  type         text NOT NULL CHECK (type IN ('excel','csv','api','manual')),
  description  text,
  active       boolean NOT NULL DEFAULT true,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

GRANT SELECT ON public.data_sources TO authenticated;
GRANT ALL    ON public.data_sources TO service_role;

ALTER TABLE public.data_sources ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS data_sources_select_active_profile ON public.data_sources;
CREATE POLICY data_sources_select_active_profile
  ON public.data_sources
  FOR SELECT
  TO authenticated
  USING (public.is_active_profile(auth.uid()));

DROP TRIGGER IF EXISTS trg_data_sources_updated_at ON public.data_sources;
CREATE TRIGGER trg_data_sources_updated_at
  BEFORE UPDATE ON public.data_sources
  FOR EACH ROW EXECUTE FUNCTION public.gdt_set_updated_at();


-- 2) import_batches -------------------------------------------
CREATE TABLE IF NOT EXISTS public.import_batches (
  id                       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  data_source_id           uuid NOT NULL REFERENCES public.data_sources(id) ON DELETE RESTRICT,
  layout_version           text,
  file_name                text,
  file_hash                text,
  imported_by              uuid NOT NULL,
  started_at               timestamptz NOT NULL DEFAULT now(),
  finished_at              timestamptz,
  status                   text NOT NULL DEFAULT 'running'
                            CHECK (status IN ('running','success','error')),
  total_rows               integer NOT NULL DEFAULT 0,
  imported_rows            integer NOT NULL DEFAULT 0,
  duplicates_ignored       integer NOT NULL DEFAULT 0,
  invalid_cod_discarded    integer NOT NULL DEFAULT 0,
  invalid_rows_discarded   integer NOT NULL DEFAULT 0,
  technicians_created      integer NOT NULL DEFAULT 0,
  warnings                 jsonb NOT NULL DEFAULT '[]'::jsonb,
  error_message            text,
  duration_ms              integer,
  created_at               timestamptz NOT NULL DEFAULT now(),
  updated_at               timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_import_batches_data_source_id ON public.import_batches(data_source_id);
CREATE INDEX IF NOT EXISTS idx_import_batches_imported_by    ON public.import_batches(imported_by);
CREATE INDEX IF NOT EXISTS idx_import_batches_started_at     ON public.import_batches(started_at DESC);

-- Somente SELECT via Data API. Escrita passa pelas RPCs SECURITY DEFINER abaixo.
GRANT SELECT ON public.import_batches TO authenticated;
GRANT ALL    ON public.import_batches TO service_role;

ALTER TABLE public.import_batches ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS import_batches_select_own_or_mgmt ON public.import_batches;
CREATE POLICY import_batches_select_own_or_mgmt
  ON public.import_batches
  FOR SELECT
  TO authenticated
  USING (
    public.is_management(auth.uid())
    OR imported_by = auth.uid()
  );

DROP TRIGGER IF EXISTS trg_import_batches_updated_at ON public.import_batches;
CREATE TRIGGER trg_import_batches_updated_at
  BEFORE UPDATE ON public.import_batches
  FOR EACH ROW EXECUTE FUNCTION public.gdt_set_updated_at();


-- 3) Vínculo em raw_attendances (nullable, sem backfill) ------
ALTER TABLE public.raw_attendances
  ADD COLUMN IF NOT EXISTS import_batch_id uuid NULL
    REFERENCES public.import_batches(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_raw_attendances_import_batch_id
  ON public.raw_attendances(import_batch_id);


-- 4) RPCs SECURITY DEFINER (única superfície de escrita) ------

-- Abre um lote. Só quem tem permissão 'import'.
CREATE OR REPLACE FUNCTION public.fn_open_import_batch(
  _source_code    text,
  _layout_version text,
  _file_name      text,
  _file_hash      text,
  _total_rows     integer
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_source_id uuid;
  v_batch_id  uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Usuário não autenticado.';
  END IF;
  IF NOT public.is_active_profile(v_uid) THEN
    RAISE EXCEPTION 'Perfil inativo ou não cadastrado.';
  END IF;
  IF NOT public.can_perform_action('import', v_uid) THEN
    RAISE EXCEPTION 'Seu perfil não tem permissão para importar.';
  END IF;

  SELECT id INTO v_source_id
    FROM public.data_sources
   WHERE code = _source_code
     AND active = true;

  IF v_source_id IS NULL THEN
    RAISE EXCEPTION 'Fonte de dados % não encontrada ou inativa.', _source_code;
  END IF;

  INSERT INTO public.import_batches (
    data_source_id, layout_version, file_name, file_hash,
    imported_by, status, total_rows
  ) VALUES (
    v_source_id, _layout_version, _file_name, _file_hash,
    v_uid, 'running', COALESCE(_total_rows, 0)
  )
  RETURNING id INTO v_batch_id;

  RETURN v_batch_id;
END;
$$;

-- Fecha lote com sucesso. Só o próprio criador, enquanto running.
CREATE OR REPLACE FUNCTION public.fn_close_import_batch_success(
  _batch_id uuid,
  _report   jsonb
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_updated integer;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Usuário não autenticado.';
  END IF;
  IF NOT public.can_perform_action('import', v_uid) THEN
    RAISE EXCEPTION 'Seu perfil não tem permissão para importar.';
  END IF;

  UPDATE public.import_batches
     SET status                 = 'success',
         finished_at            = now(),
         imported_rows          = COALESCE((_report->>'imported')::int, 0),
         duplicates_ignored     = COALESCE((_report->>'duplicatesIgnored')::int, 0),
         invalid_cod_discarded  = COALESCE((_report->>'invalidCodDiscarded')::int, 0),
         invalid_rows_discarded = COALESCE((_report->>'invalidRowsDiscarded')::int, 0),
         technicians_created    = COALESCE((_report->>'techniciansCreated')::int, 0),
         total_rows             = COALESCE((_report->>'totalRows')::int, total_rows),
         warnings               = COALESCE(_report->'warnings', '[]'::jsonb),
         duration_ms            = COALESCE((_report->>'durationMs')::int, duration_ms)
   WHERE id = _batch_id
     AND imported_by = v_uid
     AND status = 'running';

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated = 0 THEN
    RAISE EXCEPTION 'Lote não encontrado, já finalizado ou pertence a outro usuário.';
  END IF;
END;
$$;

-- Fecha lote com erro. Só o próprio criador, enquanto running.
CREATE OR REPLACE FUNCTION public.fn_close_import_batch_error(
  _batch_id        uuid,
  _error           text,
  _partial_report  jsonb
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_updated integer;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Usuário não autenticado.';
  END IF;
  IF NOT public.can_perform_action('import', v_uid) THEN
    RAISE EXCEPTION 'Seu perfil não tem permissão para importar.';
  END IF;

  UPDATE public.import_batches
     SET status                 = 'error',
         finished_at            = now(),
         error_message          = _error,
         imported_rows          = COALESCE((_partial_report->>'imported')::int, imported_rows),
         duplicates_ignored     = COALESCE((_partial_report->>'duplicatesIgnored')::int, duplicates_ignored),
         invalid_cod_discarded  = COALESCE((_partial_report->>'invalidCodDiscarded')::int, invalid_cod_discarded),
         invalid_rows_discarded = COALESCE((_partial_report->>'invalidRowsDiscarded')::int, invalid_rows_discarded),
         technicians_created    = COALESCE((_partial_report->>'techniciansCreated')::int, technicians_created),
         warnings               = COALESCE(_partial_report->'warnings', warnings),
         duration_ms            = COALESCE((_partial_report->>'durationMs')::int, duration_ms)
   WHERE id = _batch_id
     AND imported_by = v_uid
     AND status = 'running';

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated = 0 THEN
    RAISE EXCEPTION 'Lote não encontrado, já finalizado ou pertence a outro usuário.';
  END IF;
END;
$$;

-- GRANTS restritos: só authenticated pode executar; PUBLIC/anon revogados.
REVOKE ALL ON FUNCTION public.fn_open_import_batch(text, text, text, text, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.fn_close_import_batch_success(uuid, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.fn_close_import_batch_error(uuid, text, jsonb) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.fn_open_import_batch(text, text, text, text, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_close_import_batch_success(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_close_import_batch_error(uuid, text, jsonb) TO authenticated;


-- 5) Seed inicial ---------------------------------------------
INSERT INTO public.data_sources (name, code, type, description, active)
VALUES ('Connect', 'connect', 'excel', 'Exportação de atendimentos do Connect', true)
ON CONFLICT (code) DO NOTHING;
