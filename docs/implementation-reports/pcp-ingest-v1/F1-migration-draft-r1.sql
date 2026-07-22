-- =============================================================================
-- F1-migration-draft-r1.sql
-- STATUS: RASCUNHO DOCUMENTAL. NÃO deve ser aplicado por nenhum mecanismo
-- automático. F1-EXEC não autorizada. Nenhum DDL/DML foi executado.
--
-- Substitui integralmente F1-migration-draft.sql. Autossuficiente: sem
-- funções ilustrativas, sem placeholders, sem alternativas comentadas.
--
-- Baseline normativa: F0-4-pre-f1-architectural-decisions-r1.md (APROVADO)
-- e F1-technical-plan-r2-final.md (APROVADO com erratas E1..E6).
-- Correção r1: itens A..L do pedido "CORREÇÃO ÚNICA — F1-DOC SQL r1".
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0. Convenções globais
-- -----------------------------------------------------------------------------
-- * Toda RPC é SECURITY DEFINER, owner = postgres,
--   search_path = pg_catalog, public, pg_temp (item I).
-- * REVOKE EXECUTE de PUBLIC/anon/authenticated; GRANT EXECUTE apenas a
--   service_role. Consumidor legítimo: Edge Function autenticada como
--   service_role (não entregue nesta fatia).
-- * Nenhuma RPC retorna token bruto exceto pcp_prepare / pcp_lease_takeover,
--   que retornam UMA VEZ o token recém-emitido (o hash persistido nunca
--   viaja no retorno). Nenhuma RPC aceita hash como bearer.
-- * source é fixado dentro das RPCs como 'pcp-connect' (item B).
-- * Todos os hashes de token usam o helper de domínio pcp_hash_token(),
--   com separação de domínio 'reservation:v1' | 'processing-lease:v1' |
--   'finalization-lease:v1' (item D).
-- * Erros são levantados via RAISE EXCEPTION com MESSAGE = <código neutro>.
--   A Edge Function traduz para HTTP; o cliente nunca vê internals.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Extensões
-- -----------------------------------------------------------------------------
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- -----------------------------------------------------------------------------
-- 2. ENUMs
-- -----------------------------------------------------------------------------
CREATE TYPE public.pcp_ingestion_status AS ENUM (
  'active', 'succeeded', 'failed', 'orphaned'
);

CREATE TYPE public.pcp_attempt_state AS ENUM (
  'reserved', 'uploaded', 'processing',
  'succeeded', 'failed_retryable', 'failed_terminal',
  'expired', 'orphaned'
);

CREATE TYPE public.pcp_integrity_cause AS ENUM (
  'sha_mismatch', 'size_mismatch', 'object_missing',
  'object_path_conflict', 'unknown'
);

-- -----------------------------------------------------------------------------
-- 3. Helper: hash de token com separação de domínio (item D)
-- -----------------------------------------------------------------------------
-- Retorna bytea de 32 bytes (SHA-256). Nunca aceita hash como entrada.
-- IMMUTABLE + STRICT para servir como bloco base das comparações.
CREATE OR REPLACE FUNCTION public.pcp_hash_token(
  _domain text,      -- 'reservation:v1' | 'processing-lease:v1' | 'finalization-lease:v1'
  _token  text
) RETURNS bytea
LANGUAGE sql
IMMUTABLE
STRICT
SET search_path = pg_catalog, public, pg_temp
AS $$
  SELECT digest(convert_to(_domain || '|' || _token, 'UTF8'), 'sha256');
$$;

ALTER FUNCTION public.pcp_hash_token(text,text) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_hash_token(text,text) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_hash_token(text,text) TO service_role;

