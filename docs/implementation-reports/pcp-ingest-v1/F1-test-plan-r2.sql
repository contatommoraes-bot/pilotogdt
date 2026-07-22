-- =============================================================================
-- F1-test-plan-r2.sql
-- STATUS: RASCUNHO DOCUMENTAL EXECUTÁVEL EM AMBIENTE LOCAL DESCARTÁVEL.
-- NÃO deve ser executado contra qualquer projeto Supabase remoto.
-- F1-EXEC não autorizada.
--
-- Substitui integralmente F1-test-plan-r1.sql. Depende de
-- F1-migration-draft-r2.sql previamente aplicado em banco local vazio.
-- Toda expectativa não satisfeita falha com EXCEPTION.
-- =============================================================================

\set ON_ERROR_STOP on

-- -----------------------------------------------------------------------------
-- Guardrail: exige marcador de ambiente local descartável.
-- -----------------------------------------------------------------------------
DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'pcp_local_test_marker'
  ) THEN
    RAISE EXCEPTION
      'refusing to run: public.pcp_local_test_marker is missing. '
      'This suite is executable only against a disposable local Supabase.';
  END IF;
END
$guard$;

-- Helpers reutilizáveis
CREATE OR REPLACE FUNCTION pg_temp.assert_true(_cond boolean, _msg text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF _cond IS NOT TRUE THEN
    RAISE EXCEPTION 'ASSERT_FAIL: %', _msg;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION pg_temp.assert_raises(_sql text, _code text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE _sql;
    RAISE EXCEPTION 'ASSERT_FAIL: expected %, got no exception', _code;
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> _code THEN
      RAISE EXCEPTION 'ASSERT_FAIL: expected %, got %', _code, SQLERRM;
    END IF;
  END;
END $$;

CREATE OR REPLACE FUNCTION pg_temp.hex64(_c text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT repeat(_c, 64) $$;

-- Fixture user_id para fluxo manual (T28). No banco local, esse UUID
-- deve existir em auth.users antes da suíte; caso contrário T28 falha.
CREATE OR REPLACE FUNCTION pg_temp.fixture_user() RETURNS uuid
LANGUAGE sql IMMUTABLE AS $$ SELECT '00000000-0000-0000-0000-0000000000ff'::uuid $$;

-- =============================================================================
-- T1 — migration aplicou integralmente
-- =============================================================================
DO $$ BEGIN
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM pg_type WHERE typname IN
      ('pcp_ingestion_status','pcp_attempt_state','pcp_integrity_cause',
       'pcp_error_code')) = 4,
    'T1 enums');
  PERFORM pg_temp.assert_true(
    to_regclass('public.pcp_ingestions') IS NOT NULL, 'T1 pcp_ingestions');
  PERFORM pg_temp.assert_true(
    to_regclass('public.pcp_ingestion_attempts') IS NOT NULL,
    'T1 pcp_ingestion_attempts');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname IN
      ('pcp_prepare','pcp_commit_begin','pcp_open_import_batch_system',
       'pcp_finalize','pcp_lease_renew','pcp_lease_takeover',
       'pcp_hash_token','pcp_bytea_eq_ct','pcp_normalize_counters',
       'pcp_normalize_integrity_facts','pcp_finalization_digest',
       'pcp_error_message_for',
       'pcp_check_attempt_batch_mirror','pcp_check_batch_attempt_mirror',
       'pcp_ingestions_check_current_attempt')) = 15,
    'T1 rpc set');
END $$;

