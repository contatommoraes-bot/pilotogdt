-- =============================================================================
-- F1-migration-draft-r3.1.sql
-- STATUS: RASCUNHO DOCUMENTAL (Turno B.1). NÃO deve ser aplicado por nenhum
-- mecanismo automático. F1-EXEC não autorizada. Nenhum DDL/DML foi executado.
--
-- Substitui integralmente a versão do Turno B. Autossuficiente.
--
-- Baseline normativa congelada:
--   * F0-4-pre-f1-architectural-decisions-r1.md (APROVADO)
--   * F1-technical-plan-r2-final.md (APROVADO com erratas E1..E6)
--   * F1-schema-preflight-r3.1.md (Turno A.4.1 APROVADO com erratas
--     editoriais NÃO bloqueantes)
--   * Todos os itens 1..8 da instrução "TURNO B.1 — F1-DOC SQL r3.1".
--
-- Todo o pacote principal está envolvido em BEGIN;...COMMIT;. Qualquer
-- falha desfaz tudo. O ROLLBACK completo aparece EXATAMENTE UMA VEZ,
-- executável, delimitado pelos marcadores literais (ver §15) consumidos
-- por extração mecânica no T29 do Turno C.
--
-- Item 7 (B.1): nenhuma dependência de pgcrypto. Todo hashing SHA-256
-- usa pg_catalog.sha256(pg_catalog.convert_to(..., 'UTF8')). Nenhum
-- CREATE/DROP EXTENSION neste pacote.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 0. Convenções globais
-- -----------------------------------------------------------------------------
-- * Toda RPC é SECURITY DEFINER, owner = postgres,
--   search_path = pg_catalog, public, pg_temp.
-- * As 4 funções de constraint trigger são SECURITY DEFINER, owner = postgres,
--   search_path = pg_catalog, public, pg_temp, e têm EXECUTE REVOGADO de
--   PUBLIC/anon/authenticated/service_role (item 1 B.1). São invocadas
--   exclusivamente pelos triggers criados pelo owner (postgres), garantindo
--   que o fluxo humano legado (executado como authenticated) alcance
--   SET CONSTRAINTS ALL IMMEDIATE e COMMIT sem "permission denied" nas
--   tabelas pcp_*.
-- * REVOKE EXECUTE de PUBLIC/anon/authenticated; GRANT EXECUTE só a
--   service_role para as RPCs e helpers utilitários.
-- * source é fixado dentro das RPCs como 'pcp-connect' (metadados) e
--   'connect' (lookup em public.data_sources).
-- * Hashes de token usam pcp_hash_token() com separação de domínio
--   'reservation:v1' | 'processing-lease:v1' | 'finalization-lease:v1'.
-- * Erros são levantados via RAISE EXCEPTION com MESSAGE = <código neutro>.
--
-- Constantes de janela (item 7 do preflight r3.1):
--   PCP_UPLOAD_TOKEN_TTL := 2 horas   -- emitido pelo Storage do PROJ-GDT
--   PCP_COMMIT_DEADLINE  := 15 min
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. ENUMs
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

CREATE TYPE public.pcp_error_code AS ENUM (
  'transient_storage_error',
  'transient_worker_error',
  'transient_dependency_timeout',
  'content_integrity_conflict',
  'schema_validation_failed',
  'invariant_violated',
  'unrecoverable_processing_error'
);

-- -----------------------------------------------------------------------------
-- 2. Helpers: hash com separação de domínio e comparação em tempo constante
--    (item 7 B.1: sha256 nativo, sem pgcrypto)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pcp_hash_token(
  _domain text,
  _token  text
) RETURNS bytea
LANGUAGE sql
IMMUTABLE
STRICT
SET search_path = pg_catalog, public, pg_temp
AS $$
  SELECT pg_catalog.sha256(pg_catalog.convert_to(_domain || '|' || _token, 'UTF8'));
$$;
ALTER FUNCTION public.pcp_hash_token(text,text) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_hash_token(text,text)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_hash_token(text,text) TO service_role;

