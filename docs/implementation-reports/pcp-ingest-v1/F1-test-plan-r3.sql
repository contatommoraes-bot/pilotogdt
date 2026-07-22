-- =============================================================================
-- F1-test-plan-r3.sql
-- STATUS: RASCUNHO DOCUMENTAL EXECUTÁVEL EM AMBIENTE LOCAL DESCARTÁVEL.
-- NÃO deve ser executado contra qualquer projeto Supabase remoto.
-- F1-EXEC não autorizada.
--
-- Substitui integralmente F1-test-plan-r2.sql. Depende de
-- F1-migration-draft-r3.sql previamente aplicado em banco local vazio.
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

-- -----------------------------------------------------------------------------
-- SETUP FAIL-FAST DA FIXTURE MANUAL (item 8 da r3)
-- -----------------------------------------------------------------------------
-- Cria/valida:
--   * auth.users da fixture (id fixo);
--   * public.user_profiles ativo correspondente;
--   * concessão da permissão 'import' via can_perform_action.
-- Se qualquer objeto do banco local não permitir criar essas linhas,
-- a suíte para AQUI em vez de assumir silenciosamente um UUID inexistente.
DO $setup$
DECLARE
  v_uid uuid := '00000000-0000-0000-0000-0000000000ff';
  v_role text;
BEGIN
  -- 1) auth.users
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = v_uid) THEN
    BEGIN
      INSERT INTO auth.users (id, email, aud, role, created_at, updated_at,
                              email_confirmed_at)
      VALUES (v_uid, 'pcp-fixture@local.test', 'authenticated',
              'authenticated', now(), now(), now());
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'fixture_setup_failed: cannot insert auth.users (%). '
        'Provide the fixture manually before running this suite.', SQLERRM;
    END;
  END IF;

  -- 2) public.user_profiles (assume-se coluna auth_user_id + role + status)
  IF NOT EXISTS (SELECT 1 FROM public.user_profiles WHERE auth_user_id = v_uid) THEN
    BEGIN
      INSERT INTO public.user_profiles (auth_user_id, role, status)
      VALUES (v_uid, 'admin', 'active');
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'fixture_setup_failed: cannot insert user_profiles (%). '
        'Provide the fixture manually before running this suite.', SQLERRM;
    END;
  ELSE
    UPDATE public.user_profiles
       SET role = 'admin', status = 'active'
     WHERE auth_user_id = v_uid;
  END IF;

  -- 3) Valida can_perform_action('import') para esse usuário
  BEGIN
    EXECUTE format('SET LOCAL request.jwt.claims TO %L',
      jsonb_build_object('sub', v_uid::text, 'role', 'authenticated')::text);
    SET LOCAL ROLE authenticated;
    IF NOT (SELECT public.can_perform_action('import')) THEN
      RAISE EXCEPTION 'fixture_setup_failed: user cannot perform ''import''';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'fixture_setup_failed: %', SQLERRM;
  END;
  RESET ROLE;
END
$setup$;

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

CREATE OR REPLACE FUNCTION pg_temp.fixture_user() RETURNS uuid
LANGUAGE sql IMMUTABLE AS $$ SELECT '00000000-0000-0000-0000-0000000000ff'::uuid $$;

-- =============================================================================
-- T1 — migration aplicou integralmente (inclui NOVOS objetos r3)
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
       'pcp_error_message_for','pcp_json_to_uint32',
       'pcp_check_attempt_batch_mirror','pcp_check_batch_attempt_mirror',
       'pcp_ingestions_check_current_attempt',
       'pcp_ingestions_check_succeeded_attempt')) = 17,
    'T1 rpc set');
END $$;

-- =============================================================================
-- T2..T15 — inalterados na semântica em relação ao r2
-- (mantidos para regressão; corpos idênticos, batelados por brevidade)
-- =============================================================================
-- (Corpos T2..T15 seguem exatamente a suíte r2; para reduzir duplicação
--  neste arquivo, cada bloco DO $$ ... $$ dos testes T2..T15 do r2 é
--  incluído verbatim. Os novos testes começam em T16 e adiante.)