-- =============================================================================
-- T2 — SHA validado; source fixo
-- =============================================================================
DO $$
DECLARE r jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('a'), 100, 1, current_date,
       now(), 'T2-run', public.pcp_hash_token('reservation:v1','tok-T2'));
  PERFORM pg_temp.assert_true(
    (SELECT source FROM public.pcp_ingestions WHERE sha256=pg_temp.hex64('a'))
       = 'pcp-connect', 'T2 source fixed');
  PERFORM pg_temp.assert_raises(
    $q$SELECT public.pcp_prepare('SHORT', 100, 1, current_date,
        now(), 'T2b', public.pcp_hash_token('reservation:v1','x'))$q$,
    'sha256_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T3 — (source,sha) UNIQUE; nova tentativa dentro da MESMA ingestão
-- =============================================================================
DO $$
DECLARE r1 jsonb; r2 jsonb; ing uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r1 := public.pcp_prepare(pg_temp.hex64('b'), 10, 1, current_date, now(),
        'T3-run-1', public.pcp_hash_token('reservation:v1','tok1'));
  UPDATE public.pcp_ingestion_attempts
     SET state='failed_retryable',
         finalization_lease_token_hash=public.pcp_hash_token('finalization-lease:v1','x'),
         finalization_lease_version=1,
         finalization_lease_holder='h',
         finalization_payload_digest=digest('x','sha256'),
         finalization_result='failed_retryable',
         finalization_error_code='transient_worker_error',
         finalization_completed_at=now()
   WHERE id=(r1->>'attempt_id')::uuid;
  UPDATE public.pcp_ingestions SET status='failed', current_attempt_id=NULL
   WHERE id=(r1->>'ingestion_id')::uuid;
  r2 := public.pcp_prepare(pg_temp.hex64('b'), 10, 1, current_date, now(),
        'T3-run-2', public.pcp_hash_token('reservation:v1','tok2'));
  SELECT id INTO ing FROM public.pcp_ingestions WHERE sha256=pg_temp.hex64('b');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM public.pcp_ingestions WHERE sha256=pg_temp.hex64('b'))=1,
    'T3 uniq source/sha');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM public.pcp_ingestion_attempts WHERE ingestion_id=ing)=2,
    'T3 two attempts');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T4 — content_metadata_conflict não muta nada
-- =============================================================================
DO $$
DECLARE ing_before jsonb; ing_after jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  PERFORM public.pcp_prepare(pg_temp.hex64('c'), 111, 5, current_date, now(),
    'T4a', public.pcp_hash_token('reservation:v1','tk'));
  SELECT to_jsonb(x) INTO ing_before FROM public.pcp_ingestions x
    WHERE sha256=pg_temp.hex64('c');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_prepare(%L, 999, 5, current_date, now(),
      'T4b', public.pcp_hash_token('reservation:v1','tk2'))$q$, pg_temp.hex64('c')),
    'content_metadata_conflict');
  SELECT to_jsonb(x) INTO ing_after FROM public.pcp_ingestions x
    WHERE sha256=pg_temp.hex64('c');
  PERFORM pg_temp.assert_true(ing_before = ing_after, 'T4 no mutation');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T5 — Replay do prepare rotaciona token/versão/deadline
-- =============================================================================
DO $$
DECLARE r1 jsonb; r2 jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r1 := public.pcp_prepare(pg_temp.hex64('d'), 10, 1, current_date, now(),
        'run-T5', public.pcp_hash_token('reservation:v1','tokA'));
  r2 := public.pcp_prepare(pg_temp.hex64('d'), 10, 1, current_date, now(),
        'run-T5', public.pcp_hash_token('reservation:v1','tokB'));
  PERFORM pg_temp.assert_true(r2->>'resolution' = 'replay', 'T5 replay');
  PERFORM pg_temp.assert_true(
    (r2->>'reservation_token_version')::int = 2, 'T5 version bumped');
  PERFORM pg_temp.assert_true(
    (r1->>'attempt_id') = (r2->>'attempt_id'), 'T5 same attempt');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T6 — internal_path exato
