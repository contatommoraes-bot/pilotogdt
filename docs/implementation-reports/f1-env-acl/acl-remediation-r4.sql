-- =====================================================================
-- acl-remediation-r4.sql
-- F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R4
-- ---------------------------------------------------------------------
-- ESTADO: PROPOSTO. NAO EXECUTADO. NAO AUTORIZADO.
--
-- Execucao futura (unica forma admitida):
--   psql "$HOMOLOG_DATABASE_URL" -X --no-psqlrc \
--        -v ON_ERROR_STOP=1 --single-transaction \
--        -f acl-remediation-r4.sql
--
-- O arquivo NAO contem BEGIN / COMMIT / ROLLBACK / SAVEPOINT.
-- A atomicidade e integralmente delegada a --single-transaction.
-- Qualquer RAISE EXCEPTION aborta a transacao inteira.
--
-- Alvo: schema public de HOMOLOGACAO (baseline migrations 1..37),
--       11 tabelas, 3 papeis operacionais (anon, authenticated,
--       service_role) + owner postgres.
--
-- Estrategia B (integral): remover os DEFAULT GRANTS do papel postgres
-- no schema public para os tres papeis operacionais e revogar os
-- privilegios D/x/t/m que deles decorreram, preservando integralmente
-- os GRANTs versionados nas migrations 1..37.
-- =====================================================================

\pset pager off
\set ON_ERROR_STOP on

-- =====================================================================
-- §1  GATE 1 — IDENTIDADE, VERSAO, PAPEIS, OWNERSHIP, RLS, INVENTARIO
-- =====================================================================

DO $gate1$
DECLARE
  v_db            text := current_database();
  v_major         int  := (current_setting('server_version_num')::int / 10000);
  v_cur           text := current_user;
  v_sess          text := session_user;
  v_public_owner  text;
  v_missing       text;
  v_count         int;
  v_bad           text;
BEGIN
  IF v_db <> 'postgres' THEN
    RAISE EXCEPTION 'GATE1.1 FAIL: current_database()=% (esperado postgres)', v_db;
  END IF;

  IF v_major <> 17 THEN
    RAISE EXCEPTION 'GATE1.2 FAIL: PostgreSQL major=% (esperado exatamente 17)', v_major;
  END IF;

  IF v_cur <> 'postgres' THEN
    RAISE EXCEPTION 'GATE1.3 FAIL: current_user=% (esperado postgres)', v_cur;
  END IF;

  IF v_sess <> 'postgres' THEN
    RAISE EXCEPTION 'GATE1.4 FAIL: session_user=% (esperado postgres)', v_sess;
  END IF;

  IF v_cur IS DISTINCT FROM v_sess THEN
    RAISE EXCEPTION 'GATE1.5 FAIL: current_user (%) <> session_user (%)', v_cur, v_sess;
  END IF;

  SELECT string_agg(r, ', ' ORDER BY r) INTO v_missing
  FROM unnest(ARRAY['anon','authenticated','service_role']) r
  WHERE NOT EXISTS (SELECT 1 FROM pg_roles pr WHERE pr.rolname = r);
  IF v_missing IS NOT NULL THEN
    RAISE EXCEPTION 'GATE1.6 FAIL: papeis ausentes: %', v_missing;
  END IF;

  SELECT pg_get_userbyid(n.nspowner) INTO v_public_owner
  FROM pg_namespace n WHERE n.nspname = 'public';
  IF v_public_owner IS DISTINCT FROM 'pg_database_owner' THEN
    RAISE EXCEPTION 'GATE1.7 FAIL: owner do schema public = % (esperado pg_database_owner)',
      COALESCE(v_public_owner, '<null>');
  END IF;

  -- Inventario exato: exatamente as 11 tabelas base do escopo.
  SELECT count(*) INTO v_count
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relkind = 'r';
  IF v_count <> 11 THEN
    RAISE EXCEPTION 'GATE1.8 FAIL: % tabelas base em public (esperado exatamente 11)', v_count;
  END IF;

  SELECT string_agg(x.t, ', ' ORDER BY x.t) INTO v_bad
  FROM (
    SELECT c.relname::text AS t
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind = 'r'
    EXCEPT
    SELECT unnest(ARRAY[
      'technicians','addresses','raw_attendances','operational_visits','routes',
      'route_waypoints','address_corrections','route_api_cache','user_profiles',
      'user_technician_assignments','user_audit_log'])
  ) x;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE1.9 FAIL: tabelas inesperadas em public: %', v_bad;
  END IF;

  SELECT string_agg(x.t, ', ' ORDER BY x.t) INTO v_bad
  FROM (
    SELECT unnest(ARRAY[
      'technicians','addresses','raw_attendances','operational_visits','routes',
      'route_waypoints','address_corrections','route_api_cache','user_profiles',
      'user_technician_assignments','user_audit_log'])
    EXCEPT
    SELECT c.relname::text
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind = 'r'
  ) x(t);
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE1.10 FAIL: tabelas do escopo ausentes: %', v_bad;
  END IF;

  -- Owner de cada tabela = postgres
  SELECT string_agg(c.relname || '=' || pg_get_userbyid(c.relowner), ', ' ORDER BY c.relname)
    INTO v_bad
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relkind = 'r'
    AND pg_get_userbyid(c.relowner) <> 'postgres';
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE1.11 FAIL: owner inesperado: %', v_bad;
  END IF;

  -- RLS habilitada, FORCE desabilitada
  SELECT string_agg(c.relname, ', ' ORDER BY c.relname) INTO v_bad
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relrowsecurity IS NOT TRUE;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE1.12 FAIL: relrowsecurity=false em: %', v_bad;
  END IF;

  SELECT string_agg(c.relname, ', ' ORDER BY c.relname) INTO v_bad
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relforcerowsecurity IS NOT FALSE;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE1.13 FAIL: relforcerowsecurity=true em: %', v_bad;
  END IF;

  RAISE NOTICE 'GATE1 OK: identidade, versao 17, papeis, ownership, RLS e inventario (11) validados.';