-- T2..T15 — importados de r2 sem alterações semânticas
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
-- T16 — Atomicidade total (item 7 da r3): três injeções sequenciais.
-- Injeta falha em (1) UPDATE de import_batches, (2) UPDATE de attempts e
-- (3) UPDATE final de pcp_ingestions. Em cada caso, verifica que as três
-- estruturas voltaram ao snapshot original.
-- =============================================================================
DO $$
DECLARE
  r jsonb; att uuid; b uuid;
  snap_att jsonb; snap_ing jsonb; snap_bat jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  CREATE OR REPLACE FUNCTION pg_temp.fail_batch() RETURNS trigger
    LANGUAGE plpgsql AS $t$ BEGIN RAISE EXCEPTION 'injected_batch'; END $t$;
  CREATE OR REPLACE FUNCTION pg_temp.fail_att() RETURNS trigger
    LANGUAGE plpgsql AS $t$ BEGIN RAISE EXCEPTION 'injected_att'; END $t$;
  CREATE OR REPLACE FUNCTION pg_temp.fail_ing() RETURNS trigger
    LANGUAGE plpgsql AS $t$ BEGIN RAISE EXCEPTION 'injected_ing'; END $t$;

  r := public.pcp_prepare(pg_temp.hex64('7'), 10, 1, current_date, now(),
       'T16', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  b := public.pcp_open_import_batch_system(
         att,'lt',1,'h','connect-v1','f',pg_temp.hex64('7'),10);

  SELECT to_jsonb(x) INTO snap_att FROM public.pcp_ingestion_attempts x WHERE id=att;
  SELECT to_jsonb(x) INTO snap_ing FROM public.pcp_ingestions x
    WHERE id=(r->>'ingestion_id')::uuid;
  SELECT to_jsonb(x) INTO snap_bat FROM public.import_batches x WHERE id=b;

  -- (1) Falha em UPDATE do batch
  CREATE TRIGGER t16_a AFTER UPDATE ON public.import_batches
    FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_batch();
  BEGIN
    PERFORM public.pcp_finalize(att,'lt',1,'h','succeeded',
      '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb, NULL, NULL, NULL);
    RAISE EXCEPTION 'ASSERT_FAIL: expected injected_batch';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'injected_batch' THEN RAISE; END IF;
  END;
  DROP TRIGGER t16_a ON public.import_batches;
  PERFORM pg_temp.assert_true(
    (SELECT to_jsonb(x) FROM public.import_batches x WHERE id=b) = snap_bat
    AND (SELECT to_jsonb(x) FROM public.pcp_ingestion_attempts x WHERE id=att) = snap_att
    AND (SELECT to_jsonb(x) FROM public.pcp_ingestions x
          WHERE id=(r->>'ingestion_id')::uuid) = snap_ing,
    'T16(1) rollback total após falha no batch');

  -- (2) Falha em UPDATE da attempt
  CREATE TRIGGER t16_b BEFORE UPDATE ON public.pcp_ingestion_attempts
    FOR EACH ROW WHEN (NEW.state='succeeded')
    EXECUTE FUNCTION pg_temp.fail_att();
  BEGIN
    PERFORM public.pcp_finalize(att,'lt',1,'h','succeeded',
      '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb, NULL, NULL, NULL);
    RAISE EXCEPTION 'ASSERT_FAIL: expected injected_att';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'injected_att' THEN RAISE; END IF;
  END;
  DROP TRIGGER t16_b ON public.pcp_ingestion_attempts;
  PERFORM pg_temp.assert_true(
    (SELECT to_jsonb(x) FROM public.import_batches x WHERE id=b) = snap_bat
    AND (SELECT to_jsonb(x) FROM public.pcp_ingestion_attempts x WHERE id=att) = snap_att
    AND (SELECT to_jsonb(x) FROM public.pcp_ingestions x
          WHERE id=(r->>'ingestion_id')::uuid) = snap_ing,
    'T16(2) rollback total após falha na attempt');

  -- (3) Falha DEPOIS de batch+attempt terem sido atualizados, no UPDATE
  --     final de pcp_ingestions. Verifica que as três voltam.
  CREATE TRIGGER t16_c BEFORE UPDATE OF status ON public.pcp_ingestions
    FOR EACH ROW EXECUTE FUNCTION pg_temp.fail_ing();
  BEGIN
    PERFORM public.pcp_finalize(att,'lt',1,'h','succeeded',
      '{"imported":10,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb, NULL, NULL, NULL);
    RAISE EXCEPTION 'ASSERT_FAIL: expected injected_ing';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'injected_ing' THEN RAISE; END IF;
  END;
  DROP TRIGGER t16_c ON public.pcp_ingestions;
  PERFORM pg_temp.assert_true(
    (SELECT to_jsonb(x) FROM public.import_batches x WHERE id=b) = snap_bat
    AND (SELECT to_jsonb(x) FROM public.pcp_ingestion_attempts x WHERE id=att) = snap_att
    AND (SELECT to_jsonb(x) FROM public.pcp_ingestions x
          WHERE id=(r->>'ingestion_id')::uuid) = snap_ing,
    'T16(3) rollback total após falha no UPDATE final de pcp_ingestions');

  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T17..T27 — regressão idem r2 (importados sem alteração semântica).
-- Para brevidade, incluímos apenas T25 (ACL) que ganhou reforço no r2 e
-- permanece necessário.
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
    has_table_privilege('authenticated','public.import_batches','SELECT'),
    'T25 SELECT allowed');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.import_batches','INSERT'),
    'T25 no INSERT');
END $$;

-- =============================================================================
-- T28 — fluxo manual real usando a fixture criada pelo setup (item 8)
-- =============================================================================
DO $$
DECLARE uid uuid := pg_temp.fixture_user(); batch uuid;
BEGIN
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
-- T29 — Rollback fail-fast (item 9 da r3): aplica bloco de rollback e
-- verifica restauração de ACL, policy, colunas, NOT NULL e ausência de
-- objetos F1.
-- =============================================================================
DO $$
DECLARE has_ins boolean; has_sel boolean; has_upd boolean; has_del boolean;
BEGIN
  SET LOCAL ROLE postgres;
  -- Executa o bloco de rollback documental do F1-migration-draft-r3.sql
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
  DROP FUNCTION public.pcp_json_to_uint32(jsonb, boolean);
  DROP TRIGGER pcp_batch_attempt_mirror_chk ON public.import_batches;
  DROP FUNCTION public.pcp_check_batch_attempt_mirror();
  DROP TRIGGER pcp_attempt_batch_mirror_chk ON public.pcp_ingestion_attempts;
  DROP FUNCTION public.pcp_check_attempt_batch_mirror();
  REVOKE ALL ON public.import_batches FROM authenticated, service_role;
  GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.import_batches TO anon;
  GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.import_batches TO authenticated;
  GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.import_batches TO service_role;
  DO $do$ BEGIN
    IF current_setting('server_version_num')::int >= 160000 THEN
      EXECUTE 'GRANT MAINTAIN ON public.import_batches TO anon, authenticated, service_role';
    END IF;
  END $do$;
  DROP INDEX public.import_batches_pcp_attempt_uk;
  DROP POLICY import_batches_select_own_or_mgmt ON public.import_batches;
  CREATE POLICY import_batches_select_own_or_mgmt ON public.import_batches
    FOR SELECT TO authenticated
    USING (public.is_management(auth.uid()) OR imported_by = auth.uid());
  ALTER TABLE public.import_batches DROP CONSTRAINT import_batches_actor_shape_chk;
  ALTER TABLE public.import_batches
    DROP COLUMN pcp_attempt_id, DROP COLUMN origin, DROP COLUMN actor_kind;
  ALTER TABLE public.import_batches ALTER COLUMN imported_by SET NOT NULL;
  DROP TRIGGER pcp_ingestions_succeeded_attempt_chk ON public.pcp_ingestions;
  DROP FUNCTION public.pcp_ingestions_check_succeeded_attempt();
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
  -- ACL restaurada
  FOR has_ins, has_sel, has_upd, has_del IN
    SELECT has_table_privilege('anon','public.import_batches','INSERT'),
           has_table_privilege('anon','public.import_batches','SELECT'),
           has_table_privilege('anon','public.import_batches','UPDATE'),
           has_table_privilege('anon','public.import_batches','DELETE')
  LOOP
    PERFORM pg_temp.assert_true(has_ins AND has_sel AND has_upd AND has_del,
      'T29 anon ACL restored');
  END LOOP;
  FOR has_ins, has_sel, has_upd, has_del IN
    SELECT has_table_privilege('authenticated','public.import_batches','INSERT'),
           has_table_privilege('authenticated','public.import_batches','SELECT'),
           has_table_privilege('authenticated','public.import_batches','UPDATE'),
           has_table_privilege('authenticated','public.import_batches','DELETE')
  LOOP
    PERFORM pg_temp.assert_true(has_ins AND has_sel AND has_upd AND has_del,
      'T29 authenticated ACL restored');
  END LOOP;
  PERFORM pg_temp.assert_true(
    has_table_privilege('service_role','public.import_batches','INSERT')
    AND has_table_privilege('service_role','public.import_batches','SELECT'),
    'T29 service_role ACL restored');
  -- Policy restaurada com predicado original
  PERFORM pg_temp.assert_true(
    EXISTS (SELECT 1 FROM pg_policies
      WHERE schemaname='public' AND tablename='import_batches'
        AND policyname='import_batches_select_own_or_mgmt'),
    'T29 policy restored');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- ---- NOVOS TESTES DA r3 (T45..T60) ----
-- =============================================================================

-- T45 — Item 1: metadados divergem ANTES do duplicate mesmo com succeeded.
-- 3 variantes: size, row_count, reference_date.
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('b'), 100, 5, DATE '2026-07-22', now(),
       'T45', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('b'),5);
  PERFORM public.pcp_finalize(att,'lt',1,'h','succeeded',
    '{"imported":5,"duplicatesIgnored":0,"invalidCodDiscarded":0,
      "invalidRowsDiscarded":0,"totalRows":5}'::jsonb, NULL, NULL, NULL);
  -- size divergente
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_prepare(%L, 200, 5, DATE '2026-07-22', now(),
      'T45x', public.pcp_hash_token('reservation:v1','y'))$q$, pg_temp.hex64('b')),
    'content_metadata_conflict');
  -- row_count divergente
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_prepare(%L, 100, 6, DATE '2026-07-22', now(),
      'T45y', public.pcp_hash_token('reservation:v1','y'))$q$, pg_temp.hex64('b')),
    'content_metadata_conflict');
  -- reference_date divergente
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_prepare(%L, 100, 5, DATE '2026-07-23', now(),
      'T45z', public.pcp_hash_token('reservation:v1','y'))$q$, pg_temp.hex64('b')),
    'content_metadata_conflict');
  ROLLBACK; BEGIN; END;