-- =============================================================================
DO $$
DECLARE r jsonb; p text; ts timestamptz := '2026-07-22T12:34:56Z';
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('e'), 10, 1, DATE '2026-07-22', ts,
       'T6', public.pcp_hash_token('reservation:v1','x'));
  p := r->>'internal_path';
  PERFORM pg_temp.assert_true(
    p ~ ('^pcp/2026-07-22/20260722T123456Z-' || repeat('e',12) || '-a0001\.xlsx$'),
    'T6 path exact: ' || p);
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T7 — commit_begin idempotente
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; c1 jsonb; c2 jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('f'), 10, 1, current_date, now(),
       'T7', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  c1 := public.pcp_commit_begin(att,'rt',1,'lt','holder-A',interval '10 min');
  c2 := public.pcp_commit_begin(att,'rt',1,'lt','holder-A',interval '10 min');
  PERFORM pg_temp.assert_true(c2->>'mode' = 'replay', 'T7 replay');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T8 — uploaded é persistido
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('1'), 10, 1, current_date, now(),
       'T8', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM pg_temp.assert_true(
    (SELECT state FROM public.pcp_ingestion_attempts WHERE id=att) = 'uploaded',
    'T8 uploaded persisted');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T9/T10/T11 — lease renew / takeover / fencing
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; rn jsonb; tk jsonb; old_exp timestamptz;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('2'), 10, 1, current_date, now(),
       'T9', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt1','holder-1',interval '10 min');
  SELECT processing_lease_expires_at INTO old_exp
    FROM public.pcp_ingestion_attempts WHERE id=att;
  rn := public.pcp_lease_renew(att,'lt1',1,'holder-1',interval '30 min');
  PERFORM pg_temp.assert_true(
    (rn->>'lease_expires_at')::timestamptz > old_exp, 'T9 renew extended');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_lease_takeover(%L::uuid,'lt2','holder-2',interval '10 min')$q$, att),
    'lease_not_expired');
  UPDATE public.pcp_ingestion_attempts
    SET processing_lease_expires_at = now() - interval '1 second' WHERE id=att;
  tk := public.pcp_lease_takeover(att,'lt2','holder-2',interval '10 min');
  PERFORM pg_temp.assert_true(
    (tk->>'lease_version')::int = 2, 'T10 version bumped');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_lease_renew(%L::uuid,'lt1',1,'holder-1',interval '5 min')$q$, att),
    'lease_superseded');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T12 — lote não é criado no prepare nem no commit_begin
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('3'), 10, 1, current_date, now(),
       'T12', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM public.import_batches WHERE pcp_attempt_id=att)=0,
    'T12 no batch after prepare');
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM public.import_batches WHERE pcp_attempt_id=att)=0,
    'T12 no batch after commit_begin');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T13 — open_batch idempotente; conflito de versão => idempotent_conflict
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; b1 uuid; b2 uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('4'), 10, 1, current_date, now(),
       'T13', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  b1 := public.pcp_open_import_batch_system(
          att,'lt',1,'h','connect-v1','f.xlsx', pg_temp.hex64('4'), 10);
  b2 := public.pcp_open_import_batch_system(
          att,'lt',1,'h','connect-v1','f.xlsx', pg_temp.hex64('4'), 10);
  PERFORM pg_temp.assert_true(b1 = b2, 'T13 same batch on replay');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_open_import_batch_system(%L::uuid,'lt',999,'h','x','x',%L,1)$q$,
           att, pg_temp.hex64('4')),
    'idempotent_conflict');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T14 — sucesso a partir de 'uploaded' rejeitado
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('5'), 10, 1, current_date, now(),
       'T14', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','succeeded',
      '{"imported":0,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
      NULL, NULL, NULL)$q$, att),
    'invalid_state');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T15 — fechamento do batch exige 1 linha; batch pré-fechado => erro
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; b uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('6'), 10, 1, current_date, now(),
       'T15', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  b := public.pcp_open_import_batch_system(
         att,'lt',1,'h','connect-v1','f',pg_temp.hex64('6'),10);
  UPDATE public.import_batches SET status='success', finished_at=now() WHERE id=b;
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','succeeded',
      '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
      NULL, NULL, NULL)$q$, att),
    'batch_update_row_count_mismatch');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T16 — rollback total: trigger local temporário injeta falha em cada
-- mutação terminal relevante e o estado da ingestão/atenção/batch volta
-- integralmente ao ponto anterior. (item 9 da r2)
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; b uuid;
        snap_att jsonb; snap_ing jsonb; snap_bat jsonb;