CREATE OR REPLACE FUNCTION public.pcp_bytea_eq_ct(_a bytea, _b bytea)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  la int := coalesce(octet_length(_a), 0);
  lb int := coalesce(octet_length(_b), 0);
  n  int := GREATEST(la, lb, 32);
  acc int := (la # lb);
  i  int;
  ba int;
  bb int;
BEGIN
  IF _a IS NULL OR _b IS NULL THEN
    FOR i IN 0 .. n - 1 LOOP acc := acc | 0; END LOOP;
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
REVOKE EXECUTE ON FUNCTION public.pcp_bytea_eq_ct(bytea,bytea)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_bytea_eq_ct(bytea,bytea) TO service_role;

CREATE OR REPLACE FUNCTION public.pcp_norm_extracted_at(_ts timestamptz)
RETURNS text
LANGUAGE sql IMMUTABLE STRICT
SET search_path = pg_catalog, public, pg_temp
AS $$
  SELECT to_char(_ts AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MISS"Z"');
$$;
ALTER FUNCTION public.pcp_norm_extracted_at(timestamptz) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_norm_extracted_at(timestamptz)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_norm_extracted_at(timestamptz)
  TO service_role;

CREATE OR REPLACE FUNCTION public.pcp_error_message_for(
  _result text, _code public.pcp_error_code
) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
  SELECT format('pcp_finalize:%s:%s', _result, _code::text);
$$;
ALTER FUNCTION public.pcp_error_message_for(text, public.pcp_error_code)
  OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_error_message_for(text, public.pcp_error_code)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_error_message_for(text, public.pcp_error_code)
  TO service_role;

-- -----------------------------------------------------------------------------
-- 3. Tabela: pcp_ingestions
-- -----------------------------------------------------------------------------
CREATE TABLE public.pcp_ingestions (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source                text NOT NULL CHECK (source = 'pcp-connect'),
  sha256                text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  size_bytes            bigint NOT NULL CHECK (size_bytes > 0),
  row_count             integer NOT NULL CHECK (row_count >= 0),
  reference_date        date NOT NULL,
  status                public.pcp_ingestion_status NOT NULL DEFAULT 'active',
  current_attempt_id    uuid,
  succeeded_attempt_id  uuid,
  first_attempt_at      timestamptz NOT NULL DEFAULT now(),
  succeeded_at          timestamptz,
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT pcp_ingestions_source_sha_uk UNIQUE (source, sha256),
  CONSTRAINT pcp_ingestions_succeeded_shape_chk CHECK (
    (status <> 'succeeded' AND succeeded_at IS NULL AND succeeded_attempt_id IS NULL)
    OR
    (status = 'succeeded' AND succeeded_at IS NOT NULL AND succeeded_attempt_id IS NOT NULL)
  )
);

REVOKE ALL ON public.pcp_ingestions FROM PUBLIC, anon, authenticated;
GRANT ALL  ON public.pcp_ingestions TO service_role;
ALTER TABLE public.pcp_ingestions ENABLE ROW LEVEL SECURITY;

-- -----------------------------------------------------------------------------
-- 4. Tabela: pcp_ingestion_attempts
-- -----------------------------------------------------------------------------
CREATE TABLE public.pcp_ingestion_attempts (
  id                              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ingestion_id                    uuid NOT NULL
    REFERENCES public.pcp_ingestions(id) ON DELETE RESTRICT,
  attempt_number                  integer NOT NULL CHECK (attempt_number >= 1),
  state                           public.pcp_attempt_state NOT NULL DEFAULT 'reserved',

  github_run_id                   text NOT NULL,
  extracted_at                    timestamptz NOT NULL,

  internal_path                   text NOT NULL,
  object_created_at               timestamptz,

  reservation_token_hash          bytea NOT NULL,
  reservation_token_version       integer NOT NULL DEFAULT 1
                                    CHECK (reservation_token_version >= 1),
  reservation_created_at          timestamptz NOT NULL DEFAULT now(),
  commit_deadline                 timestamptz NOT NULL,
  last_upload_token_issued_at     timestamptz NOT NULL DEFAULT now(),
  token_may_remain_valid_until    timestamptz NOT NULL,

  processing_lease_token_hash     bytea,
  processing_lease_version        integer,
  processing_lease_holder         text,
  processing_lease_expires_at     timestamptz,
  processing_lease_ttl_snapshot   interval,

  open_layout_version             text,
  open_file_name                  text,
  open_file_hash                  text,
  open_total_rows                 integer,
  open_lease_holder               text,
  open_lease_version              integer,

  finalization_lease_token_hash   bytea,
  finalization_lease_version      integer,
  finalization_lease_holder       text,
  finalization_payload_digest     bytea,
  finalization_result             text
    CHECK (finalization_result IS NULL OR finalization_result IN
      ('succeeded','failed_retryable','failed_terminal')),
  finalization_counters           jsonb,
  finalization_error_code         public.pcp_error_code,
  finalization_completed_at       timestamptz,

  integrity_cause                 public.pcp_integrity_cause,
  integrity_facts                 jsonb,
  integrity_detected_at           timestamptz,

  import_batch_id                 uuid REFERENCES public.import_batches(id)
                                    ON DELETE RESTRICT,

  started_at                      timestamptz,
  finished_at                     timestamptz,

  created_at                      timestamptz NOT NULL DEFAULT now(),
  updated_at                      timestamptz NOT NULL DEFAULT now(),

  CONSTRAINT pcp_attempts_lease_pair_consistency CHECK (
    (processing_lease_token_hash IS NULL
      AND processing_lease_version IS NULL
      AND processing_lease_holder IS NULL
      AND processing_lease_expires_at IS NULL
      AND processing_lease_ttl_snapshot IS NULL)
    OR
    (processing_lease_token_hash IS NOT NULL
      AND processing_lease_version IS NOT NULL
      AND processing_lease_holder IS NOT NULL
      AND processing_lease_expires_at IS NOT NULL
      AND processing_lease_ttl_snapshot IS NOT NULL)
  ),
  CONSTRAINT pcp_attempts_final_pair_consistency CHECK (
    (finalization_lease_token_hash IS NULL
      AND finalization_lease_version IS NULL
      AND finalization_lease_holder IS NULL
      AND finalization_payload_digest IS NULL
      AND finalization_result IS NULL
      AND finalization_completed_at IS NULL)
    OR
    (finalization_lease_token_hash IS NOT NULL
      AND finalization_lease_version IS NOT NULL
      AND finalization_lease_holder IS NOT NULL
      AND finalization_payload_digest IS NOT NULL
      AND finalization_result IS NOT NULL
      AND finalization_completed_at IS NOT NULL)
  ),
  CONSTRAINT pcp_attempts_integrity_pair_chk CHECK (
    (integrity_cause IS NULL AND integrity_facts IS NULL
      AND integrity_detected_at IS NULL)
    OR
    (integrity_cause IS NOT NULL AND integrity_facts IS NOT NULL
      AND integrity_detected_at IS NOT NULL)
  ),
  -- Item 4 (B.2): constraint apenas garante que o cast enum jamais
  -- represente string vazia. A whitelist de valores textuais é
  -- validada em pcp_finalize antes do cast; aqui apenas defendemos
  -- a coluna contra valores degenerados sem duplicar o enum.
  CONSTRAINT pcp_attempts_integrity_cause_nonempty_chk CHECK (
    integrity_cause IS NULL
    OR integrity_cause::text <> ''
  ),
  CONSTRAINT pcp_attempts_integrity_terminal_chk CHECK (
    integrity_cause IS NULL
    OR finalization_result = 'failed_terminal'
  ),
  CONSTRAINT pcp_attempts_error_code_shape_chk CHECK (
    (finalization_result IS NULL AND finalization_error_code IS NULL)
    OR (finalization_result = 'succeeded' AND finalization_error_code IS NULL)
    OR (finalization_result = 'failed_retryable' AND finalization_error_code IN
        ('transient_storage_error','transient_worker_error',
         'transient_dependency_timeout'))
    OR (finalization_result = 'failed_terminal' AND finalization_error_code IN
        ('content_integrity_conflict','schema_validation_failed',
         'invariant_violated','unrecoverable_processing_error'))
  ),
  -- Item 3 (B.1): quando import_batch_id NOT NULL, TODOS os campos de
  -- snapshot open_* são obrigatórios (layout_version, file_name,
  -- file_hash, total_rows, lease_holder, lease_version).
  CONSTRAINT pcp_attempts_open_snapshot_chk CHECK (
    (import_batch_id IS NULL
      AND open_layout_version IS NULL AND open_file_name IS NULL
      AND open_file_hash IS NULL AND open_total_rows IS NULL
      AND open_lease_holder IS NULL AND open_lease_version IS NULL)
    OR
    (import_batch_id IS NOT NULL
      AND open_layout_version IS NOT NULL
      AND open_file_name     IS NOT NULL
      AND open_file_hash     IS NOT NULL
      AND open_total_rows    IS NOT NULL
      AND open_total_rows >= 0
      AND open_lease_holder  IS NOT NULL
      AND open_lease_version IS NOT NULL)
  ),
  CONSTRAINT pcp_attempts_finalization_fields_gated_chk CHECK (
    finalization_completed_at IS NOT NULL
    OR (finalization_counters IS NULL
        AND finalization_error_code IS NULL
        AND integrity_cause IS NULL
        AND integrity_facts IS NULL
        AND integrity_detected_at IS NULL
        AND finalization_result IS NULL)
  ),
  CONSTRAINT pcp_attempts_content_conflict_needs_cause_chk CHECK (
    finalization_error_code IS DISTINCT FROM 'content_integrity_conflict'
    OR (integrity_cause IS NOT NULL AND integrity_facts IS NOT NULL)
  )
);

CREATE UNIQUE INDEX pcp_attempts_github_run_uk
  ON public.pcp_ingestion_attempts (ingestion_id, github_run_id);

CREATE UNIQUE INDEX pcp_attempts_number_uk
  ON public.pcp_ingestion_attempts (ingestion_id, attempt_number);

CREATE INDEX pcp_attempts_ingestion_state_idx
  ON public.pcp_ingestion_attempts (ingestion_id, state);

CREATE UNIQUE INDEX pcp_attempts_one_open_per_ingestion_uk
  ON public.pcp_ingestion_attempts (ingestion_id)
  WHERE state IN ('reserved','uploaded','processing');

CREATE UNIQUE INDEX pcp_attempts_one_batch_uk
  ON public.pcp_ingestion_attempts (import_batch_id)
  WHERE import_batch_id IS NOT NULL;

REVOKE ALL ON public.pcp_ingestion_attempts FROM PUBLIC, anon, authenticated;
GRANT ALL  ON public.pcp_ingestion_attempts TO service_role;
ALTER TABLE public.pcp_ingestion_attempts ENABLE ROW LEVEL SECURITY;

-- -----------------------------------------------------------------------------
-- 5. Constraint triggers de current/succeeded_attempt (item 1 B.1: SECURITY
--    DEFINER + REVOKE de todas as roles; nenhum GRANT EXECUTE direto).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pcp_ingestions_check_current_attempt()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_ing uuid;
BEGIN
  IF NEW.current_attempt_id IS NULL THEN RETURN NEW; END IF;
  SELECT ingestion_id INTO v_ing
    FROM public.pcp_ingestion_attempts
   WHERE id = NEW.current_attempt_id;
  IF v_ing IS NULL THEN
    RAISE EXCEPTION 'current_attempt_not_found' USING ERRCODE='P0001';
  END IF;
  IF v_ing <> NEW.id THEN
    RAISE EXCEPTION 'current_attempt_ingestion_mismatch' USING ERRCODE='P0001';
  END IF;
  RETURN NEW;
END; $$;
ALTER FUNCTION public.pcp_ingestions_check_current_attempt() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.pcp_ingestions_check_current_attempt() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.pcp_ingestions_check_current_attempt() FROM anon;
REVOKE ALL ON FUNCTION public.pcp_ingestions_check_current_attempt() FROM authenticated;
REVOKE ALL ON FUNCTION public.pcp_ingestions_check_current_attempt() FROM service_role;

CREATE CONSTRAINT TRIGGER pcp_ingestions_current_attempt_chk
  AFTER INSERT OR UPDATE OF current_attempt_id
  ON public.pcp_ingestions
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION public.pcp_ingestions_check_current_attempt();

CREATE OR REPLACE FUNCTION public.pcp_ingestions_check_succeeded_attempt()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_ing uuid; v_state public.pcp_attempt_state;
BEGIN
  IF NEW.succeeded_attempt_id IS NULL THEN RETURN NEW; END IF;
  SELECT ingestion_id, state INTO v_ing, v_state
    FROM public.pcp_ingestion_attempts
   WHERE id = NEW.succeeded_attempt_id;
  IF v_ing IS NULL THEN
    RAISE EXCEPTION 'succeeded_attempt_not_found' USING ERRCODE='P0001';
  END IF;
  IF v_ing <> NEW.id THEN
    RAISE EXCEPTION 'succeeded_attempt_ingestion_mismatch' USING ERRCODE='P0001';
  END IF;
  IF v_state <> 'succeeded' THEN
    RAISE EXCEPTION 'succeeded_attempt_not_succeeded' USING ERRCODE='P0001';
  END IF;
  RETURN NEW;
END; $$;
ALTER FUNCTION public.pcp_ingestions_check_succeeded_attempt() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.pcp_ingestions_check_succeeded_attempt() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.pcp_ingestions_check_succeeded_attempt() FROM anon;
REVOKE ALL ON FUNCTION public.pcp_ingestions_check_succeeded_attempt() FROM authenticated;
REVOKE ALL ON FUNCTION public.pcp_ingestions_check_succeeded_attempt() FROM service_role;

CREATE CONSTRAINT TRIGGER pcp_ingestions_succeeded_attempt_chk
  AFTER INSERT OR UPDATE OF succeeded_attempt_id
  ON public.pcp_ingestions
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION public.pcp_ingestions_check_succeeded_attempt();

-- -----------------------------------------------------------------------------
-- 6. ALTER TABLE import_batches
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

CREATE UNIQUE INDEX import_batches_pcp_attempt_uk
  ON public.import_batches (pcp_attempt_id)
  WHERE pcp_attempt_id IS NOT NULL;

DROP POLICY IF EXISTS import_batches_select_own_or_mgmt
  ON public.import_batches;
CREATE POLICY import_batches_select_own_or_mgmt
  ON public.import_batches FOR SELECT
  TO authenticated
  USING (
    public.is_management(auth.uid())
    OR (actor_kind = 'user' AND imported_by = auth.uid())
  );

-- ACL mínima F1 (corrige a ACL ampla pré-F1). Item 5 (B.1): revoga
-- também os privilégios de sandbox_exec, quando a role existir.
REVOKE ALL ON public.import_batches FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.import_batches TO authenticated;
GRANT ALL    ON public.import_batches TO service_role;
DO $do$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'sandbox_exec') THEN
    EXECUTE 'REVOKE ALL ON public.import_batches FROM sandbox_exec';
  END IF;
END $do$;

-- -----------------------------------------------------------------------------
-- 7. CONSTRAINT TRIGGERs: espelho attempt.import_batch_id ↔ batch.pcp_attempt_id
--    (item 1 B.1: SECURITY DEFINER + REVOKE de todas as roles)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pcp_check_attempt_batch_mirror()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_batch_attempt uuid;
  v_reverse_batch uuid;
BEGIN
  SELECT id INTO v_reverse_batch
    FROM public.import_batches
   WHERE pcp_attempt_id = NEW.id;

  IF NEW.import_batch_id IS NULL THEN
    IF v_reverse_batch IS NOT NULL THEN
      RAISE EXCEPTION 'attempt_batch_mirror_mismatch' USING ERRCODE='P0001',
        DETAIL='attempt_null_but_batch_still_points';
    END IF;
    RETURN NEW;
  END IF;

  SELECT pcp_attempt_id INTO v_batch_attempt
    FROM public.import_batches WHERE id = NEW.import_batch_id;
  IF v_batch_attempt IS DISTINCT FROM NEW.id THEN
    RAISE EXCEPTION 'attempt_batch_mirror_mismatch' USING ERRCODE='P0001',
      DETAIL='batch_pointed_does_not_point_back';
  END IF;

  IF v_reverse_batch IS DISTINCT FROM NEW.import_batch_id THEN
    RAISE EXCEPTION 'attempt_batch_mirror_mismatch' USING ERRCODE='P0001',
      DETAIL='another_batch_still_points';
  END IF;

  RETURN NEW;
END; $$;
ALTER FUNCTION public.pcp_check_attempt_batch_mirror() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.pcp_check_attempt_batch_mirror() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.pcp_check_attempt_batch_mirror() FROM anon;
REVOKE ALL ON FUNCTION public.pcp_check_attempt_batch_mirror() FROM authenticated;
REVOKE ALL ON FUNCTION public.pcp_check_attempt_batch_mirror() FROM service_role;

CREATE CONSTRAINT TRIGGER pcp_attempt_batch_mirror_chk
  AFTER INSERT OR UPDATE OF import_batch_id
  ON public.pcp_ingestion_attempts
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION public.pcp_check_attempt_batch_mirror();

CREATE OR REPLACE FUNCTION public.pcp_check_batch_attempt_mirror()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_att_batch       uuid;
  v_reverse_attempt uuid;
BEGIN
  SELECT id INTO v_reverse_attempt
    FROM public.pcp_ingestion_attempts
   WHERE import_batch_id = NEW.id;

  IF NEW.pcp_attempt_id IS NULL THEN
    IF v_reverse_attempt IS NOT NULL THEN
      RAISE EXCEPTION 'batch_attempt_mirror_mismatch' USING ERRCODE='P0001',
        DETAIL='batch_null_but_attempt_still_points';
    END IF;
    RETURN NEW;
  END IF;

  SELECT import_batch_id INTO v_att_batch
    FROM public.pcp_ingestion_attempts WHERE id = NEW.pcp_attempt_id;
  IF v_att_batch IS DISTINCT FROM NEW.id THEN
    RAISE EXCEPTION 'batch_attempt_mirror_mismatch' USING ERRCODE='P0001',
      DETAIL='attempt_pointed_does_not_point_back';
  END IF;

  IF v_reverse_attempt IS DISTINCT FROM NEW.pcp_attempt_id THEN
    RAISE EXCEPTION 'batch_attempt_mirror_mismatch' USING ERRCODE='P0001',
      DETAIL='another_attempt_still_points';
  END IF;

  RETURN NEW;
END; $$;
ALTER FUNCTION public.pcp_check_batch_attempt_mirror() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.pcp_check_batch_attempt_mirror() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.pcp_check_batch_attempt_mirror() FROM anon;
REVOKE ALL ON FUNCTION public.pcp_check_batch_attempt_mirror() FROM authenticated;
REVOKE ALL ON FUNCTION public.pcp_check_batch_attempt_mirror() FROM service_role;

CREATE CONSTRAINT TRIGGER pcp_batch_attempt_mirror_chk
  AFTER INSERT OR UPDATE OF pcp_attempt_id
  ON public.import_batches
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION public.pcp_check_batch_attempt_mirror();

-- -----------------------------------------------------------------------------
-- 8. Helpers de normalização/digest
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pcp_json_to_uint32(_v jsonb, _neg_ok boolean)
RETURNS bigint
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  nv    numeric;
  int_max constant bigint := 2147483647;
  int_min constant bigint := -2147483648;
BEGIN
  IF _v IS NULL OR jsonb_typeof(_v) IS DISTINCT FROM 'number' THEN
    RAISE EXCEPTION 'non_numeric' USING ERRCODE='P0001';
  END IF;
  BEGIN
    nv := (_v#>>'{}')::numeric;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'non_numeric' USING ERRCODE='P0001';
  END;
  IF nv <> trunc(nv) THEN
    RAISE EXCEPTION 'fractional' USING ERRCODE='P0001';
  END IF;
  IF NOT _neg_ok AND nv < 0 THEN
    RAISE EXCEPTION 'negative' USING ERRCODE='P0001';
  END IF;
  IF nv > int_max OR nv < int_min THEN
    RAISE EXCEPTION 'exceeds_int32' USING ERRCODE='P0001';
  END IF;
  RETURN nv::bigint;
END; $$;
ALTER FUNCTION public.pcp_json_to_uint32(jsonb,boolean) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_json_to_uint32(jsonb,boolean)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_json_to_uint32(jsonb,boolean)
  TO service_role;

CREATE OR REPLACE FUNCTION public.pcp_normalize_counters(
  _c jsonb, _result text
) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  allowed text[] := ARRAY['imported','duplicatesIgnored',
    'invalidCodDiscarded','invalidRowsDiscarded',
    'techniciansCreated','durationMs','totalRows'];
  required_succ text[] := ARRAY['imported','duplicatesIgnored',
    'invalidCodDiscarded','invalidRowsDiscarded','totalRows'];
  k text; v jsonb; n bigint;
  out_j jsonb := '{}'::jsonb;
  v_total bigint; v_sum bigint := 0;
  key_req text;
BEGIN
  IF _c IS NULL OR jsonb_typeof(_c) <> 'object' THEN
    RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
      DETAIL='not_object';
  END IF;
  FOR k, v IN SELECT * FROM jsonb_each(_c) LOOP
    IF NOT (k = ANY(allowed)) THEN
      RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
        DETAIL='unknown_key';
    END IF;
    BEGIN
      n := public.pcp_json_to_uint32(v, false);
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
        DETAIL = SQLERRM;
    END;
    out_j := out_j || jsonb_build_object(k, to_jsonb(n));
    IF k IN ('imported','duplicatesIgnored',
             'invalidCodDiscarded','invalidRowsDiscarded') THEN
      v_sum := v_sum + n;
    END IF;
  END LOOP;

  IF _result = 'succeeded' THEN
    FOREACH key_req IN ARRAY required_succ LOOP
      IF NOT (out_j ? key_req) THEN
        RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
          DETAIL='missing_'||key_req;
      END IF;
    END LOOP;
    v_total := (out_j->>'totalRows')::bigint;
    IF v_sum IS DISTINCT FROM v_total THEN
      RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
        DETAIL='sum_mismatch_total';
    END IF;
  ELSIF out_j ? 'totalRows' THEN
    v_total := (out_j->>'totalRows')::bigint;
    IF v_sum > v_total THEN
      RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
        DETAIL='sum_exceeds_total';
    END IF;
  END IF;

  RETURN out_j;
END; $$;
ALTER FUNCTION public.pcp_normalize_counters(jsonb, text) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_normalize_counters(jsonb, text)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_normalize_counters(jsonb, text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.pcp_normalize_integrity_facts(_f jsonb)
RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE k text; v jsonb; out_j jsonb := '{}'::jsonb; n bigint;
BEGIN
  IF _f IS NULL THEN RETURN NULL; END IF;
  IF jsonb_typeof(_f) <> 'object' THEN
    RAISE EXCEPTION 'integrity_facts_rejected' USING ERRCODE='P0001',
      DETAIL='not_object';
  END IF;
  FOR k, v IN SELECT * FROM jsonb_each(_f) LOOP
    IF k IN ('sha_expected_present','object_exists',
             'size_matches','row_count_matches') THEN
      IF jsonb_typeof(v) <> 'boolean' THEN
        RAISE EXCEPTION 'integrity_facts_rejected' USING ERRCODE='P0001',
          DETAIL='non_boolean';
      END IF;
      out_j := out_j || jsonb_build_object(k, v);
    ELSIF k IN ('reservation_token_version','processing_lease_version') THEN
      BEGIN
        n := public.pcp_json_to_uint32(v, false);
      EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION 'integrity_facts_rejected' USING ERRCODE='P0001',
          DETAIL = SQLERRM;
      END;
      out_j := out_j || jsonb_build_object(k, to_jsonb(n));
    ELSE
      RAISE EXCEPTION 'integrity_facts_rejected' USING ERRCODE='P0001',
        DETAIL='unknown_key';
    END IF;
  END LOOP;
  RETURN out_j;
END; $$;
ALTER FUNCTION public.pcp_normalize_integrity_facts(jsonb) OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_normalize_integrity_facts(jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_normalize_integrity_facts(jsonb)
  TO service_role;

CREATE OR REPLACE FUNCTION public.pcp_finalization_digest(
  _attempt_id       uuid,
  _result           text,
  _counters_norm    jsonb,
  _integrity_cause  text,
  _facts_norm       jsonb,
  _error_code       text
) RETURNS bytea
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, public, pg_temp
AS $$
  -- Item 7 (B.1): sha256 nativo (sem pgcrypto).
  SELECT pg_catalog.sha256(pg_catalog.convert_to(
    jsonb_build_object(
      'attempt_id',      _attempt_id,
      'result',          _result,
      'counters',        coalesce(_counters_norm, '{}'::jsonb),
      'integrity_cause', coalesce(_integrity_cause, ''),
      'integrity_facts', coalesce(_facts_norm, 'null'::jsonb),
      'error_code',      coalesce(_error_code, '')
    )::text, 'UTF8'));
$$;
ALTER FUNCTION public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb,text)
  OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb,text)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb,text)
  TO service_role;

-- =============================================================================
-- 9. RPC: pcp_prepare  (item 1 da r3 — metadados ANTES de duplicate)
-- =============================================================================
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
  v_ttl constant interval := interval '2 hours';
  v_commit constant interval := interval '15 minutes';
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
     OR _github_run_id IS NULL OR btrim(_github_run_id) = ''
     OR _reservation_token_hash IS NULL
     OR octet_length(_reservation_token_hash) <> 32 THEN
    RAISE EXCEPTION 'prepare_arg_invalid' USING ERRCODE='P0001';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended(v_source || ':' || v_sha, 0)
  );

  SELECT * INTO v_ing
    FROM public.pcp_ingestions
   WHERE source = v_source AND sha256 = v_sha
   FOR UPDATE;

  v_deadline  := now() + v_commit;
  v_may_until := now() + v_ttl;

  IF FOUND THEN
    IF v_ing.size_bytes IS DISTINCT FROM _size_bytes
       OR v_ing.row_count IS DISTINCT FROM _row_count
       OR v_ing.reference_date IS DISTINCT FROM _reference_date THEN
      RAISE EXCEPTION 'content_metadata_conflict' USING ERRCODE='P0001';
    END IF;

    IF v_ing.status = 'succeeded' THEN
      RETURN jsonb_build_object(
        'resolution',            'duplicate',
        'ingestion_id',          v_ing.id,
        'succeeded_attempt_id',  v_ing.succeeded_attempt_id,
        'current_attempt_id',    v_ing.current_attempt_id,
        'succeeded_at',          v_ing.succeeded_at
      );
    END IF;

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
        'resolution',                'replay',
        'ingestion_id',              v_ing.id,
        'attempt_id',                v_att.id,
        'reservation_token_version', v_att.reservation_token_version,
        'commit_deadline',           v_att.commit_deadline,
        'token_may_remain_valid_until', v_att.token_may_remain_valid_until,
        'internal_path',             v_att.internal_path
      );
    END IF;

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
    'resolution',                CASE WHEN v_next_num = 1 THEN 'new_ingestion'
                                      ELSE 'new_attempt' END,
    'ingestion_id',              v_ing.id,
    'attempt_id',                v_new_id,
    'reservation_token_version', 1,
    'commit_deadline',           v_deadline,
    'token_may_remain_valid_until', v_may_until,
    'internal_path',             v_path
  );