-- Comparação em tempo constante entre dois bytea (mesmo tamanho ou não).
-- Percorre max(len(a), len(b)) bytes acumulando XOR; nunca faz saída
-- antecipada. Retorna true se e somente se os bytea forem idênticos.
CREATE OR REPLACE FUNCTION public.pcp_bytea_eq_ct(_a bytea, _b bytea)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  la int := coalesce(octet_length(_a), 0);
  lb int := coalesce(octet_length(_b), 0);
  n  int := GREATEST(la, lb);
  acc int := (la # lb);   -- diferença de tamanho contribui, sem retorno antecipado
  i  int;
  ba int;
  bb int;
BEGIN
  IF _a IS NULL OR _b IS NULL THEN
    -- Comparação com NULL é sempre falsa, mas ainda percorre bytes fictícios.
    n := GREATEST(coalesce(la,0), coalesce(lb,0), 32);
    FOR i IN 0 .. n - 1 LOOP
      acc := acc | 0;
    END LOOP;
    RETURN false;
  END IF;
  FOR i IN 0 .. n - 1 LOOP
    ba := CASE WHEN i < la THEN get_byte(_a, i) ELSE 0 END;
    bb := CASE WHEN i < lb THEN get_byte(_b, i) ELSE 0 END;
    acc := acc | (ba # bb);
  END LOOP;
  RETURN acc = 0;
END;
$$;

ALTER FUNCTION public.pcp_bytea_eq_ct(bytea,bytea) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_bytea_eq_ct(bytea,bytea) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_bytea_eq_ct(bytea,bytea) TO service_role;

-- Helper: normaliza extracted_at para o padrão do internal_path
-- (YYYYMMDDTHHMMSSZ), UTC, sem separadores.
CREATE OR REPLACE FUNCTION public.pcp_norm_extracted_at(_ts timestamptz)
RETURNS text
LANGUAGE sql
IMMUTABLE
STRICT
SET search_path = pg_catalog, public, pg_temp
AS $$
  SELECT to_char(_ts AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MISS"Z"');
$$;

ALTER FUNCTION public.pcp_norm_extracted_at(timestamptz) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_norm_extracted_at(timestamptz) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_norm_extracted_at(timestamptz) TO service_role;

-- -----------------------------------------------------------------------------
-- 4. Tabela: pcp_ingestions
-- -----------------------------------------------------------------------------
CREATE TABLE public.pcp_ingestions (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source           text NOT NULL
    CHECK (source = 'pcp-connect'),                 -- fixado (item B)
  sha256           text NOT NULL
    CHECK (sha256 ~ '^[0-9a-f]{64}$'),              -- 64 hex minúsculos
  size_bytes       bigint NOT NULL CHECK (size_bytes > 0),
  row_count        integer NOT NULL CHECK (row_count >= 0),
  reference_date   date NOT NULL,
  status           public.pcp_ingestion_status NOT NULL DEFAULT 'active',
  current_attempt_id uuid,                          -- FK adicionada por ALTER (§14)
  first_attempt_at timestamptz NOT NULL DEFAULT now(),
  succeeded_at     timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT pcp_ingestions_source_sha_uk UNIQUE (source, sha256)
);

REVOKE ALL ON public.pcp_ingestions FROM PUBLIC, anon, authenticated;
GRANT ALL  ON public.pcp_ingestions TO service_role;

ALTER TABLE public.pcp_ingestions ENABLE ROW LEVEL SECURITY;
-- Nenhuma policy: acesso apenas via service_role (item I).

-- -----------------------------------------------------------------------------
-- 5. Tabela: pcp_ingestion_attempts
-- -----------------------------------------------------------------------------
CREATE TABLE public.pcp_ingestion_attempts (
  id                              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ingestion_id                    uuid NOT NULL
    REFERENCES public.pcp_ingestions(id) ON DELETE RESTRICT,
  attempt_number                  integer NOT NULL CHECK (attempt_number >= 1),
  state                           public.pcp_attempt_state NOT NULL DEFAULT 'reserved',

  -- Identidade externa
  github_run_id                   text NOT NULL,
  extracted_at                    timestamptz NOT NULL,

  -- Objeto de Storage
  internal_path                   text NOT NULL,
  object_created_at               timestamptz,

  -- Reservation token
  reservation_token_hash          bytea NOT NULL,
  reservation_token_version       integer NOT NULL DEFAULT 1
                                    CHECK (reservation_token_version >= 1),
  reservation_created_at          timestamptz NOT NULL DEFAULT now(),
  commit_deadline                 timestamptz NOT NULL,
  last_upload_token_issued_at     timestamptz NOT NULL DEFAULT now(),
  token_may_remain_valid_until    timestamptz NOT NULL,

  -- Processing lease vigente
  processing_lease_token_hash     bytea,
  processing_lease_version        integer,
  processing_lease_holder         text,
  processing_lease_expires_at     timestamptz,

  -- Finalização (E3)
  finalization_lease_token_hash   bytea,
  finalization_lease_version      integer,
  finalization_payload_digest     bytea,
  finalization_result             text
    CHECK (finalization_result IS NULL OR finalization_result IN
      ('succeeded','failed_retryable','failed_terminal')),
  finalization_counters           jsonb,
  finalization_completed_at       timestamptz,

  -- Auditoria de integridade (D2 / E4)
  integrity_cause                 public.pcp_integrity_cause,
  integrity_facts                 jsonb,
  integrity_detected_at           timestamptz,

  -- Vínculo autoritativo com lote (item F): a AUTORIDADE do vínculo
  -- vive em import_batches.pcp_attempt_id. Esta coluna existe apenas
  -- para permitir o UNIQUE parcial abaixo e é sempre igual (ou NULL)
  -- e mantida em sincronia dentro da mesma transação de
  -- pcp_open_import_batch_system.
  import_batch_id                 uuid REFERENCES public.import_batches(id)
                                    ON DELETE RESTRICT,

  -- Diagnóstico neutro
  error_code                      text,
  error_message                   text,

  started_at                      timestamptz,
  finished_at                     timestamptz,

  created_at                      timestamptz NOT NULL DEFAULT now(),
  updated_at                      timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT pcp_attempts_lease_pair_consistency CHECK (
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
  CONSTRAINT pcp_attempts_final_pair_consistency CHECK (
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

-- Índices (todos declarados; sem "ilustrativos")
CREATE UNIQUE INDEX pcp_attempts_github_run_uk
  ON public.pcp_ingestion_attempts (ingestion_id, github_run_id);

CREATE UNIQUE INDEX pcp_attempts_number_uk
  ON public.pcp_ingestion_attempts (ingestion_id, attempt_number);

CREATE INDEX pcp_attempts_ingestion_state_idx
  ON public.pcp_ingestion_attempts (ingestion_id, state);

-- Um único attempt não-terminal por ingestão.
CREATE UNIQUE INDEX pcp_attempts_one_open_per_ingestion_uk
  ON public.pcp_ingestion_attempts (ingestion_id)
  WHERE state IN ('reserved','uploaded','processing');

-- Impede mais de um batch PCP por attempt (item F).
CREATE UNIQUE INDEX pcp_attempts_one_batch_uk
  ON public.pcp_ingestion_attempts (import_batch_id)
  WHERE import_batch_id IS NOT NULL;

REVOKE ALL ON public.pcp_ingestion_attempts FROM PUBLIC, anon, authenticated;
GRANT ALL  ON public.pcp_ingestion_attempts TO service_role;

ALTER TABLE public.pcp_ingestion_attempts ENABLE ROW LEVEL SECURITY;
-- Sem policies.

-- -----------------------------------------------------------------------------
-- 6. Trigger: current_attempt_id pertence à mesma ingestão (item H)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pcp_ingestions_check_current_attempt()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_att_ingestion uuid;
BEGIN
  IF NEW.current_attempt_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT ingestion_id INTO v_att_ingestion
    FROM public.pcp_ingestion_attempts
   WHERE id = NEW.current_attempt_id;
  IF v_att_ingestion IS NULL THEN
    RAISE EXCEPTION 'current_attempt_not_found' USING ERRCODE = 'P0001';
  END IF;
  IF v_att_ingestion <> NEW.id THEN
    RAISE EXCEPTION 'current_attempt_ingestion_mismatch' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;

ALTER FUNCTION public.pcp_ingestions_check_current_attempt() OWNER TO postgres;

CREATE CONSTRAINT TRIGGER pcp_ingestions_current_attempt_chk
  AFTER INSERT OR UPDATE OF current_attempt_id
  ON public.pcp_ingestions
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION public.pcp_ingestions_check_current_attempt();

-- -----------------------------------------------------------------------------
-- 7. ALTER TABLE import_batches (E6 + item F)
-- -----------------------------------------------------------------------------
ALTER TABLE public.import_batches
  ALTER COLUMN imported_by DROP NOT NULL;

ALTER TABLE public.import_batches
  ADD COLUMN actor_kind text NOT NULL DEFAULT 'user'
    CHECK (actor_kind IN ('user','system')),
  ADD COLUMN origin     text,
  ADD COLUMN pcp_attempt_id uuid
    REFERENCES public.pcp_ingestion_attempts(id) ON DELETE RESTRICT;

ALTER TABLE public.import_batches
  ADD CONSTRAINT import_batches_actor_shape_chk CHECK (
    (actor_kind = 'user'
      AND imported_by IS NOT NULL
      AND origin IS NULL
      AND pcp_attempt_id IS NULL)
    OR
    (actor_kind = 'system'
      AND imported_by IS NULL
      AND origin = 'pcp-connect'
      AND pcp_attempt_id IS NOT NULL)
  );

-- Um único lote PCP por attempt (autoridade do vínculo)
CREATE UNIQUE INDEX import_batches_pcp_attempt_uk
  ON public.import_batches (pcp_attempt_id)
  WHERE pcp_attempt_id IS NOT NULL;

-- Reescrita da policy SELECT: revela lotes system a management.
DROP POLICY IF EXISTS import_batches_select_own_or_mgmt ON public.import_batches;
CREATE POLICY import_batches_select_own_or_mgmt
  ON public.import_batches FOR SELECT
  TO authenticated
  USING (
    public.is_management(auth.uid())
    OR (actor_kind = 'user' AND imported_by = auth.uid())
  );

-- -----------------------------------------------------------------------------
-- 8. Helpers internos: validação e normalização de payload de finalize
-- -----------------------------------------------------------------------------
-- Whitelist fechada de counters (item G).
-- Chaves aceitas: imported, duplicatesIgnored, invalidCodDiscarded,
-- invalidRowsDiscarded, techniciansCreated, durationMs, totalRows.
-- Todas inteiras, não negativas. Coerência: imported+dups+invCod+invRows
-- <= totalRows quando totalRows presente.
CREATE OR REPLACE FUNCTION public.pcp_normalize_counters(_c jsonb)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  allowed text[] := ARRAY['imported','duplicatesIgnored',
    'invalidCodDiscarded','invalidRowsDiscarded',
    'techniciansCreated','durationMs','totalRows'];
  k text;
  v jsonb;
  n bigint;
  out_j jsonb := '{}'::jsonb;
  sum_processed bigint := 0;
  v_total bigint;
BEGIN
  IF _c IS NULL OR jsonb_typeof(_c) <> 'object' THEN
    RAISE EXCEPTION 'counters_invalid' USING ERRCODE = 'P0001';
  END IF;
  FOR k, v IN SELECT * FROM jsonb_each(_c) LOOP
    IF NOT (k = ANY(allowed)) THEN
      RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
        DETAIL = 'unknown_key';
    END IF;
    IF jsonb_typeof(v) <> 'number' THEN
      RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
        DETAIL = 'non_numeric';
    END IF;
    n := (v)::text::bigint;
    IF n < 0 THEN
      RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
        DETAIL = 'negative';
    END IF;
    out_j := out_j || jsonb_build_object(k, to_jsonb(n));
    IF k IN ('imported','duplicatesIgnored',
             'invalidCodDiscarded','invalidRowsDiscarded') THEN
      sum_processed := sum_processed + n;
    END IF;
  END LOOP;
  IF out_j ? 'totalRows' THEN
    v_total := (out_j->>'totalRows')::bigint;
    IF sum_processed > v_total THEN
      RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
        DETAIL = 'sum_exceeds_total';
    END IF;
  END IF;
  RETURN out_j;
END;
$$;

ALTER FUNCTION public.pcp_normalize_counters(jsonb) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_normalize_counters(jsonb) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_normalize_counters(jsonb) TO service_role;

-- Whitelist fechada de integrity_facts (item G).
CREATE OR REPLACE FUNCTION public.pcp_normalize_integrity_facts(_f jsonb)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  k text;
  v jsonb;
  out_j jsonb := '{}'::jsonb;
BEGIN
  IF _f IS NULL THEN
    RETURN NULL;
  END IF;
  IF jsonb_typeof(_f) <> 'object' THEN
    RAISE EXCEPTION 'integrity_facts_rejected' USING ERRCODE='P0001';
  END IF;
  FOR k, v IN SELECT * FROM jsonb_each(_f) LOOP
    IF k IN ('sha_expected_present','object_exists',
             'size_matches','row_count_matches') THEN
      IF jsonb_typeof(v) <> 'boolean' THEN
        RAISE EXCEPTION 'integrity_facts_rejected' USING ERRCODE='P0001';
      END IF;
      out_j := out_j || jsonb_build_object(k, v);
    ELSIF k IN ('reservation_token_version','processing_lease_version') THEN
      IF jsonb_typeof(v) <> 'number' THEN
        RAISE EXCEPTION 'integrity_facts_rejected' USING ERRCODE='P0001';
      END IF;
      IF ((v)::text::bigint) < 0 THEN
        RAISE EXCEPTION 'integrity_facts_rejected' USING ERRCODE='P0001';
      END IF;
      out_j := out_j || jsonb_build_object(k, v);
    ELSE
      RAISE EXCEPTION 'integrity_facts_rejected' USING ERRCODE='P0001';
    END IF;
  END LOOP;
  RETURN out_j;
END;
$$;

ALTER FUNCTION public.pcp_normalize_integrity_facts(jsonb) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_normalize_integrity_facts(jsonb) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_normalize_integrity_facts(jsonb) TO service_role;

-- Digest canônico server-side (item G).
CREATE OR REPLACE FUNCTION public.pcp_finalization_digest(
  _attempt_id       uuid,
  _result           text,
  _counters_norm    jsonb,
  _integrity_cause  text,
  _facts_norm       jsonb
) RETURNS bytea
LANGUAGE sql
IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
  SELECT digest(convert_to(
    jsonb_build_object(
      'attempt_id',      _attempt_id,
      'result',          _result,
      'counters',        coalesce(_counters_norm, '{}'::jsonb),
      'integrity_cause', coalesce(_integrity_cause, ''),
      'integrity_facts', coalesce(_facts_norm, 'null'::jsonb)
    )::text, 'UTF8'), 'sha256');
$$;

ALTER FUNCTION public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb) TO service_role;

-- =============================================================================
-- 9. RPC: pcp_prepare
-- =============================================================================
-- Recebe: sha256, size_bytes, row_count, reference_date, extracted_at,
-- github_run_id, reservation_token_hash (bytea, produzido pela Edge com
-- pcp_hash_token('reservation:v1', <token bruto em memória>)).
-- NÃO recebe source_code nem idempotency_key. source = 'pcp-connect'.
-- Retorna: attempt_id, reservation_token_version, commit_deadline,
-- internal_path, mode ('new_attempt' | 'replay').
CREATE OR REPLACE FUNCTION public.pcp_prepare(
  _sha256                  text,
  _size_bytes              bigint,
  _row_count               integer,
  _reference_date          date,
  _extracted_at            timestamptz,
  _github_run_id           text,
  _reservation_token_hash  bytea
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_source constant text := 'pcp-connect';
  v_sha    text;
  v_ing    public.pcp_ingestions%ROWTYPE;
  v_att    public.pcp_ingestion_attempts%ROWTYPE;
  v_new_id uuid;
  v_path   text;
  v_deadline timestamptz;
  v_may_until timestamptz;
  v_next_num integer;
BEGIN
  IF _sha256 IS NULL OR _sha256 !~ '^[0-9a-fA-F]{64}$' THEN
    RAISE EXCEPTION 'sha256_invalid' USING ERRCODE='P0001';
  END IF;
  v_sha := lower(_sha256);

  IF _size_bytes IS NULL OR _size_bytes <= 0 THEN
    RAISE EXCEPTION 'size_bytes_invalid' USING ERRCODE='P0001';
  END IF;
  IF _row_count IS NULL OR _row_count < 0 THEN
    RAISE EXCEPTION 'row_count_invalid' USING ERRCODE='P0001';
  END IF;
  IF _reference_date IS NULL OR _extracted_at IS NULL
     OR _github_run_id IS NULL OR _github_run_id = ''
     OR _reservation_token_hash IS NULL
     OR octet_length(_reservation_token_hash) <> 32 THEN
    RAISE EXCEPTION 'prepare_arg_invalid' USING ERRCODE='P0001';
  END IF;

  -- Advisory lock por (source, sha256): assinatura pg_advisory_xact_lock(bigint)
  PERFORM pg_advisory_xact_lock(
    hashtextextended(v_source || ':' || v_sha, 0)
  );

  SELECT * INTO v_ing
    FROM public.pcp_ingestions
   WHERE source = v_source AND sha256 = v_sha
   FOR UPDATE;

  v_deadline  := now() + interval '15 minutes';
  v_may_until := now() + interval '30 minutes';

  IF FOUND THEN
    -- Item C: metadados imutáveis. Comparar ANTES de qualquer mutação.
    IF v_ing.size_bytes    <> _size_bytes
       OR v_ing.row_count  <> _row_count
       OR v_ing.reference_date <> _reference_date THEN
      RAISE EXCEPTION 'content_metadata_conflict' USING ERRCODE='P0001';
    END IF;

    -- Replay por (ingestion_id, github_run_id) SE tentativa estiver reserved.
    SELECT * INTO v_att
      FROM public.pcp_ingestion_attempts
     WHERE ingestion_id = v_ing.id
       AND github_run_id = _github_run_id
     FOR UPDATE;

    IF FOUND THEN
      IF v_att.state <> 'reserved' THEN
        RAISE EXCEPTION 'previous_attempt_blocks_new' USING ERRCODE='P0001';
      END IF;
      UPDATE public.pcp_ingestion_attempts
         SET reservation_token_hash        = _reservation_token_hash,
             reservation_token_version     = reservation_token_version + 1,
             commit_deadline               = v_deadline,
             last_upload_token_issued_at   = now(),
             token_may_remain_valid_until  = v_may_until,
             updated_at                    = now()
       WHERE id = v_att.id
       RETURNING * INTO v_att;
      RETURN jsonb_build_object(
        'attempt_id',                v_att.id,
        'reservation_token_version', v_att.reservation_token_version,
        'commit_deadline',           v_att.commit_deadline,
        'internal_path',             v_att.internal_path,
        'mode',                      'replay'
      );
    END IF;

    -- Nova tentativa: exige estado agregado permitido e current bloqueado
    IF v_ing.status NOT IN ('active','failed') THEN
      RAISE EXCEPTION 'ingestion_state_forbids_new_attempt' USING ERRCODE='P0001';
    END IF;
    IF v_ing.current_attempt_id IS NOT NULL THEN
      PERFORM 1
        FROM public.pcp_ingestion_attempts
       WHERE id = v_ing.current_attempt_id
         AND state IN ('failed_retryable','expired')
       FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'previous_attempt_blocks_new' USING ERRCODE='P0001';
      END IF;
    END IF;

    SELECT coalesce(max(attempt_number), 0) + 1
      INTO v_next_num
      FROM public.pcp_ingestion_attempts
     WHERE ingestion_id = v_ing.id;
  ELSE
    INSERT INTO public.pcp_ingestions
      (source, sha256, size_bytes, row_count, reference_date, status)
    VALUES
      (v_source, v_sha, _size_bytes, _row_count, _reference_date, 'active')
    RETURNING * INTO v_ing;
    v_next_num := 1;
  END IF;

  -- internal_path: pcp/<reference_date>/<normalized-extracted_at>-<hash12>-<attempt_suffix>.xlsx
  v_path := format(
    'pcp/%s/%s-%s-a%s.xlsx',
    to_char(_reference_date, 'YYYY-MM-DD'),
    public.pcp_norm_extracted_at(_extracted_at),
    substr(v_sha, 1, 12),
    lpad(v_next_num::text, 4, '0')
  );

  INSERT INTO public.pcp_ingestion_attempts (
    ingestion_id, attempt_number, state,
    github_run_id, extracted_at,
    internal_path,
    reservation_token_hash, reservation_token_version,
    commit_deadline,
    last_upload_token_issued_at,
    token_may_remain_valid_until
  ) VALUES (
    v_ing.id, v_next_num, 'reserved',
    _github_run_id, _extracted_at,
    v_path,
    _reservation_token_hash, 1,
    v_deadline, now(), v_may_until
  ) RETURNING id INTO v_new_id;

  UPDATE public.pcp_ingestions
     SET current_attempt_id = v_new_id,
         status = 'active',
         updated_at = now()
   WHERE id = v_ing.id;

  RETURN jsonb_build_object(
    'attempt_id',                v_new_id,
    'reservation_token_version', 1,
    'commit_deadline',           v_deadline,
    'internal_path',             v_path,
    'mode',                      'new_attempt'
  );
END;
$$;

ALTER FUNCTION public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea) TO service_role;

-- =============================================================================
-- 10. RPC: pcp_commit_begin  (reserved -> uploaded + adquire lease)
-- =============================================================================
-- Recebe token BRUTO da reservation e novo token BRUTO do processing lease.
-- Idempotente: repetição com mesmos tokens/versão retorna snapshot.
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
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_att      public.pcp_ingestion_attempts%ROWTYPE;
  v_res_hash bytea;
  v_new_hash bytea;
  v_new_ver  integer;
  v_exp      timestamptz;
BEGIN
  IF _attempt_id IS NULL OR _reservation_token IS NULL
     OR _new_processing_lease_token IS NULL OR _holder IS NULL
     OR _lease_ttl IS NULL OR _lease_ttl <= interval '0' THEN
    RAISE EXCEPTION 'commit_begin_arg_invalid' USING ERRCODE='P0001';
  END IF;

  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;

  v_res_hash := public.pcp_hash_token('reservation:v1', _reservation_token);

  -- Caminho idempotente: já está em uploaded com os mesmos parâmetros.
  IF v_att.state = 'uploaded' THEN
    IF v_att.reservation_token_version <> _reservation_token_version
       OR NOT public.pcp_bytea_eq_ct(v_res_hash, v_att.reservation_token_hash) THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001';
    END IF;
    v_new_hash := public.pcp_hash_token('processing-lease:v1',
                                        _new_processing_lease_token);
    IF NOT public.pcp_bytea_eq_ct(v_new_hash, v_att.processing_lease_token_hash) THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001';
    END IF;
    RETURN jsonb_build_object(
      'attempt_id',       v_att.id,
      'lease_version',    v_att.processing_lease_version,
      'lease_expires_at', v_att.processing_lease_expires_at,
      'mode',             'replay'
    );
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
  IF NOT public.pcp_bytea_eq_ct(v_res_hash, v_att.reservation_token_hash) THEN
    RAISE EXCEPTION 'reservation_token_invalid' USING ERRCODE='P0001';
  END IF;

  v_new_hash := public.pcp_hash_token('processing-lease:v1',
                                      _new_processing_lease_token);
  v_new_ver  := coalesce(v_att.processing_lease_version, 0) + 1;
  v_exp      := now() + _lease_ttl;

  UPDATE public.pcp_ingestion_attempts
     SET state = 'uploaded',
         processing_lease_token_hash = v_new_hash,
         processing_lease_version    = v_new_ver,
         processing_lease_holder     = _holder,
         processing_lease_expires_at = v_exp,
         object_created_at           = coalesce(object_created_at, now()),
         updated_at                  = now()
   WHERE id = _attempt_id;

  RETURN jsonb_build_object(
    'attempt_id',       _attempt_id,
    'lease_version',    v_new_ver,
    'lease_expires_at', v_exp,
    'mode',             'commit'
  );
END;
$$;

ALTER FUNCTION public.pcp_commit_begin(uuid,text,integer,text,text,interval) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_commit_begin(uuid,text,integer,text,text,interval) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_commit_begin(uuid,text,integer,text,text,interval) TO service_role;

-- =============================================================================
-- 11. RPCs: pcp_lease_renew / pcp_lease_takeover
-- =============================================================================
CREATE OR REPLACE FUNCTION public.pcp_lease_renew(
  _attempt_id             uuid,
  _lease_token            text,
  _lease_version          integer,
  _holder                 text,
  _extend_by              interval
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_att  public.pcp_ingestion_attempts%ROWTYPE;
  v_hash bytea;
  v_exp  timestamptz;
BEGIN
  IF _extend_by IS NULL OR _extend_by <= interval '0' THEN
    RAISE EXCEPTION 'lease_renew_arg_invalid' USING ERRCODE='P0001';
  END IF;
  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;
  IF v_att.state NOT IN ('uploaded','processing') THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_expires_at IS NULL
     OR v_att.processing_lease_expires_at < now() THEN
    RAISE EXCEPTION 'lease_expired' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_version <> _lease_version THEN
    RAISE EXCEPTION 'lease_superseded' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_holder IS DISTINCT FROM _holder THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001';
  END IF;
  v_hash := public.pcp_hash_token('processing-lease:v1', _lease_token);
  IF NOT public.pcp_bytea_eq_ct(v_hash, v_att.processing_lease_token_hash) THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001';
  END IF;
  v_exp := now() + _extend_by;
  UPDATE public.pcp_ingestion_attempts
     SET processing_lease_expires_at = v_exp, updated_at = now()
   WHERE id = _attempt_id;
  RETURN jsonb_build_object(
    'attempt_id',       _attempt_id,
    'lease_version',    v_att.processing_lease_version,
    'lease_expires_at', v_exp,
    'mode',             'renew'
  );
END;
$$;

ALTER FUNCTION public.pcp_lease_renew(uuid,text,integer,text,interval) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_lease_renew(uuid,text,integer,text,interval) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_lease_renew(uuid,text,integer,text,interval) TO service_role;

-- Takeover: apenas após expiração. Emite nova versão + novo token bruto,
-- que é devolvido UMA vez. Executor antigo fica fenced (versão avança).
CREATE OR REPLACE FUNCTION public.pcp_lease_takeover(
  _attempt_id           uuid,
  _new_lease_token      text,
  _new_holder           text,
  _lease_ttl            interval
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_att      public.pcp_ingestion_attempts%ROWTYPE;
  v_new_hash bytea;
  v_new_ver  integer;
  v_exp      timestamptz;
BEGIN
  IF _lease_ttl IS NULL OR _lease_ttl <= interval '0' THEN
    RAISE EXCEPTION 'lease_takeover_arg_invalid' USING ERRCODE='P0001';
  END IF;
  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;
  IF v_att.state NOT IN ('uploaded','processing') THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_expires_at IS NULL
     OR v_att.processing_lease_expires_at >= now() THEN
    RAISE EXCEPTION 'lease_not_expired' USING ERRCODE='P0001';
  END IF;
  v_new_hash := public.pcp_hash_token('processing-lease:v1', _new_lease_token);
  v_new_ver  := coalesce(v_att.processing_lease_version, 0) + 1;
  v_exp      := now() + _lease_ttl;
  UPDATE public.pcp_ingestion_attempts
     SET processing_lease_token_hash = v_new_hash,
         processing_lease_version    = v_new_ver,
         processing_lease_holder     = _new_holder,
         processing_lease_expires_at = v_exp,
         updated_at                  = now()
   WHERE id = _attempt_id;
  RETURN jsonb_build_object(
    'attempt_id',       _attempt_id,
    'lease_version',    v_new_ver,
    'lease_expires_at', v_exp,
    'mode',             'takeover'
  );
END;
$$;

ALTER FUNCTION public.pcp_lease_takeover(uuid,text,text,interval) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_lease_takeover(uuid,text,text,interval) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_lease_takeover(uuid,text,text,interval) TO service_role;

-- =============================================================================
-- 12. RPC: pcp_open_import_batch_system  (uploaded -> processing + batch)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.pcp_open_import_batch_system(
  _attempt_id                 uuid,
  _processing_lease_token     text,
  _processing_lease_version   integer,
  _layout_version             text,
  _file_name                  text,
  _file_hash                  text,
  _total_rows                 integer
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_source constant text := 'connect';   -- code em data_sources
  v_att       public.pcp_ingestion_attempts%ROWTYPE;
  v_hash      bytea;
  v_batch_id  uuid;
  v_source_id uuid;
BEGIN
  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;

  -- Idempotência: mesmo attempt já com batch aberto
  IF v_att.import_batch_id IS NOT NULL THEN
    -- Autentica lease para replay não anônimo.
    IF v_att.processing_lease_version <> _processing_lease_version THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001';
    END IF;
    v_hash := public.pcp_hash_token('processing-lease:v1', _processing_lease_token);
    IF NOT public.pcp_bytea_eq_ct(v_hash, v_att.processing_lease_token_hash) THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001';
    END IF;
    RETURN v_att.import_batch_id;
  END IF;

  IF v_att.state <> 'uploaded' THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
      DETAIL = format('expected=uploaded actual=%s', v_att.state);
  END IF;
  IF v_att.processing_lease_expires_at IS NULL
     OR v_att.processing_lease_expires_at < now() THEN
    RAISE EXCEPTION 'lease_expired' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_version <> _processing_lease_version THEN
    RAISE EXCEPTION 'lease_superseded' USING ERRCODE='P0001';
  END IF;
  v_hash := public.pcp_hash_token('processing-lease:v1', _processing_lease_token);
  IF NOT public.pcp_bytea_eq_ct(v_hash, v_att.processing_lease_token_hash) THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001';
  END IF;

  SELECT id INTO v_source_id FROM public.data_sources
   WHERE code = v_source AND active = true;
  IF v_source_id IS NULL THEN
    RAISE EXCEPTION 'source_not_found' USING ERRCODE='P0001';
  END IF;

  INSERT INTO public.import_batches (
    data_source_id, layout_version, file_name, file_hash,
    imported_by, status, total_rows,
    actor_kind, origin, pcp_attempt_id
  ) VALUES (
    v_source_id, _layout_version, _file_name, _file_hash,
    NULL, 'running', coalesce(_total_rows, 0),
    'system', 'pcp-connect', _attempt_id
  ) RETURNING id INTO v_batch_id;

  UPDATE public.pcp_ingestion_attempts
     SET state           = 'processing',
         import_batch_id = v_batch_id,
         started_at      = coalesce(started_at, now()),
         updated_at      = now()
   WHERE id = _attempt_id;

  RETURN v_batch_id;
END;
$$;

ALTER FUNCTION public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,integer) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,integer) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,integer) TO service_role;

-- =============================================================================
-- 13. RPC: pcp_finalize  (D1 + E3 + item G)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.pcp_finalize(
  _attempt_id                   uuid,
  _processing_lease_token       text,
  _processing_lease_version     integer,
  _result                       text,   -- succeeded|failed_retryable|failed_terminal
  _counters                     jsonb,
  _integrity_cause              text,
  _integrity_facts              jsonb,
  _error_code                   text,
  _error_message                text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_att        public.pcp_ingestion_attempts%ROWTYPE;
  v_hash       bytea;
  v_counters   jsonb;
  v_facts      jsonb;
  v_cause      public.pcp_integrity_cause;
  v_digest     bytea;
  v_state      public.pcp_attempt_state;
  v_new_status public.pcp_ingestion_status;
  v_upd_batch  integer;
BEGIN
  IF _result NOT IN ('succeeded','failed_retryable','failed_terminal') THEN
    RAISE EXCEPTION 'invalid_result' USING ERRCODE='P0001';
  END IF;

  v_counters := public.pcp_normalize_counters(coalesce(_counters, '{}'::jsonb));
  v_facts    := public.pcp_normalize_integrity_facts(_integrity_facts);
  v_cause    := CASE WHEN _integrity_cause IS NULL OR _integrity_cause = ''
                     THEN NULL
                     ELSE _integrity_cause::public.pcp_integrity_cause END;

  v_digest := public.pcp_finalization_digest(
    _attempt_id, _result, v_counters, _integrity_cause, v_facts);

  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;

  v_hash := public.pcp_hash_token('processing-lease:v1',
                                  coalesce(_processing_lease_token, ''));

  -- Replay terminal (E3)
  IF v_att.state IN ('succeeded','failed_retryable','failed_terminal',
                     'expired','orphaned') THEN
    IF v_att.finalization_lease_token_hash IS NULL THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001';
    END IF;
    IF NOT public.pcp_bytea_eq_ct(v_hash, v_att.finalization_lease_token_hash)
       OR v_att.finalization_lease_version <> _processing_lease_version
       OR v_att.finalization_result <> _result
       OR NOT public.pcp_bytea_eq_ct(v_digest, v_att.finalization_payload_digest) THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001';
    END IF;
    RETURN jsonb_build_object(
      'attempt_id', v_att.id,
      'result',     v_att.finalization_result,
      'mode',       'replay'
    );
  END IF;

  -- Primeira finalização: exige lease vigente e batch coerente
  IF v_att.state NOT IN ('processing','uploaded') THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_expires_at IS NULL
     OR v_att.processing_lease_expires_at < now() THEN
    RAISE EXCEPTION 'lease_expired' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_version <> _processing_lease_version THEN
    RAISE EXCEPTION 'lease_superseded' USING ERRCODE='P0001';
  END IF;
  IF NOT public.pcp_bytea_eq_ct(v_hash, v_att.processing_lease_token_hash) THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001';
  END IF;

  -- 'uploaded' só permite finalização de FALHA (sem batch).
  IF v_att.state = 'uploaded' THEN
    IF _result = 'succeeded' THEN
      RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
        DETAIL = 'success_requires_processing';
    END IF;
    IF v_att.import_batch_id IS NOT NULL THEN
      RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
        DETAIL = 'batch_present_in_uploaded';
    END IF;
  END IF;

  -- 'processing' exige batch vinculado.
  IF v_att.state = 'processing' AND v_att.import_batch_id IS NULL THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
      DETAIL = 'processing_without_batch';
  END IF;

  v_state := _result::public.pcp_attempt_state;

  -- Fecha import_batch (exige exatamente uma linha afetada)
  IF v_att.import_batch_id IS NOT NULL THEN
    UPDATE public.import_batches
       SET status = CASE WHEN _result = 'succeeded' THEN 'success' ELSE 'error' END,
           finished_at = now(),
           imported_rows          = coalesce((v_counters->>'imported')::int, imported_rows),
           duplicates_ignored     = coalesce((v_counters->>'duplicatesIgnored')::int, duplicates_ignored),
           invalid_cod_discarded  = coalesce((v_counters->>'invalidCodDiscarded')::int, invalid_cod_discarded),
           invalid_rows_discarded = coalesce((v_counters->>'invalidRowsDiscarded')::int, invalid_rows_discarded),
           technicians_created    = coalesce((v_counters->>'techniciansCreated')::int, technicians_created),
           duration_ms            = coalesce((v_counters->>'durationMs')::int, duration_ms),
           error_message          = CASE WHEN _result <> 'succeeded'
                                         THEN coalesce(_error_message,
                                              'pcp_finalize:' || _result)
                                         ELSE NULL END,
           updated_at             = now()
     WHERE id = v_att.import_batch_id
       AND status = 'running';
    GET DIAGNOSTICS v_upd_batch = ROW_COUNT;
    IF v_upd_batch <> 1 THEN
      RAISE EXCEPTION 'batch_update_row_count_mismatch' USING ERRCODE='P0001';
    END IF;
  END IF;

  UPDATE public.pcp_ingestion_attempts
     SET state = v_state,
         finalization_lease_token_hash = v_att.processing_lease_token_hash,
         finalization_lease_version    = v_att.processing_lease_version,
         finalization_payload_digest   = v_digest,
         finalization_result           = _result,
         finalization_counters         = v_counters,
         finalization_completed_at     = now(),
         integrity_cause               = v_cause,
         integrity_facts               = v_facts,
         integrity_detected_at         = CASE WHEN v_cause IS NOT NULL
                                              THEN now() ELSE NULL END,
         error_code                    = _error_code,
         error_message                 = _error_message,
         finished_at                   = now(),
         updated_at                    = now()
   WHERE id = _attempt_id;

  v_new_status := CASE
    WHEN _result = 'succeeded'       THEN 'succeeded'::public.pcp_ingestion_status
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

ALTER FUNCTION public.pcp_finalize(uuid,text,integer,text,jsonb,text,jsonb,text,text) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_finalize(uuid,text,integer,text,jsonb,text,jsonb,text,text) FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_finalize(uuid,text,integer,text,jsonb,text,jsonb,text,text) TO service_role;

-- =============================================================================
-- 14. FK circular: pcp_ingestions.current_attempt_id
-- =============================================================================
ALTER TABLE public.pcp_ingestions
  ADD CONSTRAINT pcp_ingestions_current_attempt_fk
  FOREIGN KEY (current_attempt_id)
  REFERENCES public.pcp_ingestion_attempts(id)
  DEFERRABLE INITIALLY DEFERRED;

-- =============================================================================
-- ROLLBACK (documental — ordem inversa)
-- =============================================================================
-- BEGIN;
--   ALTER TABLE public.pcp_ingestions DROP CONSTRAINT pcp_ingestions_current_attempt_fk;
--   DROP FUNCTION public.pcp_finalize(uuid,text,integer,text,jsonb,text,jsonb,text,text);
--   DROP FUNCTION public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,integer);
--   DROP FUNCTION public.pcp_lease_takeover(uuid,text,text,interval);
--   DROP FUNCTION public.pcp_lease_renew(uuid,text,integer,text,interval);
--   DROP FUNCTION public.pcp_commit_begin(uuid,text,integer,text,text,interval);
--   DROP FUNCTION public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea);
--   DROP FUNCTION public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb);
--   DROP FUNCTION public.pcp_normalize_integrity_facts(jsonb);
--   DROP FUNCTION public.pcp_normalize_counters(jsonb);
--   DROP TRIGGER pcp_ingestions_current_attempt_chk ON public.pcp_ingestions;
--   DROP FUNCTION public.pcp_ingestions_check_current_attempt();
--   DROP INDEX public.import_batches_pcp_attempt_uk;
--   DROP POLICY import_batches_select_own_or_mgmt ON public.import_batches;
--   CREATE POLICY import_batches_select_own_or_mgmt ON public.import_batches
--     FOR SELECT TO authenticated
--     USING (public.is_management(auth.uid()) OR imported_by = auth.uid());
--   ALTER TABLE public.import_batches DROP CONSTRAINT import_batches_actor_shape_chk;
--   ALTER TABLE public.import_batches
--     DROP COLUMN pcp_attempt_id, DROP COLUMN origin, DROP COLUMN actor_kind;
--   -- Requer ausência de linhas com imported_by NULL antes de restaurar NOT NULL.
--   ALTER TABLE public.import_batches ALTER COLUMN imported_by SET NOT NULL;
--   DROP TABLE public.pcp_ingestion_attempts;
--   DROP TABLE public.pcp_ingestions;
--   DROP FUNCTION public.pcp_norm_extracted_at(timestamptz);
--   DROP FUNCTION public.pcp_bytea_eq_ct(bytea,bytea);
--   DROP FUNCTION public.pcp_hash_token(text,text);
--   DROP TYPE public.pcp_integrity_cause;
--   DROP TYPE public.pcp_attempt_state;
--   DROP TYPE public.pcp_ingestion_status;
-- COMMIT;
