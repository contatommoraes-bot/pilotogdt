-- Normalize internal data source code for Connect
UPDATE public.data_sources
   SET code = 'connect'
 WHERE code = 'conectar';

-- Normalize any legacy import batch statuses if present
UPDATE public.import_batches
   SET status = CASE status
     WHEN 'executando' THEN 'running'
     WHEN 'correndo' THEN 'running'
     WHEN 'em execução' THEN 'running'
     WHEN 'em execucao' THEN 'running'
     WHEN 'sucesso' THEN 'success'
     WHEN 'erro' THEN 'error'
     ELSE status
   END
 WHERE status IN ('executando', 'correndo', 'em execução', 'em execucao', 'sucesso', 'erro');

-- Recreate status CHECK constraint with only technical values
ALTER TABLE public.import_batches
  DROP CONSTRAINT IF EXISTS import_batches_status_check;

ALTER TABLE public.import_batches
  ADD CONSTRAINT import_batches_status_check
  CHECK (status = ANY (ARRAY['running'::text, 'success'::text, 'error'::text]));

-- Ensure open RPC writes the technical running status
CREATE OR REPLACE FUNCTION public.fn_open_import_batch(
  _source_code text,
  _layout_version text,
  _file_name text,
  _file_hash text,
  _total_rows integer
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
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
$function$;

-- Ensure success RPC writes success and only closes running batches
CREATE OR REPLACE FUNCTION public.fn_close_import_batch_success(_batch_id uuid, _report jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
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
$function$;

-- Ensure error RPC writes error and only closes running batches
CREATE OR REPLACE FUNCTION public.fn_close_import_batch_error(_batch_id uuid, _error text, _partial_report jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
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
$function$;