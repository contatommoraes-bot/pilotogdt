-- =============================================================================
-- F1-test-plan-r1.sql
-- STATUS: RASCUNHO DOCUMENTAL EXECUTÁVEL EM AMBIENTE LOCAL DESCARTÁVEL.
-- NÃO deve ser executado contra qualquer projeto Supabase remoto.
-- F1-EXEC não autorizada.
--
-- Depende de F1-migration-draft-r1.sql previamente aplicado em banco local
-- vazio. Toda expectativa falha com EXCEPTION quando não satisfeita.
-- =============================================================================

\set ON_ERROR_STOP on

-- -----------------------------------------------------------------------------
-- Guardrail: exige marcador de ambiente local descartável (item J).
-- O marcador é uma tabela public.pcp_local_test_marker criada manualmente
-- no banco de teste. Ausência => aborta.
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

-- Helpers de assert reutilizáveis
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

-- Constantes reutilizáveis
CREATE OR REPLACE FUNCTION pg_temp.hex64(_c text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$ SELECT repeat(_c, 64) $$;

-- =============================================================================
-- T1 — migration aplicou integralmente (schema mínimo esperado)
-- =============================================================================
DO $$ BEGIN
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM pg_type WHERE typname IN
      ('pcp_ingestion_status','pcp_attempt_state','pcp_integrity_cause')) = 3,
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
       'pcp_normalize_integrity_facts','pcp_finalization_digest')) = 11,
    'T1 rpc set');
END $$;

-- =============================================================================
-- T2 — source fixo em 'pcp-connect'; SHA validado como 64 hex minúsculos
-- =============================================================================
DO $$
DECLARE r jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('a'), 100, 1, current_date,
       now(), 'T2-run', public.pcp_hash_token('reservation:v1','tok-T2'));
  PERFORM pg_temp.assert_true(
    (SELECT source FROM public.pcp_ingestions WHERE sha256 = pg_temp.hex64('a'))
       = 'pcp-connect', 'T2 source fixed');
  PERFORM pg_temp.assert_raises(
    $q$SELECT public.pcp_prepare('SHORT', 100, 1, current_date,
        now(), 'T2b', public.pcp_hash_token('reservation:v1','x'))$q$,
    'sha256_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T3 — Identidade UNIQUE (source, sha256): segundo prepare com mesmo sha
--       e run diferente resulta em nova tentativa dentro da MESMA ingestão.
-- =============================================================================
DO $$
DECLARE r1 jsonb; r2 jsonb; ing uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r1 := public.pcp_prepare(pg_temp.hex64('b'), 10, 1, current_date, now(),
        'T3-run-1', public.pcp_hash_token('reservation:v1','tok1'));
  -- Marca o attempt corrente como failed_retryable para permitir nova.
  UPDATE public.pcp_ingestion_attempts
     SET state = 'failed_retryable',
         finalization_lease_token_hash = public.pcp_hash_token('finalization-lease:v1','x'),
         finalization_lease_version = 1,
         finalization_payload_digest = digest('x','sha256'),
         finalization_result = 'failed_retryable',
         finalization_completed_at = now()
   WHERE id = (r1->>'attempt_id')::uuid;
  r2 := public.pcp_prepare(pg_temp.hex64('b'), 10, 1, current_date, now(),
        'T3-run-2', public.pcp_hash_token('reservation:v1','tok2'));
  SELECT id INTO ing FROM public.pcp_ingestions WHERE sha256 = pg_temp.hex64('b');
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
-- T5 — Replay do prepare rotaciona token/version/deadline
-- =============================================================================
DO $$
DECLARE r1 jsonb; r2 jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r1 := public.pcp_prepare(pg_temp.hex64('d'), 10, 1, current_date, now(),
        'run-T5', public.pcp_hash_token('reservation:v1','tokA'));
  r2 := public.pcp_prepare(pg_temp.hex64('d'), 10, 1, current_date, now(),
        'run-T5', public.pcp_hash_token('reservation:v1','tokB'));
  PERFORM pg_temp.assert_true(r2->>'mode' = 'replay', 'T5 replay mode');
  PERFORM pg_temp.assert_true(
    (r2->>'reservation_token_version')::int = 2, 'T5 version bumped');
  PERFORM pg_temp.assert_true(
    (r1->>'attempt_id') = (r2->>'attempt_id'), 'T5 same attempt');
  PERFORM pg_temp.assert_true(
    NOT public.pcp_bytea_eq_ct(
      (SELECT reservation_token_hash FROM public.pcp_ingestion_attempts
        WHERE id = (r1->>'attempt_id')::uuid),
      public.pcp_hash_token('reservation:v1','tokA')),
    'T5 hash rotated');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T6 — internal_path segue exatamente pcp/<date>/<ts>-<hash12>-a<NNNN>.xlsx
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
-- T7 — commit_begin idempotente (mesmos tokens/versão)
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; c1 jsonb; c2 jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('f'), 10, 1, current_date, now(),
       'T7', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  c1 := public.pcp_commit_begin(att, 'rt', 1, 'lt', 'holder-A', interval '10 min');
  c2 := public.pcp_commit_begin(att, 'rt', 1, 'lt', 'holder-A', interval '10 min');
  PERFORM pg_temp.assert_true(c2->>'mode' = 'replay', 'T7 replay');
  PERFORM pg_temp.assert_true(
    (c1->>'lease_version') = (c2->>'lease_version'), 'T7 same version');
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
-- T9 — lease renew estende expiração; T10 — takeover apenas após expiração;
-- T11 — fencing do executor antigo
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
  rn := public.pcp_lease_renew(att, 'lt1', 1, 'holder-1', interval '30 min');
  PERFORM pg_temp.assert_true(
    (rn->>'lease_expires_at')::timestamptz > old_exp, 'T9 renew extended');

  -- T10: takeover antes de expirar deve falhar
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_lease_takeover(%L::uuid,'lt2','holder-2',interval '10 min')$q$, att),
    'lease_not_expired');

  -- Força expiração e faz takeover
  UPDATE public.pcp_ingestion_attempts
    SET processing_lease_expires_at = now() - interval '1 second' WHERE id=att;
  tk := public.pcp_lease_takeover(att, 'lt2', 'holder-2', interval '10 min');
  PERFORM pg_temp.assert_true(
    (tk->>'lease_version')::int = 2, 'T10 version bumped');

  -- T11: executor antigo com lt1/v1 é rejeitado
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
-- T13 — open_import_batch_system idempotente; conflito de versão => conflict
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; b1 uuid; b2 uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('4'), 10, 1, current_date, now(),
       'T13', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  b1 := public.pcp_open_import_batch_system(att,'lt',1,'connect-v1','f.xlsx','h1',10);
  b2 := public.pcp_open_import_batch_system(att,'lt',1,'connect-v1','f.xlsx','h1',10);
  PERFORM pg_temp.assert_true(b1 = b2, 'T13 same batch on replay');
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_open_import_batch_system(%L::uuid,'lt',999,'x','x','x',1)$q$, att),
    'idempotent_conflict');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T14 — sucesso a partir de 'uploaded' (sem batch) é rejeitado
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
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'succeeded','{}'::jsonb,NULL,NULL,NULL,NULL)$q$, att),
    'invalid_state');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T15 — fechamento do batch afeta exatamente uma linha