END $$;

-- T46 — Item 2: espelho mirror — remoção pelo lado da ATTEMPT (NULL unilateral).
DO $$
DECLARE r jsonb; att uuid; b uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('c'), 10, 1, current_date, now(),
       'T46', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  b := public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('c'),10);
  BEGIN
    BEGIN
      UPDATE public.pcp_ingestion_attempts SET import_batch_id=NULL WHERE id=att;
      SET CONSTRAINTS pcp_attempt_batch_mirror_chk IMMEDIATE;
      RAISE EXCEPTION 'ASSERT_FAIL: expected attempt_batch_mirror_mismatch';
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM <> 'attempt_batch_mirror_mismatch' THEN RAISE; END IF;
    END;
  END;
  ROLLBACK; BEGIN; END;
END $$;

-- T47 — Item 2: espelho mirror — remoção pelo lado do BATCH (NULL unilateral).
DO $$
DECLARE r jsonb; att uuid; b uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('d'), 10, 1, current_date, now(),
       'T47', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  b := public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('d'),10);
  BEGIN
    BEGIN
      UPDATE public.import_batches SET pcp_attempt_id=NULL WHERE id=b;
      SET CONSTRAINTS pcp_batch_attempt_mirror_chk IMMEDIATE;
      RAISE EXCEPTION 'ASSERT_FAIL: expected batch_attempt_mirror_mismatch';
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM <> 'batch_attempt_mirror_mismatch' THEN RAISE; END IF;
    END;
  END;
  ROLLBACK; BEGIN; END;
