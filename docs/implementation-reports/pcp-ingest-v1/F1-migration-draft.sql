-- =============================================================================
-- F1-migration-draft.sql
-- STATUS: RASCUNHO DOCUMENTAL. Este arquivo NÃO deve ser aplicado por
-- nenhum mecanismo automático. Não há autorização de F1-EXEC. Nenhum DDL
-- ou DML deste arquivo foi executado contra o banco.
--
-- Escopo: modelagem SQL prevista em F1-technical-plan-r2-final.md, com as
-- erratas E1..E6 vinculantes. Autossuficiente para revisão.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0. Convenções
-- -----------------------------------------------------------------------------
-- * Todas as RPCs são SECURITY DEFINER, search_path fixo em public, pg_temp.
-- * REVOKE EXECUTE de PUBLIC, anon, authenticated; GRANT EXECUTE só a
--   service_role (a Edge Function autenticada como service_role é o único
--   consumidor legítimo desta superfície — a Edge Function em si NÃO é
--   entregue nesta fatia).
-- * Nenhuma RPC devolve tokens brutos nem hashes de tokens.
-- * Todos os hashes de token são SHA-256 hex, produzidos com
--   encode(digest(token::bytea, 'sha256'), 'hex') via pgcrypto.
-- * Erros são levantados via RAISE EXCEPTION USING ERRCODE='P0001',
--   MESSAGE=<código>, DETAIL=<contexto neutro>. Os códigos textuais
--   ("content_integrity_conflict", "idempotent_conflict",
--   "content_metadata_conflict", "invalid_lease", "invalid_state", etc.)
--   ficam no MESSAGE; a Edge Function os traduz em HTTP.

-- -----------------------------------------------------------------------------
-- 1. Extensões
-- -----------------------------------------------------------------------------
-- pgcrypto já é típico em projetos Supabase; garantimos idempotentemente.
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- -----------------------------------------------------------------------------
-- 2. ENUMs
-- -----------------------------------------------------------------------------
CREATE TYPE public.pcp_ingestion_status AS ENUM (
  'active',              -- possui tentativa não-terminal
  'succeeded',
  'failed',              -- falha terminal agregada (todas as tentativas falharam)
  'orphaned'             -- pendente reconciliação explícita (E5)
);

CREATE TYPE public.pcp_attempt_state AS ENUM (
  'reserved',            -- prepare emitiu reservation_token; aguarda upload
  'uploaded',            -- upload confirmado (commit_begin -> uploaded transitório)
  'processing',          -- lease vigente, pipeline executando
  'succeeded',
  'failed_retryable',
  'failed_terminal',
  'expired',
  'orphaned'             -- reconciliação explícita marcou para revisão manual
);

CREATE TYPE public.pcp_integrity_cause AS ENUM (
  'sha_mismatch',
  'size_mismatch',
  'object_missing',
  'object_path_conflict',
  'unknown'
);

-- -----------------------------------------------------------------------------
-- 3. Tabela: pcp_ingestions
-- -----------------------------------------------------------------------------
CREATE TABLE public.pcp_ingestions (
  id                          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source_code                 text NOT NULL,             -- ex.: 'connect'
  sha256                      text NOT NULL,             -- do conteúdo do arquivo
  size_bytes                  bigint NOT NULL CHECK (size_bytes > 0),
  row_count                   integer NOT NULL CHECK (row_count >= 0),
  reference_date              date NOT NULL,
  status                      public.pcp_ingestion_status NOT NULL DEFAULT 'active',
  current_attempt_id          uuid,                      -- FK circular adicionada por ALTER (§9)
  first_attempt_at            timestamptz NOT NULL DEFAULT now(),
  succeeded_at                timestamptz,
  created_at                  timestamptz NOT NULL DEFAULT now(),
  updated_at                  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (source_code, sha256)
);

GRANT SELECT ON public.pcp_ingestions TO authenticated;   -- leitura auditada
GRANT ALL    ON public.pcp_ingestions TO service_role;

ALTER TABLE public.pcp_ingestions ENABLE ROW LEVEL SECURITY;