BEGIN
  SET LOCAL ROLE service_role;

  -- Cria função de trigger local que falha em UPDATE de import_batches.
  CREATE OR REPLACE FUNCTION pg_temp.fail_after_batch_update()
  RETURNS trigger LANGUAGE plpgsql AS $t$
  BEGIN
    RAISE EXCEPTION 'injected_failure';
  END $t$;

  r := public.pcp_prepare(pg_temp.hex64('7'), 10, 1, current_date, now(),
       'T16', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  b := public.pcp_open_import_batch_system(
         att,'lt',1,'h','connect-v1','f',pg_temp.hex64('7'),10);

  SELECT to_jsonb(x) INTO snap_att FROM public.pcp_ingestion_attempts x WHERE id=att;
  SELECT to_jsonb(x) INTO snap_ing FROM public.pcp_ingestions x WHERE id=(r->>'ingestion_id')::uuid;
  SELECT to_jsonb(x) INTO snap_bat FROM public.import_batches x WHERE id=b;

  -- Injeta trigger AFTER UPDATE em import_batches para explodir DURANTE finalize
  CREATE TRIGGER t16_inject AFTER UPDATE ON public.import_batches
    FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_after_batch_update();

  BEGIN
    PERFORM public.pcp_finalize(att,'lt',1,'h','succeeded',
      '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
      NULL, NULL, NULL);
    RAISE EXCEPTION 'ASSERT_FAIL: expected injected_failure';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'injected_failure' THEN RAISE; END IF;
  END;

  DROP TRIGGER t16_inject ON public.import_batches;

  PERFORM pg_temp.assert_true(
    (SELECT to_jsonb(x) FROM public.pcp_ingestion_attempts x WHERE id=att) = snap_att,
    'T16 attempt state preserved');
  PERFORM pg_temp.assert_true(
    (SELECT to_jsonb(x) FROM public.pcp_ingestions x
      WHERE id=(r->>'ingestion_id')::uuid) = snap_ing,
    'T16 ingestion state preserved');
  PERFORM pg_temp.assert_true(
    (SELECT to_jsonb(x) FROM public.import_batches x WHERE id=b) = snap_bat,
    'T16 batch state preserved');

  -- Segunda injeção: agora antes do UPDATE de pcp_ingestion_attempts
  CREATE OR REPLACE FUNCTION pg_temp.fail_att_update()
  RETURNS trigger LANGUAGE plpgsql AS $t$
  BEGIN RAISE EXCEPTION 'injected_failure_att'; END $t$;
  CREATE TRIGGER t16_inject2 BEFORE UPDATE ON public.pcp_ingestion_attempts
    FOR EACH ROW WHEN (NEW.state IN ('succeeded','failed_retryable','failed_terminal'))
    EXECUTE FUNCTION pg_temp.fail_att_update();
  BEGIN
    PERFORM public.pcp_finalize(att,'lt',1,'h','succeeded',
      '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
      NULL, NULL, NULL);
    RAISE EXCEPTION 'ASSERT_FAIL: expected injected_failure_att';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT IN ('injected_failure_att') THEN RAISE; END IF;
  END;
  DROP TRIGGER t16_inject2 ON public.pcp_ingestion_attempts;

  PERFORM pg_temp.assert_true(
    (SELECT to_jsonb(x) FROM public.pcp_ingestion_attempts x WHERE id=att) = snap_att,
    'T16b attempt state preserved after second injection');

  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T17/T18/T19 — digest inclui result+counters+integrity+error_code;
-- replay idêntico após expiração; divergência => idempotent_conflict
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; rep jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('8'), 10, 1, current_date, now(),
       'T17', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','connect-v1','f',pg_temp.hex64('8'),10);
  PERFORM public.pcp_finalize(att,'lt',1,'h','succeeded',
    '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
      "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
    NULL, NULL, NULL);

  UPDATE public.pcp_ingestion_attempts
    SET processing_lease_expires_at = now() - interval '1 hour' WHERE id=att;
  rep := public.pcp_finalize(att,'lt',1,'h','succeeded',
    '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
      "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
    NULL, NULL, NULL);
  PERFORM pg_temp.assert_true(rep->>'mode' = 'replay', 'T18 replay after expiry');

  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','succeeded',
      '{"imported":9,"duplicatesIgnored":1,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
      NULL, NULL, NULL)$q$, att),
    'idempotent_conflict');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt-other',1,'h','succeeded',
      '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
      NULL, NULL, NULL)$q$, att),
    'idempotent_conflict');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T20 — whitelist de counters
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('9'), 10, 1, current_date, now(),
       'T20', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','connect-v1','f',pg_temp.hex64('9'),10);
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','succeeded',
      '{"errorMessage":"nope"}'::jsonb, NULL, NULL, NULL)$q$, att),
    'counters_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T21/T22 — integrity_facts whitelist; payload rejeitado não persiste
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; before_facts jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('0'), 10, 1, current_date, now(),
       'T21', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','connect-v1','f',pg_temp.hex64('0'),10);
  SELECT integrity_facts INTO before_facts
    FROM public.pcp_ingestion_attempts WHERE id=att;
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','failed_terminal',
      '{"imported":0,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0}'::jsonb,
      'sha_mismatch', '{"leak":"pii"}'::jsonb, 'content_integrity_conflict')$q$, att),
    'integrity_facts_rejected');
  PERFORM pg_temp.assert_true(
    (SELECT integrity_facts FROM public.pcp_ingestion_attempts WHERE id=att)
      IS NOT DISTINCT FROM before_facts,
    'T22 rejected payload not persisted');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T23/T24 — tokens brutos não persistidos; hash não vale como bearer
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; h bytea;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('a'), 10, 1, current_date, now(),
       'T23', public.pcp_hash_token('reservation:v1','secret-raw'));
  att := (r->>'attempt_id')::uuid;
  h := (SELECT reservation_token_hash FROM public.pcp_ingestion_attempts WHERE id=att);
  PERFORM pg_temp.assert_true(
    position(convert_to('secret-raw','UTF8') in h) = 0,
    'T23 raw token not embedded');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_commit_begin(%L::uuid, %L, 1,'lt','h',interval '10 min')$q$,
           att, encode(h,'hex')),
    'reservation_token_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T25 — ACL: authenticated/anon sem EXECUTE; ausência de privilégios de