END; $$;
ALTER FUNCTION public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea)
  OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea)
  TO service_role;

-- =============================================================================
-- 10. RPC: pcp_commit_begin
--     Item 2 (B.1): validação completa de args + IS DISTINCT FROM em versões.
--     Item 3 (B.1): no replay, lease expirado NÃO retorna mode='replay';
--     retorna lease_expired.
-- =============================================================================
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
  IF _attempt_id IS NULL
     OR _reservation_token IS NULL OR btrim(_reservation_token) = ''
     OR _reservation_token_version IS NULL OR _reservation_token_version < 1
     OR _new_processing_lease_token IS NULL OR btrim(_new_processing_lease_token) = ''
     OR _holder IS NULL OR btrim(_holder) = ''
     OR _lease_ttl IS NULL OR _lease_ttl <= interval '0' THEN
    RAISE EXCEPTION 'commit_begin_arg_invalid' USING ERRCODE='P0001';
  END IF;

  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;

  v_res_hash := public.pcp_hash_token('reservation:v1', _reservation_token);

  IF v_att.state = 'uploaded' THEN
    -- Item 3 (B.1): rejeita replay se lease vigente já expirou.
    IF v_att.processing_lease_expires_at IS NULL
       OR v_att.processing_lease_expires_at < now() THEN
      RAISE EXCEPTION 'lease_expired' USING ERRCODE='P0001';
    END IF;

    IF v_att.reservation_token_version IS DISTINCT FROM _reservation_token_version
       OR NOT public.pcp_bytea_eq_ct(v_res_hash, v_att.reservation_token_hash) THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001';
    END IF;
    v_new_hash := public.pcp_hash_token('processing-lease:v1',
                                        _new_processing_lease_token);
    IF NOT public.pcp_bytea_eq_ct(v_new_hash, v_att.processing_lease_token_hash) THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001',
        DETAIL='lease_token';
    END IF;
    IF v_att.processing_lease_holder IS DISTINCT FROM _holder THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001',
        DETAIL='holder_mismatch';
    END IF;
    IF v_att.processing_lease_ttl_snapshot IS DISTINCT FROM _lease_ttl THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001',
        DETAIL='lease_ttl_mismatch';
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
  IF v_att.reservation_token_version IS DISTINCT FROM _reservation_token_version THEN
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
         processing_lease_ttl_snapshot = _lease_ttl,
         object_created_at           = coalesce(object_created_at, now()),
         updated_at                  = now()
   WHERE id = _attempt_id;

  RETURN jsonb_build_object(
    'attempt_id',       _attempt_id,
    'lease_version',    v_new_ver,
    'lease_expires_at', v_exp,
    'mode',             'commit'
  );