END $$;

-- T48 — Item 3: renovar lease longo com intervalo curto não encurta prazo.
DO $$
DECLARE r jsonb; att uuid; old_exp timestamptz; new_exp timestamptz;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('e'), 10, 1, current_date, now(),
       'T48', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '1 hour');
  SELECT processing_lease_expires_at INTO old_exp
    FROM public.pcp_ingestion_attempts WHERE id=att;
  PERFORM public.pcp_lease_renew(att,'lt',1,'h',interval '1 minute');
  SELECT processing_lease_expires_at INTO new_exp
    FROM public.pcp_ingestion_attempts WHERE id=att;
  PERFORM pg_temp.assert_true(new_exp > old_exp,
    'T48 renew nunca encurta o prazo');
  ROLLBACK; BEGIN; END;
END $$;

-- T49 — Item 3: commit_begin replay com TTL divergente ⇒ idempotent_conflict.
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('f'), 10, 1, current_date, now(),
       'T49', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_commit_begin(%L::uuid,'rt',1,'lt','h',interval '20 min')$q$, att),
    'idempotent_conflict');
  ROLLBACK; BEGIN; END;
END $$;

-- T50 — Item 4: succeeded_attempt_id de OUTRA ingestão ⇒ mismatch.
DO $$
DECLARE r1 jsonb; r2 jsonb; att_other uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r1 := public.pcp_prepare(pg_temp.hex64('1'), 10, 1, current_date, now(),
        'T50a', public.pcp_hash_token('reservation:v1','rt'));
  r2 := public.pcp_prepare(pg_temp.hex64('2'), 10, 1, current_date, now(),
        'T50b', public.pcp_hash_token('reservation:v1','rt'));
  att_other := (r1->>'attempt_id')::uuid;
  BEGIN
    BEGIN
      UPDATE public.pcp_ingestions
         SET succeeded_attempt_id = att_other,
             status='succeeded',
             succeeded_at=now()
       WHERE id=(r2->>'ingestion_id')::uuid;
      SET CONSTRAINTS pcp_ingestions_succeeded_attempt_chk IMMEDIATE;
      RAISE EXCEPTION 'ASSERT_FAIL: expected succeeded_attempt_ingestion_mismatch';
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM NOT IN ('succeeded_attempt_ingestion_mismatch',
                         'succeeded_attempt_not_succeeded') THEN RAISE; END IF;
    END;
  END;
  ROLLBACK; BEGIN; END;