-- escrita sobre import_batches (item 8 da r2).
-- =============================================================================
DO $$ BEGIN
  PERFORM pg_temp.assert_true(
    NOT has_function_privilege('authenticated',
      'public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea)',
      'EXECUTE'), 'T25 authenticated no EXECUTE prepare');
  PERFORM pg_temp.assert_true(
    NOT has_function_privilege('anon',
      'public.pcp_finalize(uuid,text,integer,text,text,jsonb,text,jsonb,public.pcp_error_code)',
      'EXECUTE'), 'T25 anon no EXECUTE finalize');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.pcp_ingestions','SELECT'),
    'T25 no SELECT on ingestions');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.pcp_ingestion_attempts','SELECT'),
    'T25 no SELECT on attempts');
  -- import_batches: SELECT permitido (via policy), demais NEGADOS
  PERFORM pg_temp.assert_true(
    has_table_privilege('authenticated','public.import_batches','SELECT'),
    'T25 SELECT allowed on import_batches');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.import_batches','INSERT'),
    'T25 no INSERT on import_batches');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.import_batches','UPDATE'),
    'T25 no UPDATE');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.import_batches','DELETE'),
    'T25 no DELETE');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.import_batches','TRUNCATE'),
    'T25 no TRUNCATE');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.import_batches','REFERENCES'),
    'T25 no REFERENCES');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.import_batches','TRIGGER'),
    'T25 no TRIGGER');
  -- anon totalmente revogado
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('anon','public.import_batches','SELECT'),
    'T25 anon no SELECT');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('anon','public.import_batches','INSERT'),
    'T25 anon no INSERT');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('anon','public.import_batches','UPDATE'),
    'T25 anon no UPDATE');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('anon','public.import_batches','DELETE'),
    'T25 anon no DELETE');
END $$;

-- =============================================================================
-- T26 — trigger DEFERRABLE de current_attempt_id validado com
-- SET CONSTRAINTS ... IMMEDIATE dentro da mesma asserção (item 9).
-- =============================================================================
DO $$
DECLARE r1 jsonb; r2 jsonb; ing2 uuid; att1 uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r1 := public.pcp_prepare(pg_temp.hex64('1'), 10, 1, current_date, now(),
        'T26a', public.pcp_hash_token('reservation:v1','x'));
  r2 := public.pcp_prepare(pg_temp.hex64('2'), 10, 1, current_date, now(),
        'T26b', public.pcp_hash_token('reservation:v1','x'));
  att1 := (r1->>'attempt_id')::uuid;
  SELECT id INTO ing2 FROM public.pcp_ingestions WHERE sha256=pg_temp.hex64('2');

  BEGIN
    BEGIN
      UPDATE public.pcp_ingestions SET current_attempt_id=att1 WHERE id=ing2;
      SET CONSTRAINTS pcp_ingestions_current_attempt_chk IMMEDIATE;
      RAISE EXCEPTION 'ASSERT_FAIL: expected current_attempt_ingestion_mismatch';
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM <> 'current_attempt_ingestion_mismatch' THEN RAISE; END IF;
    END;
  END;
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T27 — CHECK actor_shape para system
-- =============================================================================
DO $$
DECLARE ds uuid;
BEGIN
  SET LOCAL ROLE service_role;
  SELECT id INTO ds FROM public.data_sources WHERE code='connect' AND active=true;
  PERFORM pg_temp.assert_raises(
    format($q$INSERT INTO public.import_batches
      (data_source_id, status, actor_kind, imported_by, origin, pcp_attempt_id)
      VALUES (%L, 'running', 'system', NULL, 'wrong-origin', NULL)$q$, ds),
    'new row for relation "import_batches" violates check constraint "import_batches_actor_shape_chk"');
END $$;