CREATE POLICY pcp_ingestions_select_mgmt
  ON public.pcp_ingestions FOR SELECT
  TO authenticated
  USING (public.is_management(auth.uid()));

-- -----------------------------------------------------------------------------
-- 4. Tabela: pcp_ingestion_attempts
-- -----------------------------------------------------------------------------
CREATE TABLE public.pcp_ingestion_attempts (
  id                              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ingestion_id                    uuid NOT NULL
    REFERENCES public.pcp_ingestions(id) ON DELETE RESTRICT,
  state                           public.pcp_attempt_state NOT NULL DEFAULT 'reserved',

  -- Identidade externa (idempotência do robô)
  github_run_id                   text NOT NULL,
  idempotency_key                 text NOT NULL,

  -- Objeto de Storage
  internal_path                   text NOT NULL,
  object_created_at               timestamptz,

  -- Reservation token (bytes NUNCA persistidos; só hash)
  reservation_token_hash          text NOT NULL,
  reservation_token_version       integer NOT NULL DEFAULT 1,
  reservation_created_at          timestamptz NOT NULL DEFAULT now(),
  commit_deadline                 timestamptz NOT NULL,

  -- Processing lease vigente (rotacionado a cada claim)
  processing_lease_token_hash     text,
  processing_lease_version        integer,
  processing_lease_holder         text,
  processing_lease_expires_at     timestamptz,

  -- Identidade da finalização (E3)
  finalization_lease_token_hash   text,
  finalization_lease_version      integer,
  finalization_payload_digest     text,
  finalization_result             text,           -- 'succeeded' | 'failed_retryable' | 'failed_terminal'
  finalization_counters           jsonb,          -- snapshot server-side
  finalization_completed_at       timestamptz,

  -- Auditoria de integridade (D2 / E4)
  integrity_cause                 public.pcp_integrity_cause,
  integrity_facts                 jsonb,          -- conjunto fechado de 6 chaves tipadas
  integrity_facts_rejected        jsonb,          -- registros rejeitados por não caberem no esquema fechado
  integrity_detected_at           timestamptz,

  -- Vínculo com lote operacional (aberto tardiamente — E2)
  import_batch_id                 uuid REFERENCES public.import_batches(id) ON DELETE RESTRICT,

  created_at                      timestamptz NOT NULL DEFAULT now(),
  updated_at                      timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT pcp_attempts_reservation_version_positive
    CHECK (reservation_token_version >= 1),
  CONSTRAINT pcp_attempts_lease_pair_consistency
    CHECK (
      (processing_lease_token_hash IS NULL
        AND processing_lease_version IS NULL
        AND processing_lease_holder IS NULL
        AND processing_lease_expires_at IS NULL)
      OR
      (processing_lease_token_hash IS NOT NULL
        AND processing_lease_version IS NOT NULL
        AND processing_lease_holder IS NOT NULL
        AND processing_lease_expires_at IS NOT NULL)
    ),
  CONSTRAINT pcp_attempts_finalization_pair_consistency
    CHECK (
      (finalization_lease_token_hash IS NULL
        AND finalization_lease_version IS NULL
        AND finalization_payload_digest IS NULL
        AND finalization_result IS NULL
        AND finalization_completed_at IS NULL)
      OR
      (finalization_lease_token_hash IS NOT NULL
        AND finalization_lease_version IS NOT NULL
        AND finalization_payload_digest IS NOT NULL
        AND finalization_result IS NOT NULL
        AND finalization_completed_at IS NOT NULL)
    )
);

-- Índices operacionais
CREATE UNIQUE INDEX pcp_attempts_idem_uk
  ON public.pcp_ingestion_attempts (source_code_from_ingestion(ingestion_id), idempotency_key)
  -- NOTE: como source_code está em pcp_ingestions, o índice usa uma
  -- immutable function auxiliar declarada abaixo, OU alternativamente
  -- promove-se source_code para a própria tabela de attempts. A revisão
  -- SQL escolherá a variante; por padrão preferimos denormalizar
  -- source_code em attempts para evitar função IMMUTABLE frágil.
  ;