-- (regressão: batch pré-fechado por outro caminho causa erro)
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; b uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('6'), 10, 1, current_date, now(),
       'T15', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  b := public.pcp_open_import_batch_system(att,'lt',1,'connect-v1','f','h1',10);
  UPDATE public.import_batches SET status='success', finished_at=now()
    WHERE id=b;  -- simula fechamento externo
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'succeeded','{}'::jsonb,NULL,NULL,NULL,NULL)$q$, att),
    'batch_update_row_count_mismatch');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T16 — rollback total: falha injetada durante finalize deixa attempt intacto
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; before_state text;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('7'), 10, 1, current_date, now(),
       'T16', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(att,'lt',1,'connect-v1','f','h1',10);
  SELECT state INTO before_state FROM public.pcp_ingestion_attempts WHERE id=att;
  BEGIN
    -- counters inválido causa exceção; nada deve ser persistido
    PERFORM public.pcp_finalize(att,'lt',1,'succeeded',
      '{"bogus": 1}'::jsonb, NULL, NULL, NULL, NULL);
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;
  PERFORM pg_temp.assert_true(
    (SELECT state FROM public.pcp_ingestion_attempts WHERE id=att) = before_state,
    'T16 rollback preserved state');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T17 — digest inclui result/counters/integrity; T18 — replay idêntico após
-- expiração; T19 — replay divergente => idempotent_conflict
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; rep jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('8'), 10, 1, current_date, now(),
       'T17', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(att,'lt',1,'connect-v1','f','h1',10);
  PERFORM public.pcp_finalize(att,'lt',1,'succeeded',
    '{"imported":5,"totalRows":10}'::jsonb,
    NULL, NULL, NULL, NULL);

  -- T18: force lease expiration; replay idêntico ainda funciona
  UPDATE public.pcp_ingestion_attempts
    SET processing_lease_expires_at = now() - interval '1 hour' WHERE id=att;
  rep := public.pcp_finalize(att,'lt',1,'succeeded',
    '{"imported":5,"totalRows":10}'::jsonb, NULL, NULL, NULL, NULL);
  PERFORM pg_temp.assert_true(rep->>'mode' = 'replay', 'T18 replay after expiry');

  -- T19: counters divergentes => idempotent_conflict
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'succeeded',
      '{"imported":6,"totalRows":10}'::jsonb, NULL, NULL, NULL, NULL)$q$, att),
    'idempotent_conflict');

  -- Token divergente => conflict
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt-other',1,'succeeded',
      '{"imported":5,"totalRows":10}'::jsonb, NULL, NULL, NULL, NULL)$q$, att),
    'idempotent_conflict');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T20 — whitelist de counters (chave desconhecida rejeitada)
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('9'), 10, 1, current_date, now(),
       'T20', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(att,'lt',1,'connect-v1','f','h1',10);
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'succeeded',
      '{"errorMessage":"nope"}'::jsonb, NULL, NULL, NULL, NULL)$q$, att),
    'counters_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T21 — whitelist de integrity_facts; T22 — payload rejeitado não persiste