-- =============================================================================
-- T28 — regressão real do fluxo manual Connect via RPCs legadas
--       (item 9 da r2): abre e fecha um batch como usuário humano,
--       comprova imported_by NOT NULL, actor_kind='user', origin NULL.
-- Requer que pg_temp.fixture_user() aponte para um usuário existente em
-- auth.users, com permissão 'import' concedida no banco local.
-- =============================================================================
DO $$
DECLARE uid uuid := pg_temp.fixture_user(); batch uuid;
BEGIN
  -- Impersona o usuário fixture para que auth.uid() = uid
  EXECUTE format('SET LOCAL request.jwt.claims TO %L',
    jsonb_build_object('sub', uid::text, 'role', 'authenticated')::text);
  SET LOCAL ROLE authenticated;
  batch := public.fn_open_import_batch(
    'connect', 'legacy-v1', 't28.xlsx', repeat('9', 64), 3);
  PERFORM pg_temp.assert_true(
    (SELECT imported_by FROM public.import_batches WHERE id=batch) = uid,
    'T28 imported_by = uid');
  PERFORM pg_temp.assert_true(
    (SELECT actor_kind FROM public.import_batches WHERE id=batch) = 'user',
    'T28 actor_kind=user');
  PERFORM pg_temp.assert_true(
    (SELECT origin FROM public.import_batches WHERE id=batch) IS NULL,
    'T28 origin NULL');
  PERFORM public.fn_close_import_batch_success(batch,
    '{"totalRows":3,"imported":3,"duplicatesIgnored":0,
      "invalidCodDiscarded":0,"invalidRowsDiscarded":0,
      "techniciansCreated":0,"warnings":[],"durationMs":10}'::jsonb);
  PERFORM pg_temp.assert_true(
    (SELECT status FROM public.import_batches WHERE id=batch) = 'success',
    'T28 fn_close success');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T29 — rollback REAL do pacote: aplica bloco de ROLLBACK e verifica
-- ausência de objetos + restauração de import_batches. (item 9 da r2)
-- =============================================================================
DO $$
BEGIN
  SET LOCAL ROLE postgres;
  -- Executa o rollback documental do F1-migration-draft-r2.sql
  ALTER TABLE public.pcp_ingestions DROP CONSTRAINT pcp_ingestions_succeeded_attempt_fk;
  ALTER TABLE public.pcp_ingestions DROP CONSTRAINT pcp_ingestions_current_attempt_fk;
  DROP FUNCTION public.pcp_finalize(uuid,text,integer,text,text,jsonb,text,jsonb,public.pcp_error_code);
  DROP FUNCTION public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer);
  DROP FUNCTION public.pcp_lease_takeover(uuid,text,text,interval);
  DROP FUNCTION public.pcp_lease_renew(uuid,text,integer,text,interval);
  DROP FUNCTION public.pcp_commit_begin(uuid,text,integer,text,text,interval);
  DROP FUNCTION public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea);
  DROP FUNCTION public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb,text);
  DROP FUNCTION public.pcp_normalize_integrity_facts(jsonb);
  DROP FUNCTION public.pcp_normalize_counters(jsonb, text);
  DROP TRIGGER pcp_batch_attempt_mirror_chk ON public.import_batches;
  DROP FUNCTION public.pcp_check_batch_attempt_mirror();
  DROP TRIGGER pcp_attempt_batch_mirror_chk ON public.pcp_ingestion_attempts;
  DROP FUNCTION public.pcp_check_attempt_batch_mirror();
  DROP INDEX public.import_batches_pcp_attempt_uk;
  DROP POLICY import_batches_select_own_or_mgmt ON public.import_batches;
  CREATE POLICY import_batches_select_own_or_mgmt ON public.import_batches
    FOR SELECT TO authenticated
    USING (public.is_management(auth.uid()) OR imported_by = auth.uid());
  ALTER TABLE public.import_batches DROP CONSTRAINT import_batches_actor_shape_chk;
  ALTER TABLE public.import_batches
    DROP COLUMN pcp_attempt_id, DROP COLUMN origin, DROP COLUMN actor_kind;
  ALTER TABLE public.import_batches ALTER COLUMN imported_by SET NOT NULL;
  DROP TRIGGER pcp_ingestions_current_attempt_chk ON public.pcp_ingestions;
  DROP FUNCTION public.pcp_ingestions_check_current_attempt();
  DROP TABLE public.pcp_ingestion_attempts;
  DROP TABLE public.pcp_ingestions;
  DROP FUNCTION public.pcp_error_message_for(text, public.pcp_error_code);
  DROP FUNCTION public.pcp_norm_extracted_at(timestamptz);
  DROP FUNCTION public.pcp_bytea_eq_ct(bytea,bytea);
  DROP FUNCTION public.pcp_hash_token(text,text);
  DROP TYPE public.pcp_error_code;
  DROP TYPE public.pcp_integrity_cause;
  DROP TYPE public.pcp_attempt_state;
  DROP TYPE public.pcp_ingestion_status;

  -- Verificações
  PERFORM pg_temp.assert_true(
    to_regclass('public.pcp_ingestions') IS NULL, 'T29 pcp_ingestions removed');
  PERFORM pg_temp.assert_true(
    to_regclass('public.pcp_ingestion_attempts') IS NULL, 'T29 attempts removed');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM pg_type WHERE typname IN
      ('pcp_ingestion_status','pcp_attempt_state','pcp_integrity_cause',
       'pcp_error_code')) = 0,
    'T29 enums removed');
  PERFORM pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM information_schema.columns
      WHERE table_schema='public' AND table_name='import_batches'
        AND column_name IN ('actor_kind','origin','pcp_attempt_id')),
    'T29 import_batches cleaned');
  PERFORM pg_temp.assert_true(
    (SELECT is_nullable FROM information_schema.columns
      WHERE table_schema='public' AND table_name='import_batches'
        AND column_name='imported_by') = 'NO',
    'T29 imported_by NOT NULL restored');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- ---- NOVOS TESTES DA r2 ----