END
$gate1$;

-- =====================================================================
-- §2  GATE 2 — BASELINE CONGELADA NA MIGRATION 37 (38+ PROIBIDAS)
--     Migration 37 autorizada : 20260626182343
--     Primeira proibida       : 20260626191854
-- =====================================================================

DO $gate2$
DECLARE
  v_reg   regclass := to_regclass('supabase_migrations.schema_migrations');
  v_after int;
  v_list  text;
BEGIN
  IF v_reg IS NULL THEN
    RAISE EXCEPTION 'GATE2.0 FAIL: supabase_migrations.schema_migrations ABSENT — baseline nao verificavel';
  END IF;

  SELECT count(*), string_agg(version, ', ' ORDER BY version)
    INTO v_after, v_list
  FROM supabase_migrations.schema_migrations
  WHERE version > '20260626182343' OR version >= '20260626191854';

  IF v_after > 0 THEN
    RAISE EXCEPTION 'GATE2.1 FAIL: migrations posteriores a 37 aplicadas (%): %', v_after, v_list;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations
                 WHERE version = '20260626182343') THEN
    RAISE EXCEPTION 'GATE2.2 FAIL: migration 37 (20260626182343) nao registrada';
  END IF;

  -- Gate F1: nenhum objeto F1 pode existir na baseline pre-F1.
  IF to_regclass('public.pcp_ingestions') IS NOT NULL
     OR to_regclass('public.pcp_ingestion_attempts') IS NOT NULL THEN
    RAISE EXCEPTION 'GATE2.3 FAIL: objetos F1 presentes — baseline nao e pre-F1';
  END IF;

  RAISE NOTICE 'GATE2 OK: baseline congelada em 20260626182343; nenhuma migration 38+; nenhum objeto F1.';
END
$gate2$;

-- =====================================================================
-- §3  GATE 3 — ESTADO SINTETICO (funcao unica de validacao)
--     UUID sintetico canonico: 00000000-0000-4000-8000-00000000f135
-- =====================================================================

CREATE OR REPLACE FUNCTION pg_temp.f_assert_synthetic_state(p_phase text)
RETURNS void
LANGUAGE plpgsql
AS $fn$
DECLARE
  c_synth_uuid  uuid := '00000000-0000-4000-8000-00000000f135';
  c_synth_email text := 'admin-f1-env@homolog.invalid';
  v_n           int;
  v_bad         text;
BEGIN
  -- 3.1 auth.users deve conter exclusivamente o usuario sintetico
  IF to_regclass('auth.users') IS NULL THEN
    RAISE EXCEPTION 'GATE3.1 FAIL [%]: auth.users ausente', p_phase;
  END IF;

  SELECT count(*) INTO v_n FROM auth.users;
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'GATE3.2 FAIL [%]: auth.users tem % linhas (esperado 1)', p_phase, v_n;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM auth.users u
                 WHERE u.id = c_synth_uuid AND u.email = c_synth_email) THEN
    RAISE EXCEPTION 'GATE3.3 FAIL [%]: usuario sintetico canonico ausente (id=%, email=%)',
      p_phase, c_synth_uuid, c_synth_email;
  END IF;

  -- 3.2 user_profiles: no maximo o perfil sintetico
  SELECT string_agg(p.id::text, ', ' ORDER BY p.id::text) INTO v_bad
  FROM public.user_profiles p
  WHERE p.id IS DISTINCT FROM c_synth_uuid;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE3.4 FAIL [%]: user_profiles contem ids nao sinteticos: %', p_phase, v_bad;
  END IF;

  -- 3.3 nenhum e-mail real (dominio != .invalid) em user_profiles
  SELECT count(*) INTO v_n
  FROM public.user_profiles p
  WHERE p.email IS NOT NULL AND p.email NOT LIKE '%@%.invalid';
  IF v_n > 0 THEN
    RAISE EXCEPTION 'GATE3.5 FAIL [%]: % e-mails nao sinteticos em user_profiles', p_phase, v_n;
  END IF;

  RAISE NOTICE 'GATE3 OK [%]: estado sintetico confirmado.', p_phase;
END
$fn$;

SELECT pg_temp.f_assert_synthetic_state('PRE');

-- =====================================================================
-- §4  LOCKS — estabilizacao contra DDL concorrente
--     ACCESS SHARE MODE NOWAIT: conflita com ACCESS EXCLUSIVE (DDL).
--     NAO cobre GRANT/REVOKE concorrente nem ALTER DEFAULT PRIVILEGES.
--     Ver §11 do relatorio (analise de concorrencia).
-- =====================================================================

LOCK TABLE public.technicians                  IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.addresses                    IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.raw_attendances              IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.operational_visits           IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.routes                       IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.route_waypoints              IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.address_corrections          IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.route_api_cache              IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.user_profiles                IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.user_technician_assignments  IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.user_audit_log               IN ACCESS SHARE MODE NOWAIT;

-- =====================================================================
-- §5  MATRIZES NORMATIVAS ESTATICAS (nao derivadas do estado atual)
-- =====================================================================

CREATE TEMP TABLE t_scope(table_name text PRIMARY KEY) ON COMMIT DROP;
INSERT INTO t_scope(table_name) VALUES
  ('technicians'),('addresses'),('raw_attendances'),('operational_visits'),
  ('routes'),('route_waypoints'),('address_corrections'),('route_api_cache'),
  ('user_profiles'),('user_technician_assignments'),('user_audit_log');

CREATE TEMP TABLE t_acl_expected_target(
  table_name     text NOT NULL,
  grantee_name   text NOT NULL,
  privilege_type text NOT NULL,
  PRIMARY KEY (table_name, grantee_name, privilege_type)
) ON COMMIT DROP;