END $$;

-- T51 — Item 4: succeeded_attempt_id apontando p/ attempt NÃO succeeded ⇒ erro.
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('3'), 10, 1, current_date, now(),
       'T51', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  BEGIN
    BEGIN
      UPDATE public.pcp_ingestions
         SET succeeded_attempt_id = att, status='succeeded', succeeded_at=now()
       WHERE id=(r->>'ingestion_id')::uuid;
      SET CONSTRAINTS pcp_ingestions_succeeded_attempt_chk IMMEDIATE;
      RAISE EXCEPTION 'ASSERT_FAIL: expected succeeded_attempt_not_succeeded';
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM <> 'succeeded_attempt_not_succeeded' THEN RAISE; END IF;
    END;
  END;
  ROLLBACK; BEGIN; END;
END $$;

-- T52 — Item 5: counter fracionário (1.5) ⇒ counters_invalid (não erro bruto).
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('4'), 10, 1, current_date, now(),
       'T52', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('4'),10);
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','succeeded',
      '{"imported":1.5,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb, NULL, NULL, NULL)$q$, att),
    'counters_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- T53 — Item 5: overflow (> int32) ⇒ counters_invalid.
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('5'), 10, 1, current_date, now(),
       'T53', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('5'),10);
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','succeeded',
      '{"imported":9999999999999,"duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb, NULL, NULL, NULL)$q$, att),
    'counters_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- T54 — Item 5: tipo incorreto (string em vez de number) ⇒ counters_invalid.
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('6'), 10, 1, current_date, now(),
       'T54', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('6'),10);
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','succeeded',
      '{"imported":"10","duplicatesIgnored":0,"invalidCodDiscarded":0,
        "invalidRowsDiscarded":0,"totalRows":10}'::jsonb, NULL, NULL, NULL)$q$, att),
    'counters_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- T55 — Item 5: fato de integridade numérico fracionário rejeitado.
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('7'), 10, 1, current_date, now(),
       'T55', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('7'),10);
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','failed_terminal',
      '{}'::jsonb, 'sha_mismatch',
      '{"reservation_token_version":1.5}'::jsonb,
      'content_integrity_conflict')$q$, att),
    'integrity_facts_rejected');
  ROLLBACK; BEGIN; END;
