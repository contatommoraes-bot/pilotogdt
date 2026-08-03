-- Fatia 1: auditoria e reserva concorrente de importacoes Connect.
-- Estrategia B: apenas estados que possuem/reservam o arquivo participam
-- da unicidade. error/duplicate nao bloqueiam uma tentativa posterior.

DO $$
DECLARE
  v_running_ids uuid[];
BEGIN
  SELECT ARRAY_AGG(id ORDER BY started_at) INTO v_running_ids
  FROM public.import_batches
  WHERE status = 'running';

  IF COALESCE(array_length(v_running_ids, 1), 0) > 0 THEN
    RAISE EXCEPTION 'Fatia 1 bloqueada: % lote(s) import_batches ainda running. IDs: %',
      array_length(v_running_ids, 1), v_running_ids;
  END IF;
END;
$$;

ALTER TABLE public.import_batches
  ADD COLUMN IF NOT EXISTS origin text;

UPDATE public.import_batches SET origin = 'manual' WHERE origin IS NULL;

ALTER TABLE public.import_batches
  ALTER COLUMN origin SET DEFAULT 'manual',
  ALTER COLUMN origin SET NOT NULL,
  ALTER COLUMN imported_by DROP NOT NULL;

ALTER TABLE public.import_batches
  DROP CONSTRAINT IF EXISTS import_batches_origin_check,
  ADD CONSTRAINT import_batches_origin_check
    CHECK (origin IN ('manual', 'automatic')),
  DROP CONSTRAINT IF EXISTS import_batches_actor_check,
  ADD CONSTRAINT import_batches_actor_check
    CHECK (
      (origin = 'manual' AND imported_by IS NOT NULL)
      OR (origin = 'automatic' AND imported_by IS NULL)
    ),
  DROP CONSTRAINT IF EXISTS import_batches_status_check,
  ADD CONSTRAINT import_batches_status_check
    CHECK (status IN ('running', 'detected', 'processing', 'success', 'duplicate', 'error'));

CREATE UNIQUE INDEX IF NOT EXISTS import_batches_active_file_uk
  ON public.import_batches (data_source_id, file_hash)
  WHERE file_hash IS NOT NULL
    AND status IN ('detected', 'processing', 'success');

CREATE INDEX IF NOT EXISTS idx_import_batches_last_automatic_success
  ON public.import_batches (finished_at DESC)
  WHERE origin = 'automatic' AND status = 'success';

CREATE OR REPLACE FUNCTION public.fn_open_import_batch(
  _source_code text,
  _layout_version text,
  _file_name text,
  _file_hash text,
  _total_rows integer
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_source_id uuid;
  v_batch_id uuid;
BEGIN
  IF v_uid IS NULL OR NOT public.is_active_profile(v_uid)
     OR NOT public.can_perform_action('import', v_uid) THEN
    RAISE EXCEPTION 'Usuario sem permissao para importar.';
  END IF;

  SELECT id INTO v_source_id FROM public.data_sources
   WHERE code = _source_code AND active = true;
  IF v_source_id IS NULL THEN RAISE EXCEPTION 'Fonte de dados indisponivel.'; END IF;

  BEGIN
    INSERT INTO public.import_batches
      (data_source_id, layout_version, file_name, file_hash, imported_by,
       origin, status, total_rows)
    VALUES
      (v_source_id, _layout_version, _file_name, lower(_file_hash), v_uid,
       'manual', 'detected', COALESCE(_total_rows, 0))
    RETURNING id INTO v_batch_id;
  EXCEPTION WHEN unique_violation THEN
    INSERT INTO public.import_batches
      (data_source_id, layout_version, file_name, file_hash, imported_by,
       origin, status, total_rows, finished_at)
    VALUES
      (v_source_id, _layout_version, _file_name, lower(_file_hash), v_uid,
       'manual', 'duplicate', COALESCE(_total_rows, 0), now())
    RETURNING id INTO v_batch_id;
  END;
  RETURN v_batch_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_mark_import_batch_processing(_batch_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.can_perform_action('import', auth.uid()) THEN
    RAISE EXCEPTION 'Usuario sem permissao para importar.';
  END IF;
  UPDATE public.import_batches SET status = 'processing'
   WHERE id = _batch_id AND imported_by = auth.uid() AND status = 'detected';
  IF NOT FOUND THEN RAISE EXCEPTION 'Lote nao pode iniciar processamento.'; END IF;
END;
$$;

-- Existing close functions retain their counters, but may close processing batches.
CREATE OR REPLACE FUNCTION public.fn_close_import_batch_success(_batch_id uuid, _report jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.can_perform_action('import', auth.uid()) THEN
    RAISE EXCEPTION 'Usuario sem permissao para importar.';
  END IF;
  UPDATE public.import_batches SET
    status='success', finished_at=now(),
    imported_rows=COALESCE((_report->>'imported')::int,0),
    duplicates_ignored=COALESCE((_report->>'duplicatesIgnored')::int,0),
    invalid_cod_discarded=COALESCE((_report->>'invalidCodDiscarded')::int,0),
    invalid_rows_discarded=COALESCE((_report->>'invalidRowsDiscarded')::int,0),
    technicians_created=COALESCE((_report->>'techniciansCreated')::int,0),
    total_rows=COALESCE((_report->>'totalRows')::int,total_rows),
    warnings=COALESCE(_report->'warnings','[]'::jsonb),
    duration_ms=COALESCE((_report->>'durationMs')::int,duration_ms)
  WHERE id=_batch_id AND imported_by=auth.uid() AND status='processing';
  IF NOT FOUND THEN RAISE EXCEPTION 'Lote nao pode ser finalizado.'; END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.fn_close_import_batch_error(
  _batch_id uuid, _error text, _partial_report jsonb
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.can_perform_action('import', auth.uid()) THEN
    RAISE EXCEPTION 'Usuario sem permissao para importar.';
  END IF;
  UPDATE public.import_batches SET status='error', finished_at=now(),
    error_message=left(COALESCE(_error,'Erro de importacao.'),1000),
    imported_rows=COALESCE((_partial_report->>'imported')::int,imported_rows),
    duplicates_ignored=COALESCE((_partial_report->>'duplicatesIgnored')::int,duplicates_ignored),
    invalid_cod_discarded=COALESCE((_partial_report->>'invalidCodDiscarded')::int,invalid_cod_discarded),
    invalid_rows_discarded=COALESCE((_partial_report->>'invalidRowsDiscarded')::int,invalid_rows_discarded),
    technicians_created=COALESCE((_partial_report->>'techniciansCreated')::int,technicians_created),
    warnings=COALESCE(_partial_report->'warnings',warnings),
    duration_ms=COALESCE((_partial_report->>'durationMs')::int,duration_ms)
  WHERE id=_batch_id AND imported_by=auth.uid() AND status IN ('detected','processing');
  IF NOT FOUND THEN RAISE EXCEPTION 'Lote nao pode registrar erro.'; END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_mark_import_batch_processing(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_mark_import_batch_processing(uuid) TO authenticated;