CREATE TEMP TABLE t_acl_expected_source(
  table_name     text NOT NULL,
  grantee_name   text NOT NULL,
  privilege_type text NOT NULL,
  PRIMARY KEY (table_name, grantee_name, privilege_type)
) ON COMMIT DROP;

-- ---------------------------------------------------------------------
-- 5.1 TARGET · authenticated = 43 entradas (ledger versionado 1..37)
-- ---------------------------------------------------------------------
INSERT INTO t_acl_expected_target(table_name, grantee_name, privilege_type)
SELECT v.t, 'authenticated', p
FROM (VALUES
  ('technicians',                 ARRAY['SELECT','INSERT','UPDATE','DELETE']),
  ('addresses',                   ARRAY['SELECT','INSERT','UPDATE','DELETE']),
  ('raw_attendances',             ARRAY['SELECT','INSERT','UPDATE','DELETE',
                                        'TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']),
  ('operational_visits',          ARRAY['SELECT','INSERT','UPDATE','DELETE']),
  ('routes',                      ARRAY['SELECT','INSERT','UPDATE','DELETE']),
  ('route_waypoints',             ARRAY['SELECT','INSERT','UPDATE','DELETE']),
  ('address_corrections',         ARRAY['SELECT','INSERT']),
  ('route_api_cache',             ARRAY['SELECT','INSERT','UPDATE','DELETE']),
  ('user_profiles',               ARRAY['SELECT','INSERT','UPDATE','DELETE']),
  ('user_technician_assignments', ARRAY['SELECT','INSERT','UPDATE','DELETE']),
  ('user_audit_log',              ARRAY['SELECT'])
) AS v(t, privs), unnest(v.privs) AS p;

-- 5.2 TARGET · service_role = ALL nas 11 tabelas = 88 entradas
INSERT INTO t_acl_expected_target(table_name, grantee_name, privilege_type)
SELECT s.table_name, 'service_role', p
FROM t_scope s,
     unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE',
                  'TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) AS p;

-- 5.3 TARGET · anon = 0 entradas (nenhum INSERT)

-- ---------------------------------------------------------------------
-- 5.4 SOURCE = TARGET + excedente de DEFAULT ACL
-- ---------------------------------------------------------------------
INSERT INTO t_acl_expected_source(table_name, grantee_name, privilege_type)
SELECT table_name, grantee_name, privilege_type FROM t_acl_expected_target;