END; $$;
ALTER FUNCTION public.pcp_commit_begin(uuid,text,integer,text,text,interval)
  OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_commit_begin(uuid,text,integer,text,text,interval)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_commit_begin(uuid,text,integer,text,text,interval)
  TO service_role;

-- =============================================================================
-- 11. RPCs: pcp_lease_renew / pcp_lease_takeover
--     Item 2 (B.1): validação completa de argumentos + IS DISTINCT FROM.
-- =============================================================================
CREATE OR REPLACE FUNCTION public.pcp_lease_renew(
  _attempt_id             uuid,
  _lease_token            text,
  _lease_version          integer,
  _holder                 text,
  _extend_by              interval
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_att public.pcp_ingestion_attempts%ROWTYPE;
        v_hash bytea; v_exp timestamptz;
BEGIN
  IF _attempt_id IS NULL
     OR _lease_token IS NULL OR btrim(_lease_token) = ''
     OR _lease_version IS NULL OR _lease_version < 1
     OR _holder IS NULL OR btrim(_holder) = ''
     OR _extend_by IS NULL OR _extend_by <= interval '0' THEN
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
  IF v_att.processing_lease_version IS DISTINCT FROM _lease_version THEN
    RAISE EXCEPTION 'lease_superseded' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_holder IS DISTINCT FROM _holder THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001';
  END IF;
  v_hash := public.pcp_hash_token('processing-lease:v1', _lease_token);
  IF NOT public.pcp_bytea_eq_ct(v_hash, v_att.processing_lease_token_hash) THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001';
  END IF;

  -- Item 3 (r3): NUNCA encurta o prazo. Base = max(atual, now()).
  v_exp := GREATEST(v_att.processing_lease_expires_at, now()) + _extend_by;

  UPDATE public.pcp_ingestion_attempts
     SET processing_lease_expires_at = v_exp, updated_at = now()
   WHERE id = _attempt_id;
  RETURN jsonb_build_object(
    'attempt_id', _attempt_id,
    'lease_version', v_att.processing_lease_version,
    'lease_expires_at', v_exp,
    'mode', 'renew'
  );
END; $$;
ALTER FUNCTION public.pcp_lease_renew(uuid,text,integer,text,interval)
  OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_lease_renew(uuid,text,integer,text,interval)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_lease_renew(uuid,text,integer,text,interval)
  TO service_role;

CREATE OR REPLACE FUNCTION public.pcp_lease_takeover(
  _attempt_id           uuid,
  _new_lease_token      text,
  _new_holder           text,
  _lease_ttl            interval
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_att public.pcp_ingestion_attempts%ROWTYPE;
        v_new_hash bytea; v_new_ver integer; v_exp timestamptz;
BEGIN
  IF _attempt_id IS NULL
     OR _new_lease_token IS NULL OR btrim(_new_lease_token) = ''
     OR _new_holder IS NULL OR btrim(_new_holder) = ''
     OR _lease_ttl IS NULL OR _lease_ttl <= interval '0' THEN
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
         processing_lease_ttl_snapshot = _lease_ttl,
         updated_at                  = now()
   WHERE id = _attempt_id;
  RETURN jsonb_build_object(
    'attempt_id', _attempt_id,
    'lease_version', v_new_ver,
    'lease_expires_at', v_exp,
    'mode', 'takeover'
  );
END; $$;
ALTER FUNCTION public.pcp_lease_takeover(uuid,text,text,interval)
  OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_lease_takeover(uuid,text,text,interval)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_lease_takeover(uuid,text,text,interval)
  TO service_role;

-- =============================================================================
-- 12. RPC: pcp_open_import_batch_system
--     Item 3 (B.1): replay endurecido — valida lease vigente, snapshot open_*,
--     linha real de import_batches, current_attempt_id da ingestão e estados
--     compatíveis. Nenhuma unique/check/FK/enum violation escapa como contrato.
-- =============================================================================
CREATE OR REPLACE FUNCTION public.pcp_open_import_batch_system(
  _attempt_id                 uuid,
  _processing_lease_token     text,
  _processing_lease_version   integer,
  _processing_lease_holder    text,
  _layout_version             text,
  _file_name                  text,
  _file_hash                  text,
  _total_rows                 integer
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_source constant text := 'connect';
  v_att       public.pcp_ingestion_attempts%ROWTYPE;
  v_ing       public.pcp_ingestions%ROWTYPE;
  v_batch     public.import_batches%ROWTYPE;
  v_hash      bytea;
  v_batch_id  uuid;
  v_source_id uuid;
  v_fh_norm   text;
BEGIN
  -- Item 2 (B.1): validação completa de argumentos ANTES de qualquer leitura.
  IF _attempt_id IS NULL
     OR _processing_lease_token IS NULL OR btrim(_processing_lease_token) = ''
     OR _processing_lease_version IS NULL OR _processing_lease_version < 1
     OR _processing_lease_holder IS NULL OR btrim(_processing_lease_holder) = ''
     OR _layout_version IS NULL OR btrim(_layout_version) = ''
     OR _file_name IS NULL OR btrim(_file_name) = ''
     OR _total_rows IS NULL OR _total_rows < 0
     OR _file_hash IS NULL THEN
    RAISE EXCEPTION 'open_batch_arg_invalid' USING ERRCODE='P0001';
  END IF;
  v_fh_norm := lower(_file_hash);
  IF v_fh_norm !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'open_batch_arg_invalid' USING ERRCODE='P0001',
      DETAIL='file_hash_shape';
  END IF;

  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;

  v_hash := public.pcp_hash_token('processing-lease:v1', _processing_lease_token);

  -- Carrega ingestion (usada tanto no replay quanto no fluxo novo).
  SELECT * INTO v_ing FROM public.pcp_ingestions
   WHERE id = v_att.ingestion_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
      DETAIL='ingestion_missing';
  END IF;

  -- ===================================================================
  -- Ramo REPLAY: import_batch_id já presente.
  -- Item 3 (B.1): valida integralmente estado, lease vigente, snapshot,
  -- linha real do batch e vínculo bidirecional antes de retornar.
  -- ===================================================================
  IF v_att.import_batch_id IS NOT NULL THEN
    -- (1) tentativa deve estar em 'processing'; qualquer outra
    -- (uploaded/succeeded/failed_*/expired/orphaned) invalida o replay.
    IF v_att.state <> 'processing' THEN
      RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
        DETAIL = format('replay_expected=processing actual=%s', v_att.state);
    END IF;

    -- (2) lease deve estar vigente.
    IF v_att.processing_lease_expires_at IS NULL
       OR v_att.processing_lease_expires_at < now() THEN
      RAISE EXCEPTION 'lease_expired' USING ERRCODE='P0001';
    END IF;

    -- (3) versão / token / holder atuais devem bater com os fornecidos.
    IF v_att.processing_lease_version IS DISTINCT FROM _processing_lease_version THEN
      RAISE EXCEPTION 'lease_superseded' USING ERRCODE='P0001';
    END IF;
    IF NOT public.pcp_bytea_eq_ct(v_hash, v_att.processing_lease_token_hash) THEN
      RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001',
        DETAIL='token';
    END IF;
    IF v_att.processing_lease_holder IS DISTINCT FROM _processing_lease_holder THEN
      RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001',
        DETAIL='holder';
    END IF;

    -- (4) snapshot open_* deve bater exatamente com os args e com a
    -- versão/holder correntes (defesa contra takeover posterior).
    IF v_att.open_lease_version IS DISTINCT FROM v_att.processing_lease_version
       OR v_att.open_lease_version IS DISTINCT FROM _processing_lease_version
       OR v_att.open_lease_holder  IS DISTINCT FROM v_att.processing_lease_holder
       OR v_att.open_lease_holder  IS DISTINCT FROM _processing_lease_holder
       OR v_att.open_layout_version IS DISTINCT FROM _layout_version
       OR v_att.open_file_name      IS DISTINCT FROM _file_name
       OR v_att.open_file_hash      IS DISTINCT FROM v_fh_norm
       OR v_att.open_total_rows     IS DISTINCT FROM _total_rows THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001',
        DETAIL='open_snapshot';
    END IF;

    -- (5) ingestion deve continuar apontando esta attempt e em estado
    -- compatível.
    IF v_ing.current_attempt_id IS DISTINCT FROM v_att.id THEN
      RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
        DETAIL='ingestion_current_attempt_moved';
    END IF;
    IF v_ing.status NOT IN ('active') THEN
      RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
        DETAIL = format('ingestion_status=%s', v_ing.status);
    END IF;

    -- (6) linha real do batch precisa existir e bater com attempt + args.
    SELECT * INTO v_batch FROM public.import_batches
     WHERE id = v_att.import_batch_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'batch_replay_incompatible' USING ERRCODE='P0001',
        DETAIL='batch_missing';
    END IF;
    IF v_batch.pcp_attempt_id IS DISTINCT FROM v_att.id
       OR v_batch.actor_kind  IS DISTINCT FROM 'system'
       OR v_batch.origin      IS DISTINCT FROM 'pcp-connect'
       OR v_batch.imported_by IS NOT NULL
       OR v_batch.status      IS DISTINCT FROM 'running'
       OR v_batch.layout_version IS DISTINCT FROM _layout_version
       OR v_batch.file_name      IS DISTINCT FROM _file_name
       OR v_batch.file_hash      IS DISTINCT FROM v_fh_norm
       OR v_batch.total_rows     IS DISTINCT FROM _total_rows THEN
      RAISE EXCEPTION 'batch_replay_incompatible' USING ERRCODE='P0001',
        DETAIL='batch_snapshot';
    END IF;

    -- (7) fonte connect esperada.
    SELECT id INTO v_source_id FROM public.data_sources
     WHERE code = v_source AND active = true;
    IF v_source_id IS NULL THEN
      RAISE EXCEPTION 'source_not_found' USING ERRCODE='P0001';
    END IF;
    IF v_batch.data_source_id IS DISTINCT FROM v_source_id THEN
      RAISE EXCEPTION 'batch_replay_incompatible' USING ERRCODE='P0001',
        DETAIL='data_source';
    END IF;

    RETURN v_att.import_batch_id;
  END IF;

  -- ===================================================================
  -- Ramo NOVO: abertura de batch.
  -- Item 5 (B.2): antes de qualquer lookup/INSERT, aplicar as mesmas
  -- invariantes de vínculo/estado usadas no replay.
  -- ===================================================================
  IF v_ing.current_attempt_id IS DISTINCT FROM v_att.id THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
      DETAIL='ingestion_current_attempt_moved';
  END IF;
  IF v_ing.status <> 'active' THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
      DETAIL = format('ingestion_status=%s', v_ing.status);
  END IF;

  IF v_att.state <> 'uploaded' THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
      DETAIL = format('expected=uploaded actual=%s', v_att.state);
  END IF;
  IF v_att.processing_lease_expires_at IS NULL
     OR v_att.processing_lease_expires_at < now() THEN
    RAISE EXCEPTION 'lease_expired' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_version IS DISTINCT FROM _processing_lease_version THEN
    RAISE EXCEPTION 'lease_superseded' USING ERRCODE='P0001';
  END IF;
  IF NOT public.pcp_bytea_eq_ct(v_hash, v_att.processing_lease_token_hash) THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001',
      DETAIL='token';
  END IF;
  IF v_att.processing_lease_holder IS DISTINCT FROM _processing_lease_holder THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001',
      DETAIL='holder';
  END IF;

  IF v_fh_norm <> v_ing.sha256 THEN
    RAISE EXCEPTION 'open_batch_content_mismatch' USING ERRCODE='P0001',
      DETAIL='file_hash';
  END IF;
  IF _total_rows IS DISTINCT FROM v_ing.row_count THEN
    RAISE EXCEPTION 'open_batch_content_mismatch' USING ERRCODE='P0001',
      DETAIL='total_rows';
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
    v_source_id, _layout_version, _file_name, v_fh_norm,
    NULL, 'running', _total_rows,
    'system', 'pcp-connect', _attempt_id
  ) RETURNING id INTO v_batch_id;

  UPDATE public.pcp_ingestion_attempts
     SET state           = 'processing',
         import_batch_id = v_batch_id,
         open_layout_version = _layout_version,
         open_file_name      = _file_name,
         open_file_hash      = v_fh_norm,
         open_total_rows     = _total_rows,
         open_lease_holder   = _processing_lease_holder,
         open_lease_version  = _processing_lease_version,
         started_at          = coalesce(started_at, now()),
         updated_at          = now()
   WHERE id = _attempt_id;

  RETURN v_batch_id;
END; $$;
ALTER FUNCTION public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer)
  OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer)
  TO service_role;