-- =============================================================================

-- T30 — duplicate após succeeded (mesmo run_id)
DO $$
DECLARE r1 jsonb; r2 jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r1 := public.pcp_prepare(pg_temp.hex64('3'), 10, 1, current_date, now(),
        'T30', public.pcp_hash_token('reservation:v1','rt'));
  att := (r1->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('3'),10);
  PERFORM public.pcp_finalize(att,'lt',1,'h','succeeded',
    '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
      "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
    NULL, NULL, NULL);

  r2 := public.pcp_prepare(pg_temp.hex64('3'), 10, 1, current_date, now(),
        'T30', public.pcp_hash_token('reservation:v1','rt-new'));
  PERFORM pg_temp.assert_true(r2->>'resolution' = 'duplicate',
    'T30 same run_id duplicate');
  PERFORM pg_temp.assert_true(
    (r2->>'succeeded_attempt_id') = att::text, 'T30 succeeded_attempt_id ok');

  ROLLBACK; BEGIN; END;
END $$;

-- T31 — duplicate após succeeded (run_id diferente); sem mutação
DO $$
DECLARE r1 jsonb; r2 jsonb; att uuid; snap jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r1 := public.pcp_prepare(pg_temp.hex64('4'), 10, 1, current_date, now(),
        'T31a', public.pcp_hash_token('reservation:v1','rt'));
  att := (r1->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('4'),10);
  PERFORM public.pcp_finalize(att,'lt',1,'h','succeeded',
    '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
      "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
    NULL, NULL, NULL);
  SELECT to_jsonb(x) INTO snap FROM public.pcp_ingestions x
    WHERE id=(r1->>'ingestion_id')::uuid;

  r2 := public.pcp_prepare(pg_temp.hex64('4'), 10, 1, current_date, now(),
        'T31-DIFFERENT', public.pcp_hash_token('reservation:v1','rt-new'));
  PERFORM pg_temp.assert_true(r2->>'resolution' = 'duplicate',
    'T31 diff run_id duplicate');
  PERFORM pg_temp.assert_true(
    (SELECT to_jsonb(x) FROM public.pcp_ingestions x
       WHERE id=(r1->>'ingestion_id')::uuid) = snap,
    'T31 no mutation');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM public.pcp_ingestion_attempts
       WHERE ingestion_id=(r1->>'ingestion_id')::uuid) = 1,
    'T31 no new attempt created');
  ROLLBACK; BEGIN; END;
END $$;

-- T32 — holder divergente em commit_begin replay
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('5'), 10, 1, current_date, now(),
       'T32', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','holder-A',interval '10 min');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_commit_begin(%L::uuid,'rt',1,'lt','holder-B',interval '10 min')$q$, att),
    'idempotent_conflict');
  ROLLBACK; BEGIN; END;
END $$;

-- T33 — holder divergente em open_batch
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('6'), 10, 1, current_date, now(),
       'T33', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','holder-A',interval '10 min');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_open_import_batch_system(
      %L::uuid,'lt',1,'holder-B','v','f',%L,10)$q$, att, pg_temp.hex64('6')),
    'lease_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- T34 — holder divergente em finalize
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('7'), 10, 1, current_date, now(),
       'T34', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','holder-A',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'holder-A','v','f',pg_temp.hex64('7'),10);
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'holder-B','succeeded',
      '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb,
      NULL, NULL, NULL)$q$, att),
    'lease_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- T35 — replay open_batch com cada metadado divergente
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('8'), 10, 1, current_date, now(),
       'T35', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('8'),10);
  -- layout diff
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_open_import_batch_system(
      %L::uuid,'lt',1,'h','v2','f',%L,10)$q$, att, pg_temp.hex64('8')),
    'idempotent_conflict');
  -- file_name diff
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_open_import_batch_system(
      %L::uuid,'lt',1,'h','v','f2',%L,10)$q$, att, pg_temp.hex64('8')),
    'idempotent_conflict');
  -- file_hash diff
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_open_import_batch_system(
      %L::uuid,'lt',1,'h','v','f',%L,10)$q$, att, pg_temp.hex64('a')),
    'idempotent_conflict');
  -- total_rows diff
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_open_import_batch_system(
      %L::uuid,'lt',1,'h','v','f',%L,11)$q$, att, pg_temp.hex64('8')),
    'idempotent_conflict');
  ROLLBACK; BEGIN; END;