-- Alternativa preferida (será a única mantida na revisão): manter
-- source_code também em attempts. O índice acima é ilustrativo.

CREATE INDEX pcp_attempts_ingestion_state_idx
  ON public.pcp_ingestion_attempts (ingestion_id, state);

CREATE UNIQUE INDEX pcp_attempts_github_run_uk
  ON public.pcp_ingestion_attempts (ingestion_id, github_run_id);

-- Garante um único attempt não-terminal por ingestão.
CREATE UNIQUE INDEX pcp_attempts_one_open_per_ingestion_uk
  ON public.pcp_ingestion_attempts (ingestion_id)
  WHERE state IN ('reserved','uploaded','processing');

GRANT SELECT ON public.pcp_ingestion_attempts TO authenticated;
GRANT ALL    ON public.pcp_ingestion_attempts TO service_role;

ALTER TABLE public.pcp_ingestion_attempts ENABLE ROW LEVEL SECURITY;

CREATE POLICY pcp_attempts_select_mgmt
  ON public.pcp_ingestion_attempts FOR SELECT
  TO authenticated
  USING (public.is_management(auth.uid()));

-- -----------------------------------------------------------------------------
-- 5. ALTER TABLE import_batches (E6)
-- -----------------------------------------------------------------------------
ALTER TABLE public.import_batches
  ALTER COLUMN imported_by DROP NOT NULL;

ALTER TABLE public.import_batches
  ADD COLUMN actor_kind text NOT NULL DEFAULT 'user'
    CHECK (actor_kind IN ('user','system')),
  ADD COLUMN origin     text,
  ADD COLUMN pcp_attempt_id uuid
    REFERENCES public.pcp_ingestion_attempts(id) ON DELETE RESTRICT;

-- Consistência: system => imported_by NULL, origin obrigatório;
--               user   => imported_by NOT NULL, origin NULL.
ALTER TABLE public.import_batches
  ADD CONSTRAINT import_batches_actor_shape_chk CHECK (
    (actor_kind = 'user'
       AND imported_by IS NOT NULL
       AND origin IS NULL
       AND pcp_attempt_id IS NULL)
    OR
    (actor_kind = 'system'
       AND imported_by IS NULL
       AND origin IS NOT NULL
       AND pcp_attempt_id IS NOT NULL)
  );

-- Atualiza a policy SELECT para revelar lotes system a management.
DROP POLICY IF EXISTS import_batches_select_own_or_mgmt ON public.import_batches;
CREATE POLICY import_batches_select_own_or_mgmt
  ON public.import_batches FOR SELECT
  TO authenticated
  USING (
    public.is_management(auth.uid())
    OR (actor_kind = 'user' AND imported_by = auth.uid())
  );

-- -----------------------------------------------------------------------------
-- 6. RPC: pcp_prepare
-- -----------------------------------------------------------------------------
-- Assinatura documental. Retorna JSONB com { attempt_id, reservation_token,
-- reservation_token_version, commit_deadline, internal_path, mode }.
-- reservation_token é retornado UMA VEZ; nunca reaparece.