-- =============================================================================
-- 13. RPC: pcp_finalize
--     Item 2 (B.1): validação completa de argumentos + IS DISTINCT FROM.
--     Item 4 (B.1): integrity_cause validada ANTES do cast; texto canônico
--     usado em digest, replay, armazenamento e cast.
-- =============================================================================
CREATE OR REPLACE FUNCTION public.pcp_finalize(
  _attempt_id                   uuid,
  _processing_lease_token       text,
  _processing_lease_version     integer,
  _processing_lease_holder      text,
  _result                       text,
  _counters                     jsonb,
  _integrity_cause              text,
  _integrity_facts              jsonb,
  _error_code                   public.pcp_error_code
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_att        public.pcp_ingestion_attempts%ROWTYPE;
  v_ing        public.pcp_ingestions%ROWTYPE;
  v_processing_hash   bytea;
  v_finalization_hash bytea;
  v_counters   jsonb;
  v_facts      jsonb;
  v_cause_txt  text;
  v_cause      public.pcp_integrity_cause;
  v_digest     bytea;
  v_state      public.pcp_attempt_state;
  v_new_status public.pcp_ingestion_status;
  v_upd_batch  integer;
  v_err_msg    text;
BEGIN
  -- Item 2 (B.1): args obrigatórios.
  IF _attempt_id IS NULL
     OR _processing_lease_token IS NULL OR btrim(_processing_lease_token) = ''
     OR _processing_lease_version IS NULL OR _processing_lease_version < 1
     OR _processing_lease_holder IS NULL OR btrim(_processing_lease_holder) = '' THEN
    RAISE EXCEPTION 'finalize_arg_invalid' USING ERRCODE='P0001';
  END IF;

  -- Item 2 (B.2): _result NULL é rejeitado explicitamente antes de
  -- qualquer digest/cast/UPDATE ou constraint.
  IF _result IS NULL
     OR _result NOT IN (
       'succeeded',
       'failed_retryable',
       'failed_terminal'
     )
  THEN
    RAISE EXCEPTION 'invalid_result' USING ERRCODE='P0001';
  END IF;

  IF _result = 'succeeded' AND _error_code IS NOT NULL THEN
    RAISE EXCEPTION 'error_code_not_allowed' USING ERRCODE='P0001';
  END IF;
  IF _result IN ('failed_retryable','failed_terminal') AND _error_code IS NULL THEN
    RAISE EXCEPTION 'error_code_required' USING ERRCODE='P0001';
  END IF;
  IF _result = 'failed_retryable' AND _error_code NOT IN (
    'transient_storage_error','transient_worker_error',
    'transient_dependency_timeout') THEN
    RAISE EXCEPTION 'error_code_not_allowed' USING ERRCODE='P0001',
      DETAIL='retryable';
  END IF;
  IF _result = 'failed_terminal' AND _error_code NOT IN (
    'content_integrity_conflict','schema_validation_failed',
    'invariant_violated','unrecoverable_processing_error') THEN
    RAISE EXCEPTION 'error_code_not_allowed' USING ERRCODE='P0001',
      DETAIL='terminal';
  END IF;

  -- Item 1 (B.2): normalização textual de integrity_cause ANTES das
  -- regras de par/terminal/conflict/cause. As regras subsequentes
  -- consomem v_cause_txt, nunca o input bruto _integrity_cause.
  IF _integrity_cause IS NULL THEN
    v_cause_txt := NULL;
    v_cause     := NULL;
  ELSE
    v_cause_txt := lower(btrim(_integrity_cause));
    IF v_cause_txt = '' THEN
      RAISE EXCEPTION 'integrity_cause_invalid' USING ERRCODE='P0001',
        DETAIL='empty';
    END IF;
    IF v_cause_txt NOT IN ('sha_mismatch','size_mismatch',
                           'object_missing','object_path_conflict','unknown') THEN
      RAISE EXCEPTION 'integrity_cause_invalid' USING ERRCODE='P0001',
        DETAIL='unknown';
    END IF;
    v_cause := v_cause_txt::public.pcp_integrity_cause;
  END IF;

  -- Regras de par/terminal/conflict/cause aplicadas SOBRE v_cause_txt.
  IF (v_cause_txt IS NULL) <> (_integrity_facts IS NULL) THEN
    RAISE EXCEPTION 'integrity_pair_invalid' USING ERRCODE='P0001';
  END IF;
  IF v_cause_txt IS NOT NULL AND _result <> 'failed_terminal' THEN
    RAISE EXCEPTION 'integrity_requires_terminal' USING ERRCODE='P0001';
  END IF;
  IF v_cause_txt IS NOT NULL
     AND _error_code <> 'content_integrity_conflict' THEN
    RAISE EXCEPTION 'integrity_requires_content_conflict' USING ERRCODE='P0001';
  END IF;
  IF _error_code = 'content_integrity_conflict'
     AND (v_cause_txt IS NULL OR _integrity_facts IS NULL) THEN
    RAISE EXCEPTION 'content_conflict_requires_cause' USING ERRCODE='P0001';
  END IF;

  v_counters := public.pcp_normalize_counters(coalesce(_counters, '{}'::jsonb),
                                              _result);
  v_facts    := public.pcp_normalize_integrity_facts(_integrity_facts);

  -- Digest usa texto canônico (item 4 B.1).
  v_digest := public.pcp_finalization_digest(
    _attempt_id, _result, v_counters, v_cause_txt, v_facts,
    _error_code::text);

  SELECT * INTO v_att FROM public.pcp_ingestion_attempts
   WHERE id = _attempt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'attempt_not_found' USING ERRCODE='P0001';
  END IF;

  -- Item 3 (B.2): domínios distintos processing-lease:v1 e
  -- finalization-lease:v1 derivam hashes independentes a partir do
  -- mesmo token bruto. O hash de finalização é o que persiste em
  -- finalization_lease_token_hash e o que é comparado no replay
  -- terminal; o de processing valida o lease ativo desta chamada.
  v_processing_hash   := public.pcp_hash_token('processing-lease:v1',
                                               _processing_lease_token);
  v_finalization_hash := public.pcp_hash_token('finalization-lease:v1',
                                               _processing_lease_token);

  IF v_att.state IN ('succeeded','failed_retryable','failed_terminal',
                     'expired','orphaned') THEN
    IF v_att.finalization_lease_token_hash IS NULL THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001',
        DETAIL='no_prior_finalization';
    END IF;
    IF NOT public.pcp_bytea_eq_ct(v_finalization_hash, v_att.finalization_lease_token_hash)
       OR v_att.finalization_lease_version IS DISTINCT FROM _processing_lease_version
       OR v_att.finalization_lease_holder  IS DISTINCT FROM _processing_lease_holder
       OR v_att.finalization_result        IS DISTINCT FROM _result
       OR NOT public.pcp_bytea_eq_ct(v_digest, v_att.finalization_payload_digest) THEN
      RAISE EXCEPTION 'idempotent_conflict' USING ERRCODE='P0001';
    END IF;
    RETURN jsonb_build_object(
      'attempt_id', v_att.id,
      'result',     v_att.finalization_result,
      'mode',       'replay'
    );
  END IF;

  IF v_att.state NOT IN ('processing','uploaded') THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_expires_at IS NULL
     OR v_att.processing_lease_expires_at < now() THEN
    RAISE EXCEPTION 'lease_expired' USING ERRCODE='P0001';
  END IF;
  IF v_att.processing_lease_version IS DISTINCT FROM _processing_lease_version THEN
    RAISE EXCEPTION 'lease_superseded' USING ERRCODE='P0001';
  END IF;
  IF NOT public.pcp_bytea_eq_ct(v_processing_hash, v_att.processing_lease_token_hash) THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001',
      DETAIL='token';
  END IF;
  IF v_att.processing_lease_holder IS DISTINCT FROM _processing_lease_holder THEN
    RAISE EXCEPTION 'lease_invalid' USING ERRCODE='P0001',
      DETAIL='holder';
  END IF;

  IF v_att.state = 'uploaded' THEN
    IF _result = 'succeeded' THEN
      RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
        DETAIL='success_requires_processing';
    END IF;
    IF v_att.import_batch_id IS NOT NULL THEN
      RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
        DETAIL='batch_present_in_uploaded';
    END IF;
  END IF;

  IF v_att.state = 'processing' AND v_att.import_batch_id IS NULL THEN
    RAISE EXCEPTION 'invalid_state' USING ERRCODE='P0001',
      DETAIL='processing_without_batch';
  END IF;

  IF _result = 'succeeded' THEN
    SELECT * INTO v_ing FROM public.pcp_ingestions
     WHERE id = v_att.ingestion_id;
    IF (v_counters->>'totalRows')::bigint IS DISTINCT FROM v_ing.row_count THEN
      RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
        DETAIL='total_rows_ne_ingestion_row_count';
    END IF;
    IF v_att.import_batch_id IS NOT NULL THEN
      PERFORM 1 FROM public.import_batches
       WHERE id = v_att.import_batch_id
         AND total_rows = (v_counters->>'totalRows')::int;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'counters_invalid' USING ERRCODE='P0001',
          DETAIL='total_rows_ne_batch_total_rows';
      END IF;
    END IF;
  END IF;

  v_state   := _result::public.pcp_attempt_state;
  v_err_msg := CASE WHEN _error_code IS NULL THEN NULL
                    ELSE public.pcp_error_message_for(_result, _error_code) END;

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
           error_message          = v_err_msg,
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
         finalization_lease_token_hash = v_finalization_hash,
         finalization_lease_version    = v_att.processing_lease_version,
         finalization_lease_holder     = v_att.processing_lease_holder,
         finalization_payload_digest   = v_digest,
         finalization_result           = _result,
         finalization_counters         = v_counters,
         finalization_error_code       = _error_code,
         finalization_completed_at     = now(),
         integrity_cause               = v_cause,
         integrity_facts               = v_facts,
         integrity_detected_at         = CASE WHEN v_cause IS NOT NULL
                                              THEN now() ELSE NULL END,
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
         succeeded_at = CASE WHEN _result='succeeded' THEN now()
                             ELSE succeeded_at END,
         succeeded_attempt_id = CASE WHEN _result='succeeded' THEN _attempt_id
                                     ELSE succeeded_attempt_id END,
         updated_at = now()
   WHERE id = v_att.ingestion_id;

  RETURN jsonb_build_object(
    'attempt_id', v_att.id,
    'result',     _result,
    'mode',       'first_finalization'
  );
END; $$;
ALTER FUNCTION public.pcp_finalize(uuid,text,integer,text,text,jsonb,text,jsonb,public.pcp_error_code)
  OWNER TO postgres;
REVOKE EXECUTE ON FUNCTION public.pcp_finalize(uuid,text,integer,text,text,jsonb,text,jsonb,public.pcp_error_code)
  FROM PUBLIC, anon, authenticated;
GRANT  EXECUTE ON FUNCTION public.pcp_finalize(uuid,text,integer,text,text,jsonb,text,jsonb,public.pcp_error_code)
  TO service_role;

-- =============================================================================
-- 14. FKs circulares
-- =============================================================================
ALTER TABLE public.pcp_ingestions
  ADD CONSTRAINT pcp_ingestions_current_attempt_fk
  FOREIGN KEY (current_attempt_id)
  REFERENCES public.pcp_ingestion_attempts(id)
  DEFERRABLE INITIALLY DEFERRED;

ALTER TABLE public.pcp_ingestions
  ADD CONSTRAINT pcp_ingestions_succeeded_attempt_fk
  FOREIGN KEY (succeeded_attempt_id)
  REFERENCES public.pcp_ingestion_attempts(id)
  DEFERRABLE INITIALLY DEFERRED;

COMMIT;

-- =============================================================================
-- 15. ROLLBACK EXECUTÁVEL — item 6 (B.1).
-- Ordem endurecida para funcionar mesmo com batches sistêmicos já criados
-- (imported_by NULL). Exclui EXCLUSIVAMENTE batches criados pela F1
-- (actor_kind='system' AND origin='pcp-connect' AND imported_by IS NULL)
-- antes de restaurar NOT NULL em import_batches.imported_by. Nenhum
-- UPDATE atribui UUID fictício. Nenhum DELETE ocorre fora deste bloco.
-- Bloco único, executável e mecanicamente extraível entre os marcadores
-- literais abaixo. Não existe nenhum outro corpo de rollback neste arquivo.
-- =============================================================================
-- >>> BEGIN F1 ROLLBACK EXECUTABLE <<<
BEGIN;
  -- (1) FKs circulares.
  ALTER TABLE public.pcp_ingestions DROP CONSTRAINT pcp_ingestions_succeeded_attempt_fk;
  ALTER TABLE public.pcp_ingestions DROP CONSTRAINT pcp_ingestions_current_attempt_fk;

  -- (2) RPCs que dependem dos objetos F1.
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

  -- (3) Triggers de espelho attempt ↔ batch.
  DROP TRIGGER pcp_batch_attempt_mirror_chk ON public.import_batches;
  DROP TRIGGER pcp_attempt_batch_mirror_chk ON public.pcp_ingestion_attempts;

  -- (4) Funções dos triggers de espelho.
  DROP FUNCTION public.pcp_check_batch_attempt_mirror();
  DROP FUNCTION public.pcp_check_attempt_batch_mirror();

  -- (5) Índice único parcial de pcp_attempt_id.
  DROP INDEX public.import_batches_pcp_attempt_uk;

  -- (6) CHECK de forma de ator (deve sair antes de dropar as colunas).
  ALTER TABLE public.import_batches DROP CONSTRAINT import_batches_actor_shape_chk;

  -- (7) Remove APENAS a coluna FK circular pcp_attempt_id.
  ALTER TABLE public.import_batches DROP COLUMN pcp_attempt_id;

  -- (8) Triggers current/succeeded de pcp_ingestions.
  DROP TRIGGER pcp_ingestions_succeeded_attempt_chk ON public.pcp_ingestions;
  DROP TRIGGER pcp_ingestions_current_attempt_chk  ON public.pcp_ingestions;

  -- (9) Funções desses triggers.
  DROP FUNCTION public.pcp_ingestions_check_succeeded_attempt();
  DROP FUNCTION public.pcp_ingestions_check_current_attempt();

  -- (10) Tabelas F1.
  DROP TABLE public.pcp_ingestion_attempts;
  DROP TABLE public.pcp_ingestions;

  -- (11) DELETE restrito EXCLUSIVAMENTE aos batches sistêmicos criados
  -- pela própria F1. Nenhum outro registro é afetado.
  DELETE FROM public.import_batches
   WHERE actor_kind = 'system'
     AND origin = 'pcp-connect'
     AND imported_by IS NULL;

  -- (12) Fail-fast: nenhuma linha com imported_by IS NULL pode restar.
  DO $chk$ DECLARE n integer;
  BEGIN
    SELECT count(*) INTO n FROM public.import_batches WHERE imported_by IS NULL;
    IF n <> 0 THEN
      RAISE EXCEPTION
        'rollback_aborted:import_batches_still_has_null_imported_by count=%', n
        USING ERRCODE='P0001';
    END IF;
  END $chk$;

  -- (13) Remove colunas origin e actor_kind.
  ALTER TABLE public.import_batches DROP COLUMN origin;
  ALTER TABLE public.import_batches DROP COLUMN actor_kind;

  -- (14) Restaura imported_by NOT NULL.
  ALTER TABLE public.import_batches ALTER COLUMN imported_by SET NOT NULL;

  -- (15) Restaura policy e ACL pré-F1 de import_batches.
  DROP POLICY import_batches_select_own_or_mgmt ON public.import_batches;
  CREATE POLICY import_batches_select_own_or_mgmt ON public.import_batches
    FOR SELECT TO authenticated
    USING (public.is_management(auth.uid()) OR imported_by = auth.uid());

  REVOKE ALL ON public.import_batches FROM authenticated, service_role;
  GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.import_batches TO anon;
  GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.import_batches TO authenticated;
  GRANT INSERT, SELECT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.import_batches TO service_role;
  DO $do$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'sandbox_exec') THEN
      EXECUTE 'GRANT SELECT, INSERT ON public.import_batches TO sandbox_exec';
    END IF;
  END $do$;
  DO $do$ BEGIN
    -- Item 6 (B.2): MAINTAIN é privilégio de tabela a partir do
    -- PostgreSQL 17 (server_version_num >= 170000). A ACL observada
    -- da baseline contém o aclitem 'm'; o rollback só restaura este
    -- grant em ambientes compatíveis, mantendo a paridade da baseline
    -- sem alterar a ACL efetiva em versões anteriores.
    IF current_setting('server_version_num')::int >= 170000 THEN
      EXECUTE 'GRANT MAINTAIN ON public.import_batches TO anon, authenticated, service_role';
    END IF;
  END $do$;

  -- (16) Helpers e tipos restantes.
  DROP FUNCTION public.pcp_error_message_for(text, public.pcp_error_code);
  DROP FUNCTION public.pcp_norm_extracted_at(timestamptz);
  DROP FUNCTION public.pcp_bytea_eq_ct(bytea,bytea);
  DROP FUNCTION public.pcp_hash_token(text,text);
  DROP TYPE public.pcp_error_code;
  DROP TYPE public.pcp_integrity_cause;
  DROP TYPE public.pcp_attempt_state;
  DROP TYPE public.pcp_ingestion_status;
COMMIT;
-- >>> END F1 ROLLBACK EXECUTABLE <<<