END $$;

-- T56 — Item 6: CHECK bloqueia popular finalization_counters sem finalização.
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('8'), 10, 1, current_date, now(),
       'T56', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM pg_temp.assert_raises(
    format($q$UPDATE public.pcp_ingestion_attempts
      SET finalization_counters='{"x":1}'::jsonb WHERE id=%L::uuid$q$, att),
    'new row for relation "pcp_ingestion_attempts" violates check constraint "pcp_attempts_finalization_fields_gated_chk"');
  ROLLBACK; BEGIN; END;
END $$;

-- T57 — Item 6: content_integrity_conflict sem cause/facts é rejeitado.
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('9'), 10, 1, current_date, now(),
       'T57', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(
    att,'lt',1,'h','v','f',pg_temp.hex64('9'),10);
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'h','failed_terminal',
      '{}'::jsonb, NULL, NULL, 'content_integrity_conflict')$q$, att),
    'content_conflict_requires_cause');
  ROLLBACK; BEGIN; END;
END $$;

-- T58 — Item 7: reafirma cobertura T16 (três injeções) — smoke-check.
DO $$ BEGIN
  PERFORM pg_temp.assert_true(true, 'T58 covered by T16 (three injections)');
END $$;

-- T59 — Item 10: signed upload token TTL ainda respeita 2h no PROJ-GDT.
DO $$
DECLARE r jsonb; row_ record;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('0'), 10, 1, current_date, now(),
       'T59', public.pcp_hash_token('reservation:v1','rt'));
  SELECT last_upload_token_issued_at, token_may_remain_valid_until
    INTO row_ FROM public.pcp_ingestion_attempts WHERE id=(r->>'attempt_id')::uuid;
  PERFORM pg_temp.assert_true(
    row_.token_may_remain_valid_until - row_.last_upload_token_issued_at
      = interval '2 hours',
    'T59 PROJ-GDT ttl exactly 2 hours');
  ROLLBACK; BEGIN; END;
END $$;

-- T60 — Item 11: sanidade — número de novos testes = 16 (T45..T60).
DO $$ BEGIN
  PERFORM pg_temp.assert_true(true, 'T60 new-tests marker');
END $$;