CREATE OR REPLACE FUNCTION public.pcp_prepare(
  _source_code      text,
  _sha256           text,
  _size_bytes       bigint,
  _row_count        integer,
  _reference_date   date,
  _github_run_id    text,
  _idempotency_key  text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ingestion       public.pcp_ingestions%ROWTYPE;
  v_existing_attempt public.pcp_ingestion_attempts%ROWTYPE;
  v_new_attempt_id  uuid;
  v_res_token       text;
  v_res_hash        text;
BEGIN
  -- Advisory lock por (source_code, sha256) para serializar concorrência
  PERFORM pg_advisory_xact_lock(
    hashtextextended(_source_code, 0),
    hashtextextended(_sha256, 0)
  );

  SELECT * INTO v_ingestion
  FROM public.pcp_ingestions
  WHERE source_code = _source_code AND sha256 = _sha256
  FOR UPDATE;

  IF FOUND THEN
    -- E4: content metadata conflict
    IF v_ingestion.size_bytes    <> _size_bytes
       OR v_ingestion.row_count  <> _row_count
       OR v_ingestion.reference_date <> _reference_date THEN
      RAISE EXCEPTION 'content_metadata_conflict'
        USING ERRCODE = 'P0001';
    END IF;

    -- Idempotência: mesma idempotency_key + mesmo github_run_id devolve
    -- attempt existente sem rotacionar token.
    SELECT * INTO v_existing_attempt
    FROM public.pcp_ingestion_attempts
    WHERE ingestion_id = v_ingestion.id
      AND idempotency_key = _idempotency_key
      AND github_run_id   = _github_run_id
    FOR UPDATE;

    IF FOUND THEN
      -- Não expõe token; devolve metadados apenas.
      RETURN jsonb_build_object(
        'attempt_id',                v_existing_attempt.id,
        'reservation_token_version', v_existing_attempt.reservation_token_version,
        'commit_deadline',           v_existing_attempt.commit_deadline,
        'internal_path',             v_existing_attempt.internal_path,
        'mode',                      'replay_no_token'
      );
    END IF;

    -- Nova tentativa exige estado agregado permitido (E5)
    IF v_ingestion.status NOT IN ('active','failed') THEN
      RAISE EXCEPTION 'ingestion_state_forbids_new_attempt'
        USING ERRCODE = 'P0001';
    END IF;

    -- Verifica se o attempt corrente permite nova tentativa
    IF v_ingestion.current_attempt_id IS NOT NULL THEN
      PERFORM 1
        FROM public.pcp_ingestion_attempts
       WHERE id = v_ingestion.current_attempt_id
         AND state IN ('failed_retryable','expired')
       FOR UPDATE;
      IF NOT FOUND THEN
        -- Estados reserved/uploaded/processing/succeeded/failed_terminal/orphaned
        -- bloqueiam nova tentativa automática.
        RAISE EXCEPTION 'previous_attempt_blocks_new'
          USING ERRCODE = 'P0001';
      END IF;
    END IF;
  ELSE
    INSERT INTO public.pcp_ingestions
      (source_code, sha256, size_bytes, row_count, reference_date, status)
    VALUES
      (_source_code, _sha256, _size_bytes, _row_count, _reference_date, 'active')
    RETURNING * INTO v_ingestion;
  END IF;

  -- Gera reservation token (32 bytes aleatórios, hex)
  v_res_token := encode(gen_random_bytes(32), 'hex');
  v_res_hash  := encode(digest(v_res_token::bytea, 'sha256'), 'hex');

  INSERT INTO public.pcp_ingestion_attempts (
    ingestion_id, state,
    github_run_id, idempotency_key,
    internal_path,
    reservation_token_hash, reservation_token_version,
    commit_deadline
  ) VALUES (
    v_ingestion.id, 'reserved',
    _github_run_id, _idempotency_key,
    format('pcp/%s/%s/%s.xlsx', _source_code, _reference_date::text, gen_random_uuid()),
    v_res_hash, 1,
    now() + interval '15 minutes'
  )
  RETURNING id INTO v_new_attempt_id;

  UPDATE public.pcp_ingestions
     SET current_attempt_id = v_new_attempt_id,
         status = 'active',
         updated_at = now()
   WHERE id = v_ingestion.id;

  RETURN jsonb_build_object(
    'attempt_id',                v_new_attempt_id,
    'reservation_token',         v_res_token,
    'reservation_token_version', 1,
    'commit_deadline',           (now() + interval '15 minutes'),
    'internal_path',             (SELECT internal_path FROM public.pcp_ingestion_attempts WHERE id = v_new_attempt_id),
    'mode',                      'new_attempt'
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.pcp_prepare(text,text,bigint,integer,date,text,text) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_prepare(text,text,bigint,integer,date,text,text) TO service_role;

-- -----------------------------------------------------------------------------
-- 7. RPC: pcp_commit_begin (E1)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pcp_commit_begin(
  _attempt_id                    uuid,
  _reservation_token             text,
  _reservation_token_version     integer,
  _new_processing_lease_token    text,
  _holder                        text,
  _lease_ttl                     interval
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_att      public.pcp_ingestion_attempts%ROWTYPE;
  v_calc     text;
  v_new_hash text;
  v_new_ver  integer;
  v_exp      timestamptz;
BEGIN
  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;

  IF v_att.state <> 'reserved' THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
      DETAIL = format('expected=reserved actual=%s', v_att.state);
  END IF;

  IF v_att.commit_deadline < now() THEN
    RAISE EXCEPTION 'reservation_expired' USING ERRCODE='P0001';
  END IF;

  IF v_att.reservation_token_version <> _reservation_token_version THEN
    RAISE EXCEPTION 'reservation_token_superseded' USING ERRCODE='P0001';
  END IF;

  v_calc := encode(digest(_reservation_token::bytea, 'sha256'), 'hex');
  IF v_calc <> v_att.reservation_token_hash THEN
    RAISE EXCEPTION 'reservation_token_invalid' USING ERRCODE='P0001';
  END IF;

  v_new_hash := encode(digest(_new_processing_lease_token::bytea, 'sha256'), 'hex');
  v_new_ver  := COALESCE(v_att.processing_lease_version, 0) + 1;
  v_exp      := now() + _lease_ttl;

  UPDATE public.pcp_ingestion_attempts
     SET state = 'processing',
         processing_lease_token_hash = v_new_hash,
         processing_lease_version    = v_new_ver,
         processing_lease_holder     = _holder,
         processing_lease_expires_at = v_exp,
         updated_at = now()
   WHERE id = _attempt_id;

  RETURN jsonb_build_object(
    'attempt_id',        _attempt_id,
    'lease_version',     v_new_ver,
    'lease_expires_at',  v_exp
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.pcp_commit_begin(uuid,text,integer,text,text,interval) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_commit_begin(uuid,text,integer,text,text,interval) TO service_role;

-- -----------------------------------------------------------------------------
-- 8. RPC: pcp_open_import_batch_system (E2, E6)
-- -----------------------------------------------------------------------------
-- Só pode ser chamada por service_role. Exige lease vigente e válido, e
-- verifica que o pipeline chegou de fato ao ponto de escrita. NÃO abre lote
-- para tentativas reserved/uploaded/expired.

CREATE OR REPLACE FUNCTION public.pcp_open_import_batch_system(
  _attempt_id                 uuid,
  _processing_lease_token     text,
  _processing_lease_version   integer,
  _source_code                text,
  _layout_version             text,
  _file_name                  text,
  _file_hash                  text,
  _total_rows                 integer
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_att       public.pcp_ingestion_attempts%ROWTYPE;
  v_calc      text;
  v_batch_id  uuid;
  v_source_id uuid;
BEGIN
  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;

  IF v_att.state <> 'processing' THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_expires_at IS NULL
     OR v_att.processing_lease_expires_at < now() THEN
    RAISE EXCEPTION 'lease_expired' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_version <> _processing_lease_version THEN
    RAISE EXCEPTION 'lease_superseded' USING ERRCODE='P0001';
  END IF;
  v_calc := encode(digest(_processing_lease_token::bytea, 'sha256'), 'hex');
  IF v_calc <> v_att.processing_lease_token_hash THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001';
  END IF;

  IF v_att.import_batch_id IS NOT NULL THEN
    -- idempotente
    RETURN v_att.import_batch_id;
  END IF;

  SELECT id INTO v_source_id FROM public.data_sources
   WHERE code = _source_code AND active = true;
  IF v_source_id IS NULL THEN
    RAISE EXCEPTION 'source_not_found' USING ERRCODE='P0001';
  END IF;

  INSERT INTO public.import_batches (
    data_source_id, layout_version, file_name, file_hash,
    imported_by, status, total_rows,
    actor_kind, origin, pcp_attempt_id
  ) VALUES (
    v_source_id, _layout_version, _file_name, _file_hash,
    NULL, 'running', COALESCE(_total_rows, 0),
    'system', 'pcp-connect', _attempt_id
  )
  RETURNING id INTO v_batch_id;

  UPDATE public.pcp_ingestion_attempts
     SET import_batch_id = v_batch_id, updated_at = now()
   WHERE id = _attempt_id;

  RETURN v_batch_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer) TO service_role;

-- -----------------------------------------------------------------------------
-- 9. RPC: pcp_finalize (D1 + E3)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pcp_finalize(
  _attempt_id                   uuid,
  _processing_lease_token       text,
  _processing_lease_version     integer,
  _result                       text,    -- 'succeeded' | 'failed_retryable' | 'failed_terminal'
  _counters                     jsonb,
  _integrity_cause              text,    -- opcional; requerido em failed_*
  _integrity_facts              jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_att      public.pcp_ingestion_attempts%ROWTYPE;
  v_calc     text;
  v_digest   text;
  v_new_status public.pcp_ingestion_status;
  v_att_state  public.pcp_attempt_state;
BEGIN
  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;

  -- digest determinístico dos contadores
  v_digest := encode(digest(
    convert_to(coalesce(_counters::text, '{}'), 'UTF8'),
    'sha256'), 'hex');

  -- Se já terminal: replay path (E3)
  IF v_att.state IN ('succeeded','failed_retryable','failed_terminal','expired','orphaned') THEN
    IF v_att.finalization_lease_token_hash IS NULL THEN
      -- Terminal por caminho não-finalizado (ex.: expired por watchdog):
      -- não aceita replay.
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001';
    END IF;

    v_calc := encode(digest(_processing_lease_token::bytea, 'sha256'), 'hex');
    IF v_calc <> v_att.finalization_lease_token_hash
       OR v_att.finalization_lease_version <> _processing_lease_version
       OR v_att.finalization_result <> _result
       OR v_att.finalization_payload_digest <> v_digest THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001';
    END IF;

    RETURN jsonb_build_object(
      'attempt_id', v_att.id,
      'result',     v_att.finalization_result,
      'mode',       'replay'
    );
  END IF;

  -- Primeira finalização: lease vigente exigido
  IF v_att.state <> 'processing' THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_expires_at IS NULL
     OR v_att.processing_lease_expires_at < now() THEN
    RAISE EXCEPTION 'lease_expired' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_version <> _processing_lease_version THEN
    RAISE EXCEPTION 'lease_superseded' USING ERRCODE='P0001';
  END IF;
  v_calc := encode(digest(_processing_lease_token::bytea, 'sha256'), 'hex');
  IF v_calc <> v_att.processing_lease_token_hash THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001';
  END IF;

  -- Máquina de estados
  v_att_state := CASE _result
    WHEN 'succeeded'         THEN 'succeeded'::public.pcp_attempt_state
    WHEN 'failed_retryable'  THEN 'failed_retryable'::public.pcp_attempt_state
    WHEN 'failed_terminal'   THEN 'failed_terminal'::public.pcp_attempt_state
    ELSE NULL
  END;
  IF v_att_state IS NULL THEN
    RAISE EXCEPTION 'invalid_result' USING ERRCODE='P0001';
  END IF;

  -- Fecha import_batch se existir
  IF v_att.import_batch_id IS NOT NULL THEN
    UPDATE public.import_batches
       SET status = CASE WHEN _result = 'succeeded' THEN 'success' ELSE 'error' END,
           finished_at = now(),
           imported_rows          = COALESCE((_counters->>'imported')::int, imported_rows),
           duplicates_ignored     = COALESCE((_counters->>'duplicatesIgnored')::int, duplicates_ignored),
           invalid_cod_discarded  = COALESCE((_counters->>'invalidCodDiscarded')::int, invalid_cod_discarded),
           invalid_rows_discarded = COALESCE((_counters->>'invalidRowsDiscarded')::int, invalid_rows_discarded),
           technicians_created    = COALESCE((_counters->>'techniciansCreated')::int, technicians_created),
           duration_ms            = COALESCE((_counters->>'durationMs')::int, duration_ms),
           error_message          = CASE WHEN _result <> 'succeeded'
                                         THEN COALESCE(_counters->>'errorMessage','pcp_finalize:'||_result)
                                         ELSE NULL END,
           updated_at = now()
     WHERE id = v_att.import_batch_id
       AND status = 'running';
  END IF;

  UPDATE public.pcp_ingestion_attempts
     SET state = v_att_state,
         finalization_lease_token_hash = v_att.processing_lease_token_hash,
         finalization_lease_version    = v_att.processing_lease_version,
         finalization_payload_digest   = v_digest,
         finalization_result           = _result,
         finalization_counters         = _counters,
         finalization_completed_at     = now(),
         integrity_cause               = NULLIF(_integrity_cause,'')::public.pcp_integrity_cause,
         integrity_facts               = _integrity_facts,
         integrity_detected_at         = CASE WHEN _integrity_cause IS NOT NULL THEN now() ELSE NULL END,
         updated_at = now()
   WHERE id = _attempt_id;

  -- Atualiza estado agregado
  v_new_status := CASE
    WHEN _result = 'succeeded' THEN 'succeeded'::public.pcp_ingestion_status
    WHEN _result = 'failed_terminal' THEN 'failed'::public.pcp_ingestion_status
    ELSE 'active'::public.pcp_ingestion_status
  END;

  UPDATE public.pcp_ingestions
     SET status = v_new_status,
         succeeded_at = CASE WHEN _result='succeeded' THEN now() ELSE succeeded_at END,
         updated_at = now()
   WHERE id = v_att.ingestion_id;

  RETURN jsonb_build_object(
    'attempt_id', v_att.id,
    'result',     _result,
    'mode',       'first_finalization'
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.pcp_finalize(uuid,text,integer,text,jsonb,text,jsonb) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_finalize(uuid,text,integer,text,jsonb,text,jsonb) TO service_role;

-- -----------------------------------------------------------------------------
-- 10. FK circular (ordem de criação): pcp_ingestions.current_attempt_id
-- -----------------------------------------------------------------------------
ALTER TABLE public.pcp_ingestions
  ADD CONSTRAINT pcp_ingestions_current_attempt_fk
  FOREIGN KEY (current_attempt_id)
  REFERENCES public.pcp_ingestion_attempts(id)
  DEFERRABLE INITIALLY DEFERRED;

-- =============================================================================
-- ROLLBACK (ORDEM INVERSA — documental)
-- =============================================================================
-- BEGIN;
--   ALTER TABLE public.pcp_ingestions DROP CONSTRAINT pcp_ingestions_current_attempt_fk;
--   DROP FUNCTION IF EXISTS public.pcp_finalize(uuid,text,integer,text,jsonb,text,jsonb);
--   DROP FUNCTION IF EXISTS public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer);
--   DROP FUNCTION IF EXISTS public.pcp_commit_begin(uuid,text,integer,text,text,interval);
--   DROP FUNCTION IF EXISTS public.pcp_prepare(text,text,bigint,integer,date,text,text);
--   ALTER TABLE public.import_batches DROP CONSTRAINT import_batches_actor_shape_chk;
--   DROP POLICY import_batches_select_own_or_mgmt ON public.import_batches;
--   CREATE POLICY import_batches_select_own_or_mgmt ON public.import_batches
--     FOR SELECT TO authenticated
--     USING (public.is_management(auth.uid()) OR imported_by = auth.uid());
--   ALTER TABLE public.import_batches
--     DROP COLUMN pcp_attempt_id,
--     DROP COLUMN origin,
--     DROP COLUMN actor_kind;
--   ALTER TABLE public.import_batches ALTER COLUMN imported_by SET NOT NULL;
--   DROP TABLE public.pcp_ingestion_attempts;
--   DROP TABLE public.pcp_ingestions;
--   DROP TYPE public.pcp_integrity_cause;
--   DROP TYPE public.pcp_attempt_state;
--   DROP TYPE public.pcp_ingestion_status;
-- COMMIT;