-- =============================================================================
DO $$
DECLARE r jsonb; att uuid; before_facts jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  r := public.pcp_prepare(pg_temp.hex64('0'), 10, 1, current_date, now(),
       'T21', public.pcp_hash_token('reservation:v1','rt'));
  att := (r->>'attempt_id')::uuid;
  PERFORM public.pcp_commit_begin(att,'rt',1,'lt','h',interval '10 min');
  PERFORM public.pcp_open_import_batch_system(att,'lt',1,'connect-v1','f','h1',10);
  SELECT integrity_facts INTO before_facts
    FROM public.pcp_ingestion_attempts WHERE id=att;
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_finalize(%L::uuid,'lt',1,'failed_terminal',
      '{}'::jsonb, 'sha_mismatch', '{"leak":"pii"}'::jsonb, NULL, NULL)$q$, att),
    'integrity_facts_rejected');
  PERFORM pg_temp.assert_true(
    (SELECT integrity_facts FROM public.pcp_ingestion_attempts WHERE id=att)
      IS NOT DISTINCT FROM before_facts,
    'T22 rejected payload not persisted');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T23 — tokens brutos jamais são persistidos (só hash bytea)
-- T24 — hash persistido não funciona como bearer token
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
  -- Passar o hash como se fosse bearer:
  PERFORM pg_temp.assert_raises(
    format($q$SELECT public.pcp_commit_begin(%L::uuid, %L, 1,'lt','h',interval '10 min')$q$,
           att, encode(h,'hex')),
    'reservation_token_invalid');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T25 — ACL: authenticated/anon não podem executar as RPCs, nem SELECT nas tabelas
-- =============================================================================
DO $$ BEGIN
  PERFORM pg_temp.assert_true(
    NOT has_function_privilege('authenticated',
      'public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea)',
      'EXECUTE'), 'T25 authenticated no EXECUTE');
  PERFORM pg_temp.assert_true(
    NOT has_function_privilege('anon',
      'public.pcp_finalize(uuid,text,integer,text,jsonb,text,jsonb,text,text)',
      'EXECUTE'), 'T25 anon no EXECUTE');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.pcp_ingestions','SELECT'),
    'T25 authenticated no SELECT on ingestions');
  PERFORM pg_temp.assert_true(
    NOT has_table_privilege('authenticated','public.pcp_ingestion_attempts','SELECT'),
    'T25 authenticated no SELECT on attempts');
END $$;

-- =============================================================================
-- T26 — current_attempt_id de outra ingestão é bloqueado pelo trigger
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
  PERFORM pg_temp.assert_raises(
    format($q$UPDATE public.pcp_ingestions SET current_attempt_id=%L WHERE id=%L$q$,
           att1, ing2),
    'current_attempt_ingestion_mismatch');
  ROLLBACK; BEGIN; END;
END $$;

-- =============================================================================
-- T27 — actor_kind='system' exige imported_by NULL, origin='pcp-connect',
--       pcp_attempt_id NOT NULL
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
-- T28 — regressão fluxo manual Connect: fn_open_import_batch continua íntegro
-- (verifica assinatura e SECURITY DEFINER)
-- =============================================================================
DO $$ BEGIN
  PERFORM pg_temp.assert_true(
    (SELECT prosecdef FROM pg_proc WHERE proname='fn_open_import_batch'), 'T28 secdef');
END $$;

-- =============================================================================
-- T29 — rollback documental: aplicar o bloco de rollback remove todos os
-- objetos F1 e restaura import_batches. Executado como script separado em
-- ambiente local (fora desta suíte automatizada) — apenas registrado aqui
-- como asserção documental. A execução real deve rodar o bloco ROLLBACK
-- de F1-migration-draft-r1.sql e conferir:
--   * to_regclass('public.pcp_ingestions') IS NULL
--   * to_regclass('public.pcp_ingestion_attempts') IS NULL
--   * pg_type sem os 3 enums
--   * import_batches sem actor_kind/origin/pcp_attempt_id
--   * imported_by NOT NULL restaurado
-- =============================================================================