-- 5.4.1 authenticated: D/x/t/m excedente nas DEZ tabelas != raw_attendances
--       (em raw_attendances esses 4 privilegios sao versionados — GRANT ALL)
INSERT INTO t_acl_expected_source(table_name, grantee_name, privilege_type)
SELECT s.table_name, 'authenticated', p
FROM t_scope s,
     unnest(ARRAY['TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) AS p
WHERE s.table_name <> 'raw_attendances'
ON CONFLICT (table_name, grantee_name, privilege_type) DO NOTHING;

-- 5.4.2 anon: D/x/t/m nas 11 tabelas, exclusivamente via DEFAULT ACL = 44
INSERT INTO t_acl_expected_source(table_name, grantee_name, privilege_type)
SELECT s.table_name, 'anon', p
FROM t_scope s,
     unnest(ARRAY['TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) AS p
ON CONFLICT (table_name, grantee_name, privilege_type) DO NOTHING;

-- ---------------------------------------------------------------------
-- 5.5 GATE 5.5 — cardinalidades normativas (literais absolutos)
-- ---------------------------------------------------------------------
DO $gate55$
DECLARE
  s_anon int; s_auth int; s_svc int; s_tot int;
  t_anon int; t_auth int; t_svc int; t_tot int;
BEGIN
  SELECT count(*) FILTER (WHERE grantee_name='anon'),
         count(*) FILTER (WHERE grantee_name='authenticated'),
         count(*) FILTER (WHERE grantee_name='service_role'),
         count(*)
    INTO s_anon, s_auth, s_svc, s_tot
  FROM t_acl_expected_source;

  SELECT count(*) FILTER (WHERE grantee_name='anon'),
         count(*) FILTER (WHERE grantee_name='authenticated'),
         count(*) FILTER (WHERE grantee_name='service_role'),
         count(*)
    INTO t_anon, t_auth, t_svc, t_tot
  FROM t_acl_expected_target;

  IF (s_anon, s_auth, s_svc, s_tot) IS DISTINCT FROM (44, 83, 88, 215) THEN
    RAISE EXCEPTION 'GATE5.5 FAIL SOURCE: anon=%, authenticated=%, service_role=%, total=% (esperado 44/83/88/215)',
      s_anon, s_auth, s_svc, s_tot;
  END IF;

  IF (t_anon, t_auth, t_svc, t_tot) IS DISTINCT FROM (0, 43, 88, 131) THEN
    RAISE EXCEPTION 'GATE5.5 FAIL TARGET: anon=%, authenticated=%, service_role=%, total=% (esperado 0/43/88/131)',
      t_anon, t_auth, t_svc, t_tot;
  END IF;

  RAISE NOTICE 'GATE5.5 OK: SOURCE 44/83/88=215 · TARGET 0/43/88=131.';
END
$gate55$;

-- =====================================================================
-- §6  CAPTURA EXATA DE ACL VIA aclexplode() (PG17)
--     information_schema.role_table_grants NAO e usada:
--       - omite grants a PUBLIC;
--       - nao representa MAINTAIN;
--       - nao expressa grantor/grant option de forma exata.
-- =====================================================================

CREATE OR REPLACE FUNCTION pg_temp.f_capture_acl(p_phase text)
RETURNS void
LANGUAGE plpgsql
AS $fn$
BEGIN
  INSERT INTO t_acl_actual(phase, table_name, grantee_name, grantor_name,
                           privilege_type, is_grantable)
  SELECT p_phase,
         c.relname::text,
         CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END,
         pg_get_userbyid(a.grantor),
         a.privilege_type::text,
         a.is_grantable
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  JOIN t_scope s ON s.table_name = c.relname::text
  CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) AS a
  WHERE n.nspname = 'public' AND c.relkind = 'r';
END
$fn$;

CREATE TEMP TABLE t_acl_actual(
  phase          text NOT NULL,
  table_name     text NOT NULL,
  grantee_name   text NOT NULL,
  grantor_name   text NOT NULL,
  privilege_type text NOT NULL,
  is_grantable   boolean NOT NULL
) ON COMMIT DROP;

SELECT pg_temp.f_capture_acl('PRE');

-- ---------------------------------------------------------------------
-- 6.1 GATE — grantee/grantor/grant-option inesperados => UNKNOWN
-- ---------------------------------------------------------------------
DO $gate61$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(DISTINCT grantee_name, ', ') INTO v_bad
  FROM t_acl_actual
  WHERE phase = 'PRE'
    AND grantee_name NOT IN ('postgres','anon','authenticated','service_role');
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE6.1 UNKNOWN/MIXED: grantees inesperados (inclui PUBLIC?): %', v_bad;
  END IF;

  SELECT string_agg(DISTINCT grantor_name, ', ') INTO v_bad
  FROM t_acl_actual WHERE phase = 'PRE' AND grantor_name <> 'postgres';
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE6.2 UNKNOWN/MIXED: grantors inesperados: %', v_bad;
  END IF;

  SELECT string_agg(DISTINCT table_name || '/' || grantee_name || '/' || privilege_type, ', ')
    INTO v_bad
  FROM t_acl_actual WHERE phase = 'PRE' AND is_grantable;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE6.3 UNKNOWN/MIXED: grant option presente em: %', v_bad;
  END IF;

  RAISE NOTICE 'GATE6.1-6.3 OK [PRE]: nenhum grantee/grantor/grant-option inesperado.';
END
$gate61$;

-- ---------------------------------------------------------------------
-- 6.2 GATE OWNER — postgres deve deter 8/8 privilegios nas 11 tabelas
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.f_assert_owner_acl(p_phase text)
RETURNS void
LANGUAGE plpgsql
AS $fn$
DECLARE v_n int; v_bad text;
BEGIN
  SELECT count(*) INTO v_n
  FROM t_acl_actual WHERE phase = p_phase AND grantee_name = 'postgres';
  IF v_n <> 88 THEN
    RAISE EXCEPTION 'GATE6.4 FAIL [%]: owner postgres tem % entradas (esperado 88 = 11x8)', p_phase, v_n;
  END IF;

  SELECT string_agg(x.k, ', ' ORDER BY x.k) INTO v_bad
  FROM (
    SELECT s.table_name || '.' || p AS k
    FROM t_scope s, unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE',
                                 'TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) p
    EXCEPT
    SELECT a.table_name || '.' || a.privilege_type
    FROM t_acl_actual a WHERE a.phase = p_phase AND a.grantee_name = 'postgres'
  ) x;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE6.5 FAIL [%]: privilegios do owner ausentes: %', p_phase, v_bad;
  END IF;

  RAISE NOTICE 'GATE6.4-6.5 OK [%]: owner postgres 8/8 nas 11 tabelas.', p_phase;
END
$fn$;

SELECT pg_temp.f_assert_owner_acl('PRE');

-- ---------------------------------------------------------------------
-- 6.3 GATE 9 — privilegios por coluna (attacl) devem inexistir
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.f_assert_no_column_acl(p_phase text)
RETURNS void
LANGUAGE plpgsql
AS $fn$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(c.relname || '.' || att.attname, ', ' ORDER BY c.relname, att.attname)
    INTO v_bad
  FROM pg_attribute att
  JOIN pg_class c ON c.oid = att.attrelid
  JOIN pg_namespace n ON n.oid = c.relnamespace
  JOIN t_scope s ON s.table_name = c.relname::text
  WHERE n.nspname = 'public' AND att.attnum > 0 AND NOT att.attisdropped
    AND att.attacl IS NOT NULL;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE9 UNKNOWN/MIXED [%]: privilegios por coluna presentes: %', p_phase, v_bad;
  END IF;
  RAISE NOTICE 'GATE9 OK [%]: nenhum attacl nas colunas das 11 tabelas.', p_phase;
END
$fn$;

SELECT pg_temp.f_assert_no_column_acl('PRE');

-- =====================================================================
-- §7  DEFAULT ACL — captura e validacao integral (schema + global)
-- =====================================================================

CREATE TEMP TABLE t_defacl_actual(
  phase          text NOT NULL,
  scope          text NOT NULL,   -- 'SCHEMA_PUBLIC' | 'GLOBAL'
  defacl_role    text NOT NULL,
  grantee_name   text NOT NULL,
  grantor_name   text NOT NULL,
  privilege_type text NOT NULL,
  is_grantable   boolean NOT NULL
) ON COMMIT DROP;

CREATE OR REPLACE FUNCTION pg_temp.f_capture_defacl(p_phase text)
RETURNS void
LANGUAGE plpgsql
AS $fn$
BEGIN
  INSERT INTO t_defacl_actual(phase, scope, defacl_role, grantee_name,
                              grantor_name, privilege_type, is_grantable)
  SELECT p_phase,
         CASE WHEN d.defaclnamespace = 0 THEN 'GLOBAL' ELSE 'SCHEMA_PUBLIC' END,
         pg_get_userbyid(d.defaclrole),
         CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END,
         pg_get_userbyid(a.grantor),
         a.privilege_type::text,
         a.is_grantable
  FROM pg_default_acl d
  CROSS JOIN LATERAL aclexplode(d.defaclacl) AS a
  WHERE d.defaclobjtype = 'r'
    AND (d.defaclnamespace = 0 OR d.defaclnamespace = 'public'::regnamespace);
END
$fn$;

SELECT pg_temp.f_capture_defacl('PRE');

-- 7.1 GATE — DEFAULT ACL GLOBAL (defaclnamespace = 0) nunca pode conceder
--     nada aos tres papeis operacionais. Nao alteramos defaults globais.
CREATE OR REPLACE FUNCTION pg_temp.f_assert_global_defacl(p_phase text)
RETURNS void
LANGUAGE plpgsql
AS $fn$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(defacl_role || '->' || grantee_name || ':' || privilege_type, ', ')
    INTO v_bad
  FROM t_defacl_actual
  WHERE phase = p_phase AND scope = 'GLOBAL'
    AND grantee_name IN ('anon','authenticated','service_role');
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE7.1 FAIL [%]: DEFAULT ACL global concede a papeis operacionais: %', p_phase, v_bad;
  END IF;
  RAISE NOTICE 'GATE7.1 OK [%]: DEFAULT ACL global sem concessoes aos 3 papeis.', p_phase;
END
$fn$;

SELECT pg_temp.f_assert_global_defacl('PRE');

-- 7.2 Matrizes normativas de DEFAULT ACL no schema public (role postgres)
CREATE TEMP TABLE t_defacl_expected_source(
  defacl_role text NOT NULL, grantee_name text NOT NULL, grantor_name text NOT NULL,
  privilege_type text NOT NULL, is_grantable boolean NOT NULL,
  PRIMARY KEY (defacl_role, grantee_name, grantor_name, privilege_type, is_grantable)
) ON COMMIT DROP;

INSERT INTO t_defacl_expected_source
SELECT 'postgres', g, 'postgres', p, false
FROM unnest(ARRAY['anon','authenticated','service_role']) g,
     unnest(ARRAY['TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) p;
-- 12 combinacoes exatas

-- TARGET: nenhuma entrada para os tres papeis no schema public.

-- =====================================================================
-- §8  CLASSIFICACAO DE ESTADO: SOURCE | TARGET | UNKNOWN
-- =====================================================================

CREATE TEMP TABLE t_state(k text PRIMARY KEY, v text) ON COMMIT DROP;

DO $classify$
DECLARE
  v_src_diff  int;
  v_tgt_diff  int;
  v_dsrc_diff int;
  v_dtgt_cnt  int;
  v_state     text;
BEGIN
  -- diferenca simetrica ACL x SOURCE (parentetizacao individual por bloco)
  SELECT count(*) INTO v_src_diff FROM (
    (
      SELECT table_name, grantee_name, privilege_type
      FROM t_acl_actual
      WHERE phase = 'PRE' AND grantee_name IN ('anon','authenticated','service_role')
      EXCEPT
      SELECT table_name, grantee_name, privilege_type FROM t_acl_expected_source
    )
    UNION ALL
    (
      SELECT table_name, grantee_name, privilege_type FROM t_acl_expected_source
      EXCEPT
      SELECT table_name, grantee_name, privilege_type
      FROM t_acl_actual
      WHERE phase = 'PRE' AND grantee_name IN ('anon','authenticated','service_role')
    )
  ) d;

  SELECT count(*) INTO v_tgt_diff FROM (
    (
      SELECT table_name, grantee_name, privilege_type
      FROM t_acl_actual
      WHERE phase = 'PRE' AND grantee_name IN ('anon','authenticated','service_role')
      EXCEPT
      SELECT table_name, grantee_name, privilege_type FROM t_acl_expected_target
    )
    UNION ALL
    (
      SELECT table_name, grantee_name, privilege_type FROM t_acl_expected_target
      EXCEPT
      SELECT table_name, grantee_name, privilege_type
      FROM t_acl_actual
      WHERE phase = 'PRE' AND grantee_name IN ('anon','authenticated','service_role')
    )
  ) d;

  -- diferenca simetrica DEFAULT ACL (schema public) x SOURCE normativo
  SELECT count(*) INTO v_dsrc_diff FROM (
    (
      SELECT defacl_role, grantee_name, grantor_name, privilege_type, is_grantable
      FROM t_defacl_actual
      WHERE phase = 'PRE' AND scope = 'SCHEMA_PUBLIC'
        AND grantee_name IN ('anon','authenticated','service_role')
      EXCEPT
      SELECT defacl_role, grantee_name, grantor_name, privilege_type, is_grantable
      FROM t_defacl_expected_source
    )
    UNION ALL
    (
      SELECT defacl_role, grantee_name, grantor_name, privilege_type, is_grantable
      FROM t_defacl_expected_source
      EXCEPT
      SELECT defacl_role, grantee_name, grantor_name, privilege_type, is_grantable
      FROM t_defacl_actual
      WHERE phase = 'PRE' AND scope = 'SCHEMA_PUBLIC'
        AND grantee_name IN ('anon','authenticated','service_role')
    )
  ) d;

  SELECT count(*) INTO v_dtgt_cnt
  FROM t_defacl_actual
  WHERE phase = 'PRE' AND scope = 'SCHEMA_PUBLIC'
    AND grantee_name IN ('anon','authenticated','service_role');

  IF v_src_diff = 0 AND v_dsrc_diff = 0 THEN
    v_state := 'SOURCE';
  ELSIF v_tgt_diff = 0 AND v_dtgt_cnt = 0 THEN
    v_state := 'TARGET';
  ELSE
    RAISE EXCEPTION
      'GATE8 UNKNOWN/MIXED: acl_diff_source=%, acl_diff_target=%, defacl_diff_source=%, defacl_target_count=%',
      v_src_diff, v_tgt_diff, v_dsrc_diff, v_dtgt_cnt;
  END IF;

  INSERT INTO t_state(k, v) VALUES ('pre_state', v_state);
  RAISE NOTICE 'GATE8 OK: estado classificado como %.', v_state;
END
$classify$;

-- =====================================================================
-- §9  FINGERPRINTS PRE
-- =====================================================================

CREATE TEMP TABLE t_fp(
  phase text NOT NULL, name text NOT NULL, value text NOT NULL,
  PRIMARY KEY (phase, name)
) ON COMMIT DROP;

CREATE OR REPLACE FUNCTION pg_temp.f_fingerprints(p_phase text)
RETURNS void
LANGUAGE plpgsql
AS $fn$
DECLARE
  r        record;
  v_txt    text;
  v_cnt    bigint;
  v_agg    text := '';
  v_cols   text;
BEGIN
  -- fp_tables: estrutura relacional (sem ACL)
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT c.relname || '|' || c.relkind || '|' || pg_get_userbyid(c.relowner)
           || '|rls=' || c.relrowsecurity || '|force=' || c.relforcerowsecurity
           || '|persist=' || c.relpersistence AS x
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind = 'r'
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_tables', COALESCE(v_txt, 'EMPTY'));

  -- fp_columns: atributos detalhados de coluna
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT c.relname || '.' || a.attname || '|' || a.attnum || '|'
           || format_type(a.atttypid, a.atttypmod) || '|notnull=' || a.attnotnull
           || '|ident=' || a.attidentity || '|gen=' || a.attgenerated
           || '|default=' || COALESCE(pg_get_expr(d.adbin, d.adrelid), '-') AS x
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
    WHERE n.nspname = 'public' AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_columns', COALESCE(v_txt, 'EMPTY'));

  -- fp_constraints
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT c.conname || '|' || c.contype || '|' || pg_get_constraintdef(c.oid) AS x
    FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace
    WHERE n.nspname = 'public'
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_constraints', COALESCE(v_txt, 'EMPTY'));

  -- fp_indexes
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT indexname || '|' || indexdef AS x FROM pg_indexes WHERE schemaname = 'public'
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_indexes', COALESCE(v_txt, 'EMPTY'));

  -- fp_policies (RLS)
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT schemaname||'.'||tablename||'|'||policyname||'|'||permissive||'|'
           ||COALESCE(array_to_string(roles, ','), '-')||'|'||cmd||'|'
           ||COALESCE(qual, '-')||'|'||COALESCE(with_check, '-') AS x
    FROM pg_policies WHERE schemaname = 'public'
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_policies', COALESCE(v_txt, 'EMPTY'));

  -- fp_functions: prosrc + atributos listados (NAO se afirma "definicao integral")
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT p.oid::regprocedure::text || '|' || p.prokind || '|sec_def=' || p.prosecdef
           || '|volatile=' || p.provolatile || '|strict=' || p.proisstrict
           || '|leakproof=' || p.proleakproof || '|lang=' || l.lanname
           || '|owner=' || pg_get_userbyid(p.proowner)
           || '|config=' || COALESCE(array_to_string(p.proconfig, ','), '-')
           || '|acl=' || COALESCE(p.proacl::text, '-')
           || '|src=' || md5(COALESCE(p.prosrc, '')) AS x
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    JOIN pg_language l ON l.oid = p.prolang
    WHERE n.nspname IN ('public', 'admin_internal')
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_functions_partial', COALESCE(v_txt, 'EMPTY'));

  -- fp_triggers
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT c.relname || '|' || t.tgname || '|' || pg_get_triggerdef(t.oid)
           || '|enabled=' || t.tgenabled AS x
    FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND NOT t.tgisinternal
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_triggers', COALESCE(v_txt, 'EMPTY'));

  -- fp_types (enums)
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT t.typname || '|' || e.enumsortorder || '|' || e.enumlabel AS x
    FROM pg_type t JOIN pg_enum e ON e.enumtypid = t.oid
    JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE n.nspname = 'public'
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_enums', COALESCE(v_txt, 'EMPTY'));

  -- fp_roles: atributos listados explicitamente (inclui rolcreatedb e rolconfig)
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT r.rolname || '|super=' || r.rolsuper || '|inherit=' || r.rolinherit
           || '|createrole=' || r.rolcreaterole || '|createdb=' || r.rolcreatedb
           || '|canlogin=' || r.rolcanlogin || '|replication=' || r.rolreplication
           || '|bypassrls=' || r.rolbypassrls || '|connlimit=' || r.rolconnlimit
           || '|validuntil=' || COALESCE(r.rolvaliduntil::text, '-')
           || '|config=' || COALESCE(array_to_string(r.rolconfig, ','), '-') AS x
    FROM pg_roles r
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_roles', COALESCE(v_txt, 'EMPTY'));

  -- fp_memberships: admin/inherit/set option + grantor
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT pg_get_userbyid(m.roleid) || '<-' || pg_get_userbyid(m.member)
           || '|admin=' || m.admin_option
           || '|inherit=' || m.inherit_option
           || '|set=' || m.set_option
           || '|grantor=' || pg_get_userbyid(m.grantor) AS x
    FROM pg_auth_members m
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_memberships', COALESCE(v_txt, 'EMPTY'));

  -- fp_defacl: pg_default_acl completo (global + schemas)
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT pg_get_userbyid(d.defaclrole) || '|'
           || COALESCE(nsp.nspname, '<GLOBAL>') || '|' || d.defaclobjtype || '|'
           || COALESCE(d.defaclacl::text, '-') AS x
    FROM pg_default_acl d
    LEFT JOIN pg_namespace nsp ON nsp.oid = d.defaclnamespace
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_defacl', COALESCE(v_txt, 'EMPTY'));

  -- fp_relacl: ACL bruta das relacoes de public
  SELECT md5(string_agg(x, E'\n' ORDER BY x)) INTO v_txt FROM (
    SELECT c.relname || '|' || COALESCE(c.relacl::text, '<default>') AS x
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relkind = 'r'
  ) s;
  INSERT INTO t_fp VALUES (p_phase, 'fp_relacl', COALESCE(v_txt, 'EMPTY'));

  -- fp_rowcounts: loop PL/pgSQL com EXECUTE format (sem XPath)
  FOR r IN SELECT table_name FROM t_scope ORDER BY table_name LOOP
    EXECUTE format('SELECT count(*) FROM public.%I', r.table_name) INTO v_cnt;
    v_agg := v_agg || r.table_name || '=' || v_cnt || E'\n';
  END LOOP;
  INSERT INTO t_fp VALUES (p_phase, 'fp_rowcounts', md5(v_agg));
  INSERT INTO t_fp VALUES (p_phase, 'fp_rowcounts_detail', v_agg);

  -- fp_migrations: estado ABSENT tratado sem consultar relacao inexistente;
  -- quando presente, todas as colunas existentes sao incluidas.
  IF to_regclass('supabase_migrations.schema_migrations') IS NULL THEN
    INSERT INTO t_fp VALUES (p_phase, 'fp_migrations', 'ABSENT');
  ELSE
    SELECT string_agg(quote_ident(column_name), ', ' ORDER BY ordinal_position)
      INTO v_cols
    FROM information_schema.columns
    WHERE table_schema = 'supabase_migrations' AND table_name = 'schema_migrations';

    EXECUTE format(
      'SELECT md5(string_agg(t::text, E''\n'' ORDER BY t::text)) FROM (SELECT %s FROM supabase_migrations.schema_migrations) t',
      v_cols
    ) INTO v_txt;
    INSERT INTO t_fp VALUES (p_phase, 'fp_migrations', COALESCE(v_txt, 'EMPTY'));
    INSERT INTO t_fp VALUES (p_phase, 'fp_migrations_columns', v_cols);
  END IF;
END
$fn$;

SELECT pg_temp.f_fingerprints('PRE');

-- =====================================================================
-- §10  REMEDIACAO CONDICIONAL (Estrategia B — apenas subtrativa)
--      Executada SOMENTE se pre_state = 'SOURCE'.
--      Se pre_state = 'TARGET': zero mutacoes persistentes de ACL
--      ou DEFAULT ACL.
-- =====================================================================

DO $remediate$
DECLARE
  v_state text;
  r       record;
BEGIN
  SELECT v INTO v_state FROM t_state WHERE k = 'pre_state';

  IF v_state = 'TARGET' THEN
    RAISE NOTICE 'REMEDIACAO IGNORADA: estado ja e TARGET — zero mutacoes persistentes de ACL ou DEFAULT ACL.';
    RETURN;
  END IF;

  IF v_state <> 'SOURCE' THEN
    RAISE EXCEPTION 'REMEDIACAO ABORTADA: estado inesperado %', COALESCE(v_state, '<null>');
  END IF;

  -- 10.1 Remover os DEFAULT GRANTS do papel postgres no schema public
  --      para os TRES papeis operacionais (Estrategia B integral).
  --      Defaults GLOBAIS (defaclnamespace = 0) NAO sao alterados.
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon';
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM authenticated';
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM service_role';

  -- 10.2 anon: nenhum privilegio versionado nas 11 tabelas => REVOKE ALL
  FOR r IN SELECT table_name FROM t_scope ORDER BY table_name LOOP
    EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon', r.table_name);
  END LOOP;

  -- 10.3 authenticated: revogar D/x/t/m SOMENTE nas DEZ tabelas em que
  --      esses privilegios vieram exclusivamente do DEFAULT ACL.
  --      public.raw_attendances e EXPLICITAMENTE excluida do loop:
  --      ali D/x/t/m pertencem ao GRANT ALL versionado (migration 16).
  FOR r IN
    SELECT table_name FROM t_scope
    WHERE table_name <> 'raw_attendances'
    ORDER BY table_name
  LOOP
    EXECUTE format(
      'REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN ON TABLE public.%I FROM authenticated',
      r.table_name);
  END LOOP;

  -- 10.4 service_role: NENHUMA alteracao (88 entradas preservadas).
  -- 10.5 owner postgres: NENHUMA alteracao.

  RAISE NOTICE 'REMEDIACAO APLICADA: default privileges removidos; anon zerado; D/x/t/m de authenticated revogados em 10 tabelas (raw_attendances preservada).';
END
$remediate$;

-- =====================================================================
-- §11  CAPTURA POS + GATES FINAIS (estado deve ser exatamente TARGET)
-- =====================================================================

SELECT pg_temp.f_capture_acl('POST');
SELECT pg_temp.f_capture_defacl('POST');
SELECT pg_temp.f_assert_owner_acl('POST');
SELECT pg_temp.f_assert_no_column_acl('POST');
SELECT pg_temp.f_assert_global_defacl('POST');
SELECT pg_temp.f_assert_synthetic_state('POST');

DO $gate_post$
DECLARE
  v_diff int;
  v_bad  text;
  a_anon int; a_auth int; a_svc int; a_tot int;
BEGIN
  -- 11.1 grantee/grantor/grant option
  SELECT string_agg(DISTINCT grantee_name, ', ') INTO v_bad
  FROM t_acl_actual
  WHERE phase = 'POST'
    AND grantee_name NOT IN ('postgres','anon','authenticated','service_role');
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE11.1 FAIL: grantees inesperados em POST: %', v_bad;
  END IF;

  SELECT string_agg(DISTINCT grantor_name, ', ') INTO v_bad
  FROM t_acl_actual WHERE phase = 'POST' AND grantor_name <> 'postgres';
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE11.2 FAIL: grantors inesperados em POST: %', v_bad;
  END IF;

  IF EXISTS (SELECT 1 FROM t_acl_actual WHERE phase = 'POST' AND is_grantable) THEN
    RAISE EXCEPTION 'GATE11.3 FAIL: grant option presente em POST';
  END IF;

  -- 11.2 igualdade conjuntista com TARGET
  SELECT count(*) INTO v_diff FROM (
    (
      SELECT table_name, grantee_name, privilege_type
      FROM t_acl_actual
      WHERE phase = 'POST' AND grantee_name IN ('anon','authenticated','service_role')
      EXCEPT
      SELECT table_name, grantee_name, privilege_type FROM t_acl_expected_target
    )
    UNION ALL
    (
      SELECT table_name, grantee_name, privilege_type FROM t_acl_expected_target
      EXCEPT
      SELECT table_name, grantee_name, privilege_type
      FROM t_acl_actual
      WHERE phase = 'POST' AND grantee_name IN ('anon','authenticated','service_role')
    )
  ) d;
  IF v_diff <> 0 THEN
    RAISE EXCEPTION 'GATE11.4 FAIL: ACL POST difere do TARGET em % entrada(s)', v_diff;
  END IF;

  -- 11.3 cardinalidades observadas
  SELECT count(*) FILTER (WHERE grantee_name='anon'),
         count(*) FILTER (WHERE grantee_name='authenticated'),
         count(*) FILTER (WHERE grantee_name='service_role'),
         count(*) FILTER (WHERE grantee_name IN ('anon','authenticated','service_role'))
    INTO a_anon, a_auth, a_svc, a_tot
  FROM t_acl_actual WHERE phase = 'POST';

  IF (a_anon, a_auth, a_svc, a_tot) IS DISTINCT FROM (0, 43, 88, 131) THEN
    RAISE EXCEPTION 'GATE11.5 FAIL: cardinalidades POST = %/%/%/%s (esperado 0/43/88/131)',
      a_anon, a_auth, a_svc, a_tot;
  END IF;

  -- 11.4 raw_attendances deve MANTER D/x/t/m para authenticated
  SELECT string_agg(x.p, ', ' ORDER BY x.p) INTO v_bad FROM (
    SELECT unnest(ARRAY['TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) AS p
    EXCEPT
    SELECT privilege_type FROM t_acl_actual
    WHERE phase = 'POST' AND table_name = 'raw_attendances' AND grantee_name = 'authenticated'
  ) x;
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'GATE11.6 FAIL: privilegios versionados perdidos em raw_attendances/authenticated: %', v_bad;
  END IF;

  -- 11.5 DEFAULT ACL do schema public: zero entradas para os 3 papeis
  SELECT count(*) INTO v_diff
  FROM t_defacl_actual
  WHERE phase = 'POST' AND scope = 'SCHEMA_PUBLIC'
    AND grantee_name IN ('anon','authenticated','service_role');
  IF v_diff <> 0 THEN
    RAISE EXCEPTION 'GATE11.7 FAIL: DEFAULT ACL de public ainda concede % entrada(s) aos papeis operacionais', v_diff;
  END IF;

  RAISE NOTICE 'GATE11 OK: estado POST = TARGET (0/43/88 = 131) e DEFAULT ACL limpo.';
END
$gate_post$;

-- =====================================================================
-- §12  FINGERPRINTS POST + COMPARACAO PRE/POST (IS DISTINCT FROM)
--      Somente fp_relacl e fp_defacl podem divergir; e apenas quando
--      pre_state = 'SOURCE'.
-- =====================================================================

SELECT pg_temp.f_fingerprints('POST');

DO $gate_fp$
DECLARE
  r       record;
  v_state text;
  v_bad   text := '';
BEGIN
  SELECT v INTO v_state FROM t_state WHERE k = 'pre_state';

  FOR r IN
    SELECT pre.name,
           pre.value AS pre_value,
           post.value AS post_value
    FROM t_fp pre
    JOIN t_fp post ON post.name = pre.name AND post.phase = 'POST'
    WHERE pre.phase = 'PRE'
    ORDER BY pre.name
  LOOP
    IF r.pre_value IS DISTINCT FROM r.post_value THEN
      IF r.name IN ('fp_relacl', 'fp_defacl') AND v_state = 'SOURCE' THEN
        RAISE NOTICE 'FINGERPRINT ALTERADO (esperado): %', r.name;
      ELSE
        v_bad := v_bad || r.name || ' ';
      END IF;
    END IF;
  END LOOP;

  IF v_bad <> '' THEN
    RAISE EXCEPTION 'GATE12 FAIL: fingerprints alterados indevidamente: %', v_bad;
  END IF;

  IF v_state = 'TARGET' THEN
    RAISE NOTICE 'GATE12 OK: segunda execucao — nenhum fingerprint alterado (zero mutacoes persistentes).';
  ELSE
    RAISE NOTICE 'GATE12 OK: apenas fp_relacl/fp_defacl alterados; estrutura, dados, roles, funcoes e policies intactos.';
  END IF;
END
$gate_fp$;

-- =====================================================================
-- §13  RELATORIO FINAL (saida legivel; nenhuma mutacao)
-- =====================================================================

SELECT (SELECT v FROM t_state WHERE k = 'pre_state')            AS pre_state,
       (SELECT count(*) FROM t_acl_actual
         WHERE phase='POST' AND grantee_name='anon')            AS post_anon,
       (SELECT count(*) FROM t_acl_actual
         WHERE phase='POST' AND grantee_name='authenticated')   AS post_authenticated,
       (SELECT count(*) FROM t_acl_actual
         WHERE phase='POST' AND grantee_name='service_role')    AS post_service_role,
       (SELECT count(*) FROM t_defacl_actual
         WHERE phase='POST' AND scope='SCHEMA_PUBLIC'
           AND grantee_name IN ('anon','authenticated','service_role')) AS post_defacl_ops;

SELECT phase, name, value FROM t_fp ORDER BY name, phase;

-- FIM — acl-remediation-r4.sql