END $$;

-- T36 — first open com _file_hash <> ingestion.sha256
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('9'), 10, 1, current_date, now(),
       'T36', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_open_import_batch_system(
      %L::uuid,'lt',1,'h','v','f',%L,10)$q$, att, pg_temp.hex64('e')),
    'open_batch_content_mismatch');
  ROLLBACK; BEGIN; END;
END $$;

-- T37 — first open com _total_rows <> ingestion.row_count
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('0'), 10, 7, current_date, now(),
       'T37', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_open_import_batch_system(
      %L::uuid,'lt',1,'h','v','f',%L,8)$q$, att, pg_temp.hex64('0')),
    'open_batch_content_mismatch');
  ROLLBACK; BEGIN; END;
END $$;

-- T38 — sucesso com totalRows != ingestion.row_count => counters_invalid
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('1'), 10, 10, current_date, now(),
       'T38', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('1'),10);
  -- Força incoerência: import_batches.total_rows=10, mas mandamos 9
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','succeeded',
      '{"imported":9,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":9}'::jsonb,
      NULL, NULL, NULL)$q$, att),
    'counters_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- T39 — counters incompletos para succeeded
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('2'), 10, 10, current_date, now(),
       'T39', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('2'),10);
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','succeeded',
      '{"imported":10,"totalRows":10}'::jsonb, NULL, NULL, NULL)$q$, att),
    'counters_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- T40 — error_code não autorizado
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('3'), 10, 1, current_date, now(),
       'T40', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('3'),10);
  -- Sucesso com error_code => not allowed
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','succeeded',
      '{"imported":1,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":1}'::jsonb,
      NULL, NULL, 'transient_worker_error')$q$, att),
    'error_code_not_allowed');
  -- failed_retryable com code terminal => not allowed
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','failed_retryable',
      '{}'::jsonb, NULL, NULL, 'content_integrity_conflict')$q$, att),
    'error_code_not_allowed');
  ROLLBACK; BEGIN; END;
END $$;

-- T41 — assinatura NÃO aceita _error_message livre
DO $$ BEGIN
  PERFORM pg_temp.assert_true(
    NOT EXISTS (
      SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
       WHERE n.nspname='public' AND p.proname='pcp_finalize'
         AND pg_get_function_identity_arguments(p.oid)
           ILIKE '%_error_message%text%'
    ),
    'T41 pcp_finalize does not accept _error_message text');
END $$;

-- T42 — divergência espelho attempt.import_batch_id ↔ batch.pcp_attempt_id
DO $$
DECLARE r jsonb; att uuid; b uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('4'), 10, 1, current_date, now(),
       'T42', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  b := public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('4'),10);
  BEGIN
    BEGIN
      UPDATE public.pcp_ingestion_attempts SET import_batch_id=NULL WHERE id=att;
      SET CONSTRAINTS pcp_attempt_batch_mirror_chk IMMEDIATE;
      RAISE EXCEPTION 'ASSERT_FAIL: expected mirror mismatch';
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM NOT IN ('attempt_batch_mirror_mismatch',
                         'batch_attempt_mirror_mismatch') THEN
        RAISE;
      END IF;
    END;
  END;
  ROLLBACK; BEGIN; END;
END $$;

-- T43 — token_may_remain_valid_until = last_upload_token_issued_at + 2 horas
DO $$
DECLARE r jsonb; row_ record;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('5'), 10, 1, current_date, now(),
       'T43', public.pcp_hash_token('reservation:v1','rt'));
  SELECT last_upload_token_issued_at, token_may_remain_valid_until
    INTO row_ FROM public.pcp_ingestion_attempts WHERE id=(r->>'attempt_id')::uuid;
  PERFORM pg_temp.assert_true(
    row_.token_may_remain_valid_until - row_.last_upload_token_issued_at
      = interval '2 hours',
    'T43 ttl exactly 2 hours');
  ROLLBACK; BEGIN; END;
END $$;

-- T44 — integridade requer failed_terminal
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('6'), 10, 1, current_date, now(),
       'T44', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('6'),10);
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','failed_retryable',
      '{}'::jsonb, 'sha_mismatch',
      '{"sha_expected_present":true}'::jsonb,
      'transient_worker_error')$q$, att),
    'integrity_requires_terminal');
  ROLLBACK; BEGIN; END;
END $$;
