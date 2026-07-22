-- =============================================================================
-- F1-test-plan.sql
-- STATUS: RASCUNHO DOCUMENTAL. Suite de testes SQL prevista para F1-EXEC.
-- NÃO deve ser executada contra o projeto remoto nesta fatia. Serve como
-- especificação executável para revisão. Depende de F1-migration-draft.sql
-- previamente aplicado em ambiente isolado (não autorizado agora).
--
-- Convenções:
--  * Cada bloco começa com BEGIN; termina com ROLLBACK; deixando o banco
--    intocado.
--  * A role assumida é service_role (SET LOCAL ROLE service_role).
--  * IDs, tokens e SHAs são fixos por teste para reprodutibilidade.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- T1 — pcp_prepare cria ingestão nova + attempt reserved
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare(
    'connect',
    repeat('a',64),
    12345, 100, current_date,
    'gha-run-T1', 'idem-T1'
  ) AS payload \gset

  -- Espera: linha em pcp_ingestions com status='active', current_attempt_id set.
  SELECT status, current_attempt_id IS NOT NULL AS has_current
    FROM public.pcp_ingestions WHERE sha256 = repeat('a',64);
  -- Espera: attempt state='reserved', reservation_token_version=1.
  SELECT state, reservation_token_version, commit_deadline > now()
    FROM public.pcp_ingestion_attempts
   WHERE idempotency_key='idem-T1';
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T2 — pcp_prepare idempotente devolve attempt existente SEM novo token
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('b',64), 100, 1, current_date,
                            'gha-run-T2', 'idem-T2');
  SELECT public.pcp_prepare('connect', repeat('b',64), 100, 1, current_date,
                            'gha-run-T2', 'idem-T2') AS replay \gset
  -- Espera: replay ->> 'mode' = 'replay_no_token' e NÃO possui chave 'reservation_token'.
  SELECT (:'replay')::jsonb ->> 'mode',
         (:'replay')::jsonb ? 'reservation_token' AS leaks_token;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T3 — E4: content_metadata_conflict (mesmo sha, tamanho diferente)
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  PERFORM public.pcp_prepare('connect', repeat('c',64), 100, 1, current_date,
                             'run-T3-a', 'idem-T3-a');
  -- Espera: RAISE 'content_metadata_conflict'
  BEGIN
    PERFORM public.pcp_prepare('connect', repeat('c',64), 999, 1, current_date,
                               'run-T3-b','idem-T3-b');
    RAISE EXCEPTION 'test_failed_expected_conflict';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'content_metadata_conflict' THEN RAISE; END IF;
  END;
  -- Não deve criar nova tentativa.
  SELECT count(*) = 1 AS single_attempt
    FROM public.pcp_ingestion_attempts a
    JOIN public.pcp_ingestions i ON i.id=a.ingestion_id
   WHERE i.sha256=repeat('c',64);
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T4 — pcp_commit_begin: token válido, versão OK, deadline OK, reserved
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('d',64), 100, 1, current_date,
                            'run-T4','idem-T4') AS p \gset
  SELECT public.pcp_commit_begin(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    (:'p')::jsonb->>'reservation_token',
    1,
    'lease-token-T4',
    'edge-fn/host-1',
    interval '2 minutes'
  );
  SELECT state, processing_lease_version, processing_lease_expires_at > now()
    FROM public.pcp_ingestion_attempts
   WHERE id = ((:'p')::jsonb->>'attempt_id')::uuid;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T5 — pcp_commit_begin rejeita token errado (hash mismatch)
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('e',64), 100, 1, current_date,
                            'run-T5','idem-T5') AS p \gset
  BEGIN
    PERFORM public.pcp_commit_begin(
      ((:'p')::jsonb->>'attempt_id')::uuid,
      'not-the-real-token', 1, 'lease-x', 'h', interval '1 minute');
    RAISE EXCEPTION 'test_failed';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'reservation_token_invalid' THEN RAISE; END IF;
  END;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T6 — pcp_commit_begin rejeita deadline vencido
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('f',64), 100, 1, current_date,
                            'run-T6','idem-T6') AS p \gset
  UPDATE public.pcp_ingestion_attempts
     SET commit_deadline = now() - interval '1 second'
   WHERE id = ((:'p')::jsonb->>'attempt_id')::uuid;
  BEGIN
    PERFORM public.pcp_commit_begin(
      ((:'p')::jsonb->>'attempt_id')::uuid,
      (:'p')::jsonb->>'reservation_token', 1,
      'lease', 'h', interval '1 minute');
    RAISE EXCEPTION 'test_failed';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'reservation_expired' THEN RAISE; END IF;
  END;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T7 — E2: pcp_open_import_batch_system exige state=processing e lease vigente
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('7',64), 100, 1, current_date,
                            'run-T7','idem-T7') AS p \gset
  -- reserved -> falha
  BEGIN
    PERFORM public.pcp_open_import_batch_system(
      ((:'p')::jsonb->>'attempt_id')::uuid,
      'lease','1','connect','connect-v1','file.xlsx','sha',1);
    RAISE EXCEPTION 'test_failed';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'invalid_state' THEN RAISE; END IF;
  END;
  SELECT count(*) = 0 AS no_batch_created FROM public.import_batches
   WHERE actor_kind='system';
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T8 — E2 caminho feliz: open + finalize succeeded fecha lote
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('8',64), 100, 1, current_date,
                            'run-T8','idem-T8') AS p \gset
  PERFORM public.pcp_commit_begin(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    (:'p')::jsonb->>'reservation_token', 1,
    'lease-T8','edge/h', interval '5 minutes');
  PERFORM public.pcp_open_import_batch_system(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    'lease-T8', 1,
    'connect','connect-v1','pcp.xlsx', repeat('8',64), 100);
  PERFORM public.pcp_finalize(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    'lease-T8', 1, 'succeeded',
    jsonb_build_object('imported',100,'duplicatesIgnored',0,'invalidCodDiscarded',0,'invalidRowsDiscarded',0,'techniciansCreated',3,'totalRows',100,'durationMs',1234),
    NULL, NULL);
  -- attempt succeeded, ingestion succeeded, lote success
  SELECT a.state, i.status, b.status
    FROM public.pcp_ingestion_attempts a
    JOIN public.pcp_ingestions i ON i.id=a.ingestion_id
    JOIN public.import_batches b ON b.id=a.import_batch_id
   WHERE a.id = ((:'p')::jsonb->>'attempt_id')::uuid;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T9 — E3 replay idêntico devolve snapshot sem mutação
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('9',64), 100, 1, current_date,
                            'run-T9','idem-T9') AS p \gset
  PERFORM public.pcp_commit_begin(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    (:'p')::jsonb->>'reservation_token', 1,
    'lease-T9','edge/h', interval '5 minutes');
  PERFORM public.pcp_finalize(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    'lease-T9', 1, 'succeeded',
    '{"imported":10}'::jsonb, NULL, NULL);
  -- replay idêntico
  SELECT public.pcp_finalize(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    'lease-T9', 1, 'succeeded',
    '{"imported":10}'::jsonb, NULL, NULL) AS r \gset
  SELECT (:'r')::jsonb->>'mode' = 'replay' AS replayed;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T10 — E3 replay com payload divergente → idempotent_conflict
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('A',64), 100, 1, current_date,
                            'run-T10','idem-T10') AS p \gset
  PERFORM public.pcp_commit_begin(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    (:'p')::jsonb->>'reservation_token', 1,
    'lease-T10','edge/h', interval '5 minutes');
  PERFORM public.pcp_finalize(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    'lease-T10', 1, 'succeeded',
    '{"imported":10}'::jsonb, NULL, NULL);
  BEGIN
    PERFORM public.pcp_finalize(
      ((:'p')::jsonb->>'attempt_id')::uuid,
      'lease-T10', 1, 'succeeded',
      '{"imported":99}'::jsonb, NULL, NULL);
    RAISE EXCEPTION 'test_failed';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'idempotent_conflict' THEN RAISE; END IF;
  END;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T11 — E3 replay com token diferente → idempotent_conflict
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('B',64), 100, 1, current_date,
                            'run-T11','idem-T11') AS p \gset
  PERFORM public.pcp_commit_begin(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    (:'p')::jsonb->>'reservation_token', 1,
    'lease-T11','edge/h', interval '5 minutes');
  PERFORM public.pcp_finalize(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    'lease-T11', 1, 'succeeded', '{}'::jsonb, NULL, NULL);
  BEGIN
    PERFORM public.pcp_finalize(
      ((:'p')::jsonb->>'attempt_id')::uuid,
      'other-lease', 1, 'succeeded', '{}'::jsonb, NULL, NULL);
    RAISE EXCEPTION 'test_failed';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'idempotent_conflict' THEN RAISE; END IF;
  END;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T12 — E5: orphaned NÃO permite nova tentativa automática
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('C',64), 100, 1, current_date,
                            'run-T12','idem-T12-a') AS p \gset
  UPDATE public.pcp_ingestion_attempts
     SET state='orphaned'
   WHERE id = ((:'p')::jsonb->>'attempt_id')::uuid;
  UPDATE public.pcp_ingestions
     SET status='orphaned'
   WHERE sha256=repeat('C',64);
  BEGIN
    PERFORM public.pcp_prepare('connect', repeat('C',64), 100, 1, current_date,
                               'run-T12-b','idem-T12-b');
    RAISE EXCEPTION 'test_failed';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT IN ('ingestion_state_forbids_new_attempt','previous_attempt_blocks_new')
      THEN RAISE; END IF;
  END;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T13 — failed_retryable permite nova tentativa com github_run_id novo
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('D',64), 100, 1, current_date,
                            'run-T13-a','idem-T13-a') AS p \gset
  PERFORM public.pcp_commit_begin(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    (:'p')::jsonb->>'reservation_token', 1,
    'lease','h', interval '5 minutes');
  PERFORM public.pcp_finalize(
    ((:'p')::jsonb->>'attempt_id')::uuid,
    'lease', 1, 'failed_retryable',
    '{}'::jsonb, 'unknown', '{}'::jsonb);
  -- nova tentativa permitida
  SELECT public.pcp_prepare('connect', repeat('D',64), 100, 1, current_date,
                            'run-T13-b','idem-T13-b') AS p2 \gset
  SELECT ((:'p2')::jsonb->>'mode') = 'new_attempt' AS opened_new;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T14 — ACL: authenticated NÃO pode executar RPCs pcp_*
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM public.pcp_prepare('connect', repeat('E',64), 1, 1, current_date, 'r','i');
    RAISE EXCEPTION 'test_failed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T15 — Unicidade de attempt aberto por ingestão
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  SELECT public.pcp_prepare('connect', repeat('F',64), 100, 1, current_date,
                            'run-T15','idem-T15') AS p \gset
  -- Tentar inserir manualmente uma segunda tentativa reserved para a mesma ingestão
  BEGIN
    INSERT INTO public.pcp_ingestion_attempts
      (ingestion_id, state, github_run_id, idempotency_key,
       internal_path, reservation_token_hash, reservation_token_version, commit_deadline)
    SELECT ingestion_id, 'reserved', 'x','y','p','h',1, now()+interval '1 min'
      FROM public.pcp_ingestion_attempts WHERE id = ((:'p')::jsonb->>'attempt_id')::uuid;
    RAISE EXCEPTION 'test_failed';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T16 — import_batches_actor_shape_chk bloqueia formas inválidas
-- -----------------------------------------------------------------------------
BEGIN;
  SET LOCAL ROLE service_role;
  -- system sem origin
  BEGIN
    INSERT INTO public.import_batches
      (data_source_id, imported_by, actor_kind, origin, pcp_attempt_id, status, total_rows)
    SELECT id, NULL, 'system', NULL, gen_random_uuid(), 'running', 0
      FROM public.data_sources LIMIT 1;
    RAISE EXCEPTION 'test_failed';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  -- user com origin
  BEGIN
    INSERT INTO public.import_batches
      (data_source_id, imported_by, actor_kind, origin, status, total_rows)
    SELECT id, gen_random_uuid(), 'user', 'pcp-connect', 'running', 0
      FROM public.data_sources LIMIT 1;
    RAISE EXCEPTION 'test_failed';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
ROLLBACK;

-- -----------------------------------------------------------------------------
-- T17 — Fluxo Connect legado (fn_open_import_batch) permanece funcional
-- -----------------------------------------------------------------------------
-- (executar como usuário com can_perform_action('import') = true; teste
-- documental — depende de auth.uid() setado. Fora do escopo automatizado
-- desta suite, mas listado para checklist de regressão manual em F1-EXEC.)
