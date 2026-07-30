-- =====================================================================
-- acl-remediation-r9.sql
-- F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R9
--
-- NATUREZA: PROPOSTO. NAO EXECUTADO. NAO AUTORIZADO.
--
-- ENTRYPOINT UNICO ADMITIDO (futuro, em homologacao isolada):
--   bash docs/implementation-reports/f1-env-acl/run-acl-remediation-r9.sh
--
-- O wrapper valida (nesta ordem) integridade SHA-256 deste arquivo, tipo/permissao
-- do arquivo, parsing ESTRUTURAL da URI, projeto exato de homologacao e ambiente
-- libpq minimo. A URI e removida do ambiente antes de qualquer filho; a senha nunca
-- entra em argv nem em PGPASSWORD. A conexao usa PGPASSFILE temporario 0600. O modo
-- real resolve psql internamente; o modo de teste usa mock interno fixo, sem rede.
-- Invocacao futura (processo filho, sem exec, cleanup garantido e exit code preservado):
--   psql -X --no-psqlrc -v ON_ERROR_STOP=1 --single-transaction \
--        -f <SCRIPT_DIR>/acl-remediation-r9.sql
--
-- INVOCACAO INVALIDA: executar este arquivo diretamente (psql manual, editor,
-- console SQL) SEM o wrapper. Sem --single-transaction o script pode operar em
-- AUTOCOMMIT, e cada REVOKE/ALTER DEFAULT PRIVILEGES tornar-se-ia persistente
-- ainda que um gate posterior falhasse. O arquivo NAO contem BEGIN, COMMIT,
-- ROLLBACK ou SAVEPOINT como COMANDOS TRANSACIONAIS DE NIVEL SUPERIOR; BEGIN
-- internos de PL/pgSQL (corpo de funcoes e blocos DO) SAO ESPERADOS e legitimos.
-- A atomicidade e integralmente delegada ao wrapper.
--
-- INVARIANTES DO ARQUIVO:
--   * nenhum BEGIN / COMMIT / ROLLBACK / SAVEPOINT de nivel superior
--     (BEGIN de PL/pgSQL sao esperados e nao violam esta invariante)
--   * nenhum GRANT
--   * nenhuma alteracao em service_role nas 11 tabelas
--   * nenhuma alteracao no DEFAULT ACL global (defaclnamespace = 0)
--   * remediacao exclusivamente subtrativa e condicional (estado = SOURCE)
--   * captura de ACL exclusivamente por aclexplode()
--   * information_schema.role_table_grants NAO e utilizada
-- =====================================================================

-- ---------------------------------------------------------------------
-- §0  TIMEOUTS FAIL-FAST (dentro da transacao de --single-transaction)
-- ---------------------------------------------------------------------
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';
SET LOCAL idle_in_transaction_session_timeout = '120s';

-- ---------------------------------------------------------------------
-- §1  ESCOPO ESTATICO — 11 TABELAS
-- ---------------------------------------------------------------------
CREATE TEMP TABLE t_scope(table_name text PRIMARY KEY) ON COMMIT DROP;
INSERT INTO t_scope(table_name) VALUES
  ('technicians'),
  ('addresses'),
  ('raw_attendances'),
  ('operational_visits'),
  ('routes'),
  ('route_waypoints'),
  ('address_corrections'),
  ('route_api_cache'),
  ('user_profiles'),
  ('user_technician_assignments'),
  ('user_audit_log');

-- relkind congelado esperado por tabela normativa ('r' = tabela comum).
-- Tabela particionada ('p') NAO e aceita silenciosamente no lugar de 'r'.
CREATE TEMP TABLE t_relkind_expected(table_name text PRIMARY KEY, relkind "char") ON COMMIT DROP;
INSERT INTO t_relkind_expected(table_name, relkind)
SELECT table_name, 'r'::"char" FROM t_scope;

-- Tabelas operacionais que devem estar com ZERO linhas (todas menos user_profiles)
CREATE TEMP TABLE t_zero_rows(table_name text PRIMARY KEY) ON COMMIT DROP;
INSERT INTO t_zero_rows(table_name)
SELECT table_name FROM t_scope WHERE table_name <> 'user_profiles';

-- Baseline congelada: conjunto EXATO das 37 migrations 1..37
CREATE TEMP TABLE t_migrations_expected(version text PRIMARY KEY) ON COMMIT DROP;
INSERT INTO t_migrations_expected(version) VALUES
  ('20260608195423'),('20260609124343'),('20260610122949'),('20260610123039'),
  ('20260610123142'),('20260610134505'),('20260610140641'),('20260610143237'),
  ('20260610143729'),('20260610144408'),('20260610145656'),('20260610165129'),
  ('20260610165513'),('20260610171720'),('20260610175346'),('20260610182625'),
  ('20260610182714'),('20260610182733'),('20260610183632'),('20260610184349'),
  ('20260610184449'),('20260610184555'),('20260610185014'),('20260610190648'),
  ('20260611125153'),('20260611130805'),('20260611131400'),('20260611133641'),
  ('20260611140011'),('20260611143109'),('20260611150957'),('20260611175727'),
  ('20260611181957'),('20260615130436'),('20260622141441'),('20260626171623'),
  ('20260626182343');

-- Sentinelas oficiais de artefatos F1 (relacoes)
CREATE TEMP TABLE t_f1_relations(relname text PRIMARY KEY) ON COMMIT DROP;
INSERT INTO t_f1_relations(relname) VALUES
  ('data_sources'),
  ('import_batches'),
  ('pcp_ingestions'),
  ('pcp_ingestion_attempts'),
  ('pcp_ingest_leases'),
  ('pcp_ingest_audit'),
  ('pcp_ingest_files');

-- ---------------------------------------------------------------------
-- §2  GATE 1 — IDENTIDADE, VERSAO, PAPEIS, OWNERSHIP, RLS, INVENTARIO
--      (13 asseracoes)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.f_gate_inventory(_phase text)
RETURNS void LANGUAGE plpgsql AS $fn$
DECLARE n int;
BEGIN
  -- A1..A3 identidade
  IF current_database() <> 'postgres' THEN
    RAISE EXCEPTION 'GATE1[%]: database inesperado: %', _phase, current_database();
  END IF;
  IF (current_setting('server_version_num')::int / 10000) <> 17 THEN
    RAISE EXCEPTION 'GATE1[%]: major version <> 17 (%)', _phase, current_setting('server_version');
  END IF;
  IF current_user <> 'postgres' OR session_user <> 'postgres' OR current_user <> session_user THEN
    RAISE EXCEPTION 'GATE1[%]: identidade invalida (current_user=%, session_user=%)',
      _phase, current_user, session_user;
  END IF;

  -- A4 papeis operacionais existem
  SELECT count(*) INTO n FROM pg_roles WHERE rolname IN ('anon','authenticated','service_role');
  IF n <> 3 THEN
    RAISE EXCEPTION 'GATE1[%]: papeis operacionais ausentes (encontrados=%)', _phase, n;
  END IF;

  -- A5 owner do schema public
  IF (SELECT pg_get_userbyid(nspowner) FROM pg_namespace WHERE nspname='public')
     <> 'pg_database_owner' THEN
    RAISE EXCEPTION 'GATE1[%]: owner de public inesperado', _phase;
  END IF;

  -- A6 exatamente 11 tabelas base em public
  SELECT count(*) INTO n
    FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
   WHERE ns.nspname='public' AND c.relkind IN ('r','p');
  IF n <> 11 THEN
    RAISE EXCEPTION 'GATE1[%]: esperadas 11 tabelas base em public, encontradas %', _phase, n;
  END IF;

  -- A7 nenhuma tabela fora do escopo
  SELECT count(*) INTO n
    FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
   WHERE ns.nspname='public' AND c.relkind IN ('r','p')
     AND c.relname NOT IN (SELECT table_name FROM t_scope);
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE1[%]: % tabela(s) fora do escopo em public', _phase, n;
  END IF;

  -- A8 nenhuma tabela do escopo ausente
  SELECT count(*) INTO n
    FROM t_scope s
   WHERE NOT EXISTS (
     SELECT 1 FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
      WHERE ns.nspname='public' AND c.relkind IN ('r','p') AND c.relname=s.table_name);
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE1[%]: % tabela(s) do escopo ausente(s)', _phase, n;
  END IF;

  -- A9 owner postgres em todas
  SELECT count(*) INTO n
    FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
   WHERE ns.nspname='public' AND c.relkind IN ('r','p')
     AND c.relname IN (SELECT table_name FROM t_scope)
     AND pg_get_userbyid(c.relowner) <> 'postgres';
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE1[%]: % tabela(s) com owner <> postgres', _phase, n;
  END IF;

  -- A10 RLS habilitada em todas
  SELECT count(*) INTO n
    FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
   WHERE ns.nspname='public' AND c.relkind IN ('r','p')
     AND c.relname IN (SELECT table_name FROM t_scope)
     AND c.relrowsecurity IS DISTINCT FROM true;
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE1[%]: % tabela(s) sem RLS', _phase, n;
  END IF;

  -- A11 FORCE RLS desligado em todas
  SELECT count(*) INTO n
    FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
   WHERE ns.nspname='public' AND c.relkind IN ('r','p')
     AND c.relname IN (SELECT table_name FROM t_scope)
     AND c.relforcerowsecurity IS DISTINCT FROM false;
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE1[%]: % tabela(s) com FORCE RLS', _phase, n;
  END IF;

  -- A12 owner postgres com 8/8 privilegios nas 11 tabelas (88 entradas)
  SELECT count(*) INTO n
    FROM pg_class c
    JOIN pg_namespace ns ON ns.oid=c.relnamespace
    CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
   WHERE ns.nspname='public' AND c.relkind IN ('r','p')
     AND c.relname IN (SELECT table_name FROM t_scope)
     AND a.grantee <> 0 AND pg_get_userbyid(a.grantee) = 'postgres';
  IF n <> 88 THEN
    RAISE EXCEPTION 'GATE1[%]: owner postgres deveria ter 88 entradas ACL, tem %', _phase, n;
  END IF;

  -- A13 nenhuma ACL por coluna nas 11 tabelas
  SELECT count(*) INTO n
    FROM pg_attribute att
    JOIN pg_class c ON c.oid = att.attrelid
    JOIN pg_namespace ns ON ns.oid = c.relnamespace
   WHERE ns.nspname='public' AND c.relkind IN ('r','p')
     AND c.relname IN (SELECT table_name FROM t_scope)
     AND att.attnum > 0 AND NOT att.attisdropped
     AND att.attacl IS NOT NULL;
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE1[%]: UNKNOWN/MIXED — % coluna(s) com ACL propria', _phase, n;
  END IF;
END;
$fn$;

-- ---------------------------------------------------------------------
-- §3  GATE MIGRATIONS — CONJUNTO EXATO 1..37
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.f_gate_migrations(_phase text)
RETURNS void LANGUAGE plpgsql AS $fn$
DECLARE
  n_missing int;
  n_extra   int;
  n_total   int;
  txt       text;
BEGIN
  IF to_regclass('supabase_migrations.schema_migrations') IS NULL THEN
    RAISE EXCEPTION 'GATE-MIG[%]: supabase_migrations.schema_migrations ausente — baseline nao verificavel', _phase;
  END IF;

  SELECT count(*) INTO n_total FROM supabase_migrations.schema_migrations;

  SELECT count(*), string_agg(version, ',' ORDER BY version)
    INTO n_missing, txt
    FROM (
      SELECT version FROM t_migrations_expected
      EXCEPT
      SELECT version::text FROM supabase_migrations.schema_migrations
    ) q;
  IF n_missing <> 0 THEN
    RAISE EXCEPTION 'GATE-MIG[%]: % migration(s) da baseline 1..37 ausente(s): %', _phase, n_missing, txt;
  END IF;

  SELECT count(*), string_agg(version, ',' ORDER BY version)
    INTO n_extra, txt
    FROM (
      SELECT version::text AS version FROM supabase_migrations.schema_migrations
      EXCEPT
      SELECT version FROM t_migrations_expected
    ) q;
  IF n_extra <> 0 THEN
    RAISE EXCEPTION 'GATE-MIG[%]: % migration(s) adicional(is) aplicada(s): %', _phase, n_extra, txt;
  END IF;

  IF n_total <> 37 THEN
    RAISE EXCEPTION 'GATE-MIG[%]: cardinalidade inesperada em schema_migrations: % (esperado 37)', _phase, n_total;
  END IF;

  -- redundancias explicitas exigidas pela auditoria
  IF NOT EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations
                  WHERE version::text = '20260626182343') THEN
    RAISE EXCEPTION 'GATE-MIG[%]: migration 37 (20260626182343) ausente', _phase;
  END IF;
  IF EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations
              WHERE version::text >= '20260626191854') THEN
    RAISE EXCEPTION 'GATE-MIG[%]: migration 38+ (>= 20260626191854) aplicada', _phase;
  END IF;
  IF EXISTS (SELECT 1 FROM supabase_migrations.schema_migrations
              WHERE version::text > '20260626182343') THEN
    RAISE EXCEPTION 'GATE-MIG[%]: migration posterior a 37 aplicada', _phase;
  END IF;
END;
$fn$;

-- ---------------------------------------------------------------------
-- §4  GATE F1 — AUSENCIA INTEGRAL DE ARTEFATOS F1
--      (public e admin_internal; relacoes, funcoes e procedimentos)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.f_gate_no_f1(_phase text)
RETURNS void LANGUAGE plpgsql AS $fn$
DECLARE n int; txt text;
BEGIN
  -- relacoes pcp_* (qualquer relkind) em public/admin_internal
  SELECT count(*), string_agg(ns.nspname||'.'||c.relname, ',' ORDER BY ns.nspname, c.relname)
    INTO n, txt
    FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
   WHERE ns.nspname IN ('public','admin_internal') AND c.relname LIKE 'pcp\_%';
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE-F1[%]: relacoes pcp_* presentes: %', _phase, txt;
  END IF;

  -- funcoes/procedimentos pcp_*
  SELECT count(*), string_agg(ns.nspname||'.'||p.proname, ',' ORDER BY ns.nspname, p.proname)
    INTO n, txt
    FROM pg_proc p JOIN pg_namespace ns ON ns.oid=p.pronamespace
   WHERE ns.nspname IN ('public','admin_internal') AND p.proname LIKE 'pcp\_%';
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE-F1[%]: funcoes/procedimentos pcp_* presentes: %', _phase, txt;
  END IF;

  -- tipos: enums, dominios, ranges, multiranges e tipos base pcp_*
  -- em public/admin_internal (pg_type), inclusive nomes oficiais F1.
  SELECT count(*), string_agg(ns.nspname||'.'||t.typname||'('||t.typtype::text||')', ',' ORDER BY ns.nspname, t.typname)
    INTO n, txt
    FROM pg_type t JOIN pg_namespace ns ON ns.oid=t.typnamespace
   WHERE ns.nspname IN ('public','admin_internal')
     AND (t.typname LIKE 'pcp\_%'
          OR t.typname IN ('pcp_ingestion_status','pcp_attempt_state',
                           'pcp_integrity_cause','pcp_error_code'));
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE-F1[%]: tipos pcp_* presentes: %', _phase, txt;
  END IF;

  -- rotulos de enum pertencentes a tipos pcp_* (pg_enum)
  SELECT count(*), string_agg(ns.nspname||'.'||t.typname||'='||e.enumlabel, ',' ORDER BY ns.nspname, t.typname, e.enumlabel)
    INTO n, txt
    FROM pg_enum e
    JOIN pg_type t ON t.oid = e.enumtypid
    JOIN pg_namespace ns ON ns.oid = t.typnamespace
   WHERE ns.nspname IN ('public','admin_internal')
     AND (t.typname LIKE 'pcp\_%'
          OR t.typname IN ('pcp_ingestion_status','pcp_attempt_state',
                           'pcp_integrity_cause','pcp_error_code'));
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE-F1[%]: rotulos de enum pcp_* presentes: %', _phase, txt;
  END IF;

  -- sentinelas nominais
  SELECT count(*), string_agg(ns.nspname||'.'||c.relname, ',' ORDER BY ns.nspname, c.relname)
    INTO n, txt
    FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
   WHERE ns.nspname IN ('public','admin_internal')
     AND c.relname IN (SELECT relname FROM t_f1_relations);
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE-F1[%]: sentinelas F1 presentes: %', _phase, txt;
  END IF;

  -- schema admin_internal nao deve conter artefatos F1 remanescentes de qualquer tipo
  SELECT count(*) INTO n
    FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
   WHERE ns.nspname='admin_internal'
     AND (c.relname LIKE 'ingest%' OR c.relname LIKE '%_ingest_%');
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE-F1[%]: artefatos de ingestao presentes em admin_internal', _phase;
  END IF;
END;
$fn$;

-- ---------------------------------------------------------------------
-- §5  GATE ESTADO SINTETICO — funcao unica, usada em PRE e POST
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.f_assert_synthetic_state(_phase text)
RETURNS void LANGUAGE plpgsql AS $fn$
DECLARE
  k_uuid  constant uuid := '00000000-0000-4000-8000-00000000f135';
  k_email constant text := 'admin-f1-env@homolog.invalid';
  k_name  constant text := 'Admin Homolog F1';
  n int;
  v_id uuid; v_email text;
  p_auth uuid; p_email text; p_name text; p_role text; p_status text;
BEGIN
  -- auth.users: exatamente 1 linha
  SELECT count(*) INTO n FROM auth.users;
  IF n <> 1 THEN
    RAISE EXCEPTION 'GATE-SYN[%]: auth.users deve ter exatamente 1 linha, tem %', _phase, n;
  END IF;

  SELECT u.id, u.email INTO v_id, v_email FROM auth.users u;
  IF v_id IS DISTINCT FROM k_uuid THEN
    RAISE EXCEPTION 'GATE-SYN[%]: auth.users.id inesperado', _phase;
  END IF;
  IF v_email IS DISTINCT FROM k_email THEN
    RAISE EXCEPTION 'GATE-SYN[%]: auth.users.email inesperado', _phase;
  END IF;

  -- public.user_profiles: exatamente 1 linha
  SELECT count(*) INTO n FROM public.user_profiles;
  IF n <> 1 THEN
    RAISE EXCEPTION 'GATE-SYN[%]: public.user_profiles deve ter exatamente 1 linha, tem %', _phase, n;
  END IF;

  SELECT p.auth_user_id, p.email, p.full_name, p.role::text, p.status::text
    INTO p_auth, p_email, p_name, p_role, p_status
    FROM public.user_profiles p;

  -- NOTA NORMATIVA: public.user_profiles.id NAO e comparado com auth.users.id.
  IF p_auth IS DISTINCT FROM k_uuid THEN
    RAISE EXCEPTION 'GATE-SYN[%]: user_profiles.auth_user_id inesperado', _phase;
  END IF;
  IF p_email IS DISTINCT FROM k_email THEN
    RAISE EXCEPTION 'GATE-SYN[%]: user_profiles.email inesperado', _phase;
  END IF;
  IF p_name IS DISTINCT FROM k_name THEN
    RAISE EXCEPTION 'GATE-SYN[%]: user_profiles.full_name inesperado', _phase;
  END IF;
  IF p_role IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION 'GATE-SYN[%]: user_profiles.role::text <> admin (%)', _phase, p_role;
  END IF;
  IF p_status IS DISTINCT FROM 'active' THEN
    RAISE EXCEPTION 'GATE-SYN[%]: user_profiles.status::text <> active (%)', _phase, p_status;
  END IF;
END;
$fn$;

-- ---------------------------------------------------------------------
-- §6  GATE ROWCOUNTS CONGELADOS (asseracao propria; nao e fingerprint)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.f_gate_rowcounts(_phase text)
RETURNS void LANGUAGE plpgsql AS $fn$
DECLARE r record; c bigint;
BEGIN
  FOR r IN SELECT table_name FROM t_zero_rows ORDER BY table_name LOOP
    EXECUTE format('SELECT count(*) FROM public.%I', r.table_name) INTO c;
    IF c <> 0 THEN
      RAISE EXCEPTION 'GATE-ROWS[%]: public.% deveria ter 0 linhas, tem %', _phase, r.table_name, c;
    END IF;
  END LOOP;

  EXECUTE 'SELECT count(*) FROM public.user_profiles' INTO c;
  IF c <> 1 THEN
    RAISE EXCEPTION 'GATE-ROWS[%]: public.user_profiles deveria ter exatamente 1 linha, tem %', _phase, c;
  END IF;
END;
$fn$;

-- ---------------------------------------------------------------------
-- §6B  GATE DE relkind CONGELADO POR TABELA NORMATIVA
--      Detecta tabela particionada ('p') onde a baseline exige tabela
--      comum ('r'), e vice-versa. Nao ha aceitacao silenciosa.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.f_gate_relkind(_phase text)
RETURNS void LANGUAGE plpgsql AS $fn$
DECLARE n int; txt text;
BEGIN
  SELECT count(*), string_agg(x, ',' ORDER BY x) INTO n, txt
    FROM (
      SELECT e.table_name||': esperado='||e.relkind::text||' real='||coalesce(c.relkind::text,'AUSENTE') AS x
        FROM t_relkind_expected e
        LEFT JOIN (
          SELECT c.relname, c.relkind
            FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
           WHERE ns.nspname='public' AND c.relkind IN ('r','p')
        ) c ON c.relname = e.table_name
       WHERE c.relkind IS NULL OR c.relkind IS DISTINCT FROM e.relkind
    ) q;
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE-RELKIND[%]: % divergencia(s) de relkind: %', _phase, n, txt;
  END IF;
END;
$fn$;

-- ---------------------------------------------------------------------
-- §7  BATERIA DE GATES CRITICOS (reutilizada PRE-LOCK, POS-LOCK e FINAL)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.f_gates_critical(_phase text)
RETURNS void LANGUAGE plpgsql AS $fn$
BEGIN
  PERFORM pg_temp.f_gate_inventory(_phase);        -- inventario 11 tabelas + ACL por coluna
  PERFORM pg_temp.f_gate_relkind(_phase);          -- relkind congelado ('r') por tabela
  PERFORM pg_temp.f_gate_migrations(_phase);       -- migrations 1..37 exatas / 38+ proibidas
  PERFORM pg_temp.f_gate_no_f1(_phase);            -- ausencia integral de F1
  PERFORM pg_temp.f_assert_synthetic_state(_phase);-- estado sintetico
  PERFORM pg_temp.f_gate_rowcounts(_phase);        -- zero linhas operacionais
  RAISE NOTICE 'GATES CRITICOS OK [%]', _phase;
END;
$fn$;

DO $$ BEGIN PERFORM pg_temp.f_gates_critical('PRE-LOCK'); END $$;

-- ---------------------------------------------------------------------
-- §8  LOCKS
--
-- ACCESS SHARE NOWAIT protege apenas contra DDL que exige ACCESS EXCLUSIVE
-- sobre estas 11 relacoes. RECONHECIMENTO EXPLICITO:
--   * NAO impede a criacao de novos objetos no schema public;
--   * NAO cobre DCL concorrente (GRANT/REVOKE);
--   * NAO cobre ALTER DEFAULT PRIVILEGES concorrente.
-- Janela isolada de homologacao, sem sessoes administrativas concorrentes,
-- permanece OBRIGATORIA.
-- ---------------------------------------------------------------------
LOCK TABLE public.technicians                 IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.addresses                   IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.raw_attendances             IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.operational_visits          IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.routes                      IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.route_waypoints             IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.address_corrections         IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.route_api_cache             IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.user_profiles               IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.user_technician_assignments IN ACCESS SHARE MODE NOWAIT;
LOCK TABLE public.user_audit_log              IN ACCESS SHARE MODE NOWAIT;

-- Reexecucao integral dos gates criticos APOS a aquisicao dos locks
DO $$ BEGIN PERFORM pg_temp.f_gates_critical('POS-LOCK'); END $$;

-- ---------------------------------------------------------------------
-- §9  MATRIZES NORMATIVAS ESTATICAS (nao derivadas do estado atual)
--     TARGET: 0 anon + 43 authenticated + 88 service_role = 131
--     SOURCE: 44 anon + 83 authenticated + 88 service_role = 215
-- ---------------------------------------------------------------------
CREATE TEMP TABLE t_acl_target(
  table_name text, grantee text, privilege_type text,
  PRIMARY KEY (table_name, grantee, privilege_type)
) ON COMMIT DROP;

-- authenticated: 43 entradas (ledger versionado 1..37)
INSERT INTO t_acl_target(table_name, grantee, privilege_type)
SELECT t, 'authenticated', p
FROM (VALUES
  ('technicians'),('addresses'),('operational_visits'),('routes'),
  ('route_waypoints'),('route_api_cache'),('user_profiles'),
  ('user_technician_assignments')
) AS a(t)
CROSS JOIN (VALUES ('SELECT'),('INSERT'),('UPDATE'),('DELETE')) AS b(p);      -- 32

INSERT INTO t_acl_target(table_name, grantee, privilege_type)
SELECT 'raw_attendances', 'authenticated', p
FROM (VALUES ('SELECT'),('INSERT'),('UPDATE'),('DELETE'),
             ('TRUNCATE'),('REFERENCES'),('TRIGGER'),('MAINTAIN')) AS b(p);   -- 8  => 40

INSERT INTO t_acl_target(table_name, grantee, privilege_type)
SELECT 'address_corrections', 'authenticated', p
FROM (VALUES ('SELECT'),('INSERT')) AS b(p);                                  -- 2  => 42

INSERT INTO t_acl_target(table_name, grantee, privilege_type)
VALUES ('user_audit_log', 'authenticated', 'SELECT');                         -- 1  => 43

-- service_role: ALL nas 11 tabelas => 88 entradas (intocado)
INSERT INTO t_acl_target(table_name, grantee, privilege_type)
SELECT s.table_name, 'service_role', p
FROM t_scope s
CROSS JOIN (VALUES ('SELECT'),('INSERT'),('UPDATE'),('DELETE'),
                   ('TRUNCATE'),('REFERENCES'),('TRIGGER'),('MAINTAIN')) AS b(p);

-- anon: 0 entradas no TARGET.

-- SOURCE = TARGET + excedente do DEFAULT ACL (D/x/t/m)
CREATE TEMP TABLE t_acl_source(
  table_name text, grantee text, privilege_type text,
  PRIMARY KEY (table_name, grantee, privilege_type)
) ON COMMIT DROP;

INSERT INTO t_acl_source SELECT * FROM t_acl_target;

INSERT INTO t_acl_source(table_name, grantee, privilege_type)
SELECT s.table_name, g.r, p.p
FROM t_scope s
CROSS JOIN (VALUES ('anon'),('authenticated'),('service_role')) AS g(r)
CROSS JOIN (VALUES ('TRUNCATE'),('REFERENCES'),('TRIGGER'),('MAINTAIN')) AS p(p)
ON CONFLICT DO NOTHING;

DO $$
DECLARE n_t int; n_s int; n int;
BEGIN
  SELECT count(*) INTO n_t FROM t_acl_target;
  IF n_t <> 131 THEN RAISE EXCEPTION 'GATE5.5: TARGET total = % (esperado 131)', n_t; END IF;

  SELECT count(*) INTO n FROM t_acl_target WHERE grantee='authenticated';
  IF n <> 43 THEN RAISE EXCEPTION 'GATE5.5: TARGET authenticated = % (esperado 43)', n; END IF;
  SELECT count(*) INTO n FROM t_acl_target WHERE grantee='service_role';
  IF n <> 88 THEN RAISE EXCEPTION 'GATE5.5: TARGET service_role = % (esperado 88)', n; END IF;
  SELECT count(*) INTO n FROM t_acl_target WHERE grantee='anon';
  IF n <> 0 THEN RAISE EXCEPTION 'GATE5.5: TARGET anon = % (esperado 0)', n; END IF;

  SELECT count(*) INTO n_s FROM t_acl_source;
  IF n_s <> 215 THEN RAISE EXCEPTION 'GATE5.5: SOURCE total = % (esperado 215)', n_s; END IF;
  SELECT count(*) INTO n FROM t_acl_source WHERE grantee='anon';
  IF n <> 44 THEN RAISE EXCEPTION 'GATE5.5: SOURCE anon = % (esperado 44)', n; END IF;
  SELECT count(*) INTO n FROM t_acl_source WHERE grantee='authenticated';
  IF n <> 83 THEN RAISE EXCEPTION 'GATE5.5: SOURCE authenticated = % (esperado 83)', n; END IF;
  SELECT count(*) INTO n FROM t_acl_source WHERE grantee='service_role';
  IF n <> 88 THEN RAISE EXCEPTION 'GATE5.5: SOURCE service_role = % (esperado 88)', n; END IF;
END $$;

-- ---------------------------------------------------------------------
-- §10  CAPTURA DE ACL POR aclexplode() + GATES DE SANIDADE
-- ---------------------------------------------------------------------
CREATE TEMP TABLE t_acl_pre(
  table_name text, grantee text, grantor text,
  privilege_type text, is_grantable boolean
) ON COMMIT DROP;

INSERT INTO t_acl_pre
SELECT c.relname::text,
       CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END,
       pg_get_userbyid(a.grantor),
       a.privilege_type::text,
       a.is_grantable
FROM pg_class c
JOIN pg_namespace ns ON ns.oid = c.relnamespace
CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
WHERE ns.nspname='public' AND c.relkind IN ('r','p');

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM t_acl_pre
   WHERE grantee NOT IN ('postgres','anon','authenticated','service_role');
  IF n <> 0 THEN RAISE EXCEPTION 'UNKNOWN/MIXED: % entrada(s) com grantee fora do conjunto admitido (inclui PUBLIC)', n; END IF;

  SELECT count(*) INTO n FROM t_acl_pre WHERE grantor <> 'postgres';
  IF n <> 0 THEN RAISE EXCEPTION 'UNKNOWN/MIXED: % entrada(s) com grantor <> postgres', n; END IF;

  SELECT count(*) INTO n FROM t_acl_pre WHERE is_grantable;
  IF n <> 0 THEN RAISE EXCEPTION 'UNKNOWN/MIXED: % entrada(s) com grant option', n; END IF;
END $$;

-- Projecao dos tres papeis operacionais (owner tratado em gate proprio)
CREATE TEMP VIEW v_acl_pre_ops AS
SELECT table_name, grantee, privilege_type
FROM t_acl_pre
WHERE grantee IN ('anon','authenticated','service_role');

-- ---------------------------------------------------------------------
-- §11  DEFAULT ACL — CAPTURA E IGUALDADE INTEGRAL
--      (nao ha filtro por papel: qualquer grantee extra => UNKNOWN/MIXED)
-- ---------------------------------------------------------------------
CREATE TEMP TABLE t_defacl_pub_pre(
  grantee text, grantor text, privilege_type text, is_grantable boolean
) ON COMMIT DROP;

INSERT INTO t_defacl_pub_pre
SELECT CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END,
       pg_get_userbyid(a.grantor),
       a.privilege_type::text,
       a.is_grantable
FROM pg_default_acl d
JOIN pg_namespace ns ON ns.oid = d.defaclnamespace
CROSS JOIN LATERAL aclexplode(d.defaclacl) a
WHERE d.defaclrole = 'postgres'::regrole
  AND d.defaclobjtype = 'r'
  AND ns.nspname = 'public';

CREATE TEMP TABLE t_defacl_pub_source(
  grantee text, grantor text, privilege_type text, is_grantable boolean
) ON COMMIT DROP;

INSERT INTO t_defacl_pub_source
SELECT g.r, 'postgres', p.p, false
FROM (VALUES ('anon'),('authenticated'),('service_role')) AS g(r)
CROSS JOIN (VALUES ('TRUNCATE'),('REFERENCES'),('TRIGGER'),('MAINTAIN')) AS p(p);  -- 12

-- TARGET do registro do schema public: conjunto integralmente vazio.
CREATE TEMP TABLE t_defacl_pub_target(
  grantee text, grantor text, privilege_type text, is_grantable boolean
) ON COMMIT DROP;

-- DEFAULT ACL GLOBAL (defaclnamespace = 0): deve ser vazio em PRE e POST,
-- inclusive para PUBLIC ou qualquer outro papel. Nunca e alterado.
CREATE OR REPLACE FUNCTION pg_temp.f_gate_defacl_global(_phase text)
RETURNS void LANGUAGE plpgsql AS $fn$
DECLARE n int; txt text;
BEGIN
  SELECT count(*), string_agg(
           (CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END)
           ||':'||a.privilege_type::text, ',')
    INTO n, txt
    FROM pg_default_acl d
    CROSS JOIN LATERAL aclexplode(d.defaclacl) a
   WHERE d.defaclrole = 'postgres'::regrole
     AND d.defaclobjtype = 'r'
     AND d.defaclnamespace = 0;
  IF n <> 0 THEN
    RAISE EXCEPTION 'GATE-DEFACL-GLOBAL[%]: DEFAULT ACL global nao vazio: %', _phase, txt;
  END IF;
END;
$fn$;

DO $$ BEGIN PERFORM pg_temp.f_gate_defacl_global('PRE'); END $$;

-- ---------------------------------------------------------------------
-- §12  CLASSIFICACAO DE ESTADO: SOURCE | TARGET | UNKNOWN
-- ---------------------------------------------------------------------
CREATE TEMP TABLE t_state(pre_state text) ON COMMIT DROP;

DO $$
DECLARE
  d_src int; d_tgt int; dd_src int; dd_tgt int; st text;
BEGIN
  -- diferenca simetrica ACL vs SOURCE
  SELECT count(*) INTO d_src FROM (
    (SELECT table_name, grantee, privilege_type FROM v_acl_pre_ops
     EXCEPT
     SELECT table_name, grantee, privilege_type FROM t_acl_source)
    UNION ALL
    (SELECT table_name, grantee, privilege_type FROM t_acl_source
     EXCEPT
     SELECT table_name, grantee, privilege_type FROM v_acl_pre_ops)
  ) q;

  -- diferenca simetrica ACL vs TARGET
  SELECT count(*) INTO d_tgt FROM (
    (SELECT table_name, grantee, privilege_type FROM v_acl_pre_ops
     EXCEPT
     SELECT table_name, grantee, privilege_type FROM t_acl_target)
    UNION ALL
    (SELECT table_name, grantee, privilege_type FROM t_acl_target
     EXCEPT
     SELECT table_name, grantee, privilege_type FROM v_acl_pre_ops)
  ) q;

  -- diferenca simetrica DEFAULT ACL(public) vs SOURCE (conjunto integral)
  SELECT count(*) INTO dd_src FROM (
    (SELECT grantee, grantor, privilege_type, is_grantable FROM t_defacl_pub_pre
     EXCEPT
     SELECT grantee, grantor, privilege_type, is_grantable FROM t_defacl_pub_source)
    UNION ALL
    (SELECT grantee, grantor, privilege_type, is_grantable FROM t_defacl_pub_source
     EXCEPT
     SELECT grantee, grantor, privilege_type, is_grantable FROM t_defacl_pub_pre)
  ) q;

  -- diferenca simetrica DEFAULT ACL(public) vs TARGET (vazio)
  SELECT count(*) INTO dd_tgt FROM t_defacl_pub_pre;

  IF d_src = 0 AND dd_src = 0 THEN
    st := 'SOURCE';
  ELSIF d_tgt = 0 AND dd_tgt = 0 THEN
    st := 'TARGET';
  ELSE
    RAISE EXCEPTION 'UNKNOWN/MIXED: acl_diff_source=%, acl_diff_target=%, defacl_diff_source=%, defacl_entries=%',
      d_src, d_tgt, dd_src, dd_tgt;
  END IF;

  INSERT INTO t_state(pre_state) VALUES (st);
  RAISE NOTICE 'ESTADO PRE CLASSIFICADO: %', st;
END $$;

-- ---------------------------------------------------------------------
-- §13  FINGERPRINTS PRE (14 categorias)
-- ---------------------------------------------------------------------
CREATE TEMP TABLE t_fp(phase text, name text, value text, PRIMARY KEY (phase, name)) ON COMMIT DROP;

CREATE OR REPLACE FUNCTION pg_temp.f_fingerprints(_phase text)
RETURNS void LANGUAGE plpgsql AS $fn$
DECLARE r record; acc text := ''; c bigint;
BEGIN
  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_tables', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT c.relname||';'||c.relkind::text||';'||pg_get_userbyid(c.relowner)||';'||
               c.relrowsecurity||';'||c.relforcerowsecurity AS x
        FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
        WHERE ns.nspname='public') q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_columns', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT c.relname||'.'||a.attname||';'||a.atttypid::regtype::text||';'||a.attnotnull||';'||
               coalesce(a.attidentity::text,'')||';'||coalesce(a.attgenerated::text,'')||';'||a.attnum AS x
        FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid
        JOIN pg_namespace ns ON ns.oid=c.relnamespace
        WHERE ns.nspname='public' AND c.relkind IN ('r','p') AND a.attnum>0 AND NOT a.attisdropped) q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_constraints', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT conrelid::regclass::text||';'||conname||';'||pg_get_constraintdef(oid) AS x
        FROM pg_constraint WHERE connamespace='public'::regnamespace) q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_indexes', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT schemaname||'.'||tablename||';'||indexname||';'||indexdef AS x
        FROM pg_indexes WHERE schemaname='public') q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_policies', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT schemaname||'.'||tablename||';'||policyname||';'||permissive||';'||
               coalesce(array_to_string(roles,','),'')||';'||cmd||';'||
               coalesce(qual,'')||';'||coalesce(with_check,'') AS x
        FROM pg_policies WHERE schemaname='public') q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_functions_partial', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT ns.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')'||';'||
               p.prokind::text||';'||p.prosecdef||';'||p.provolatile::text||';'||p.proisstrict||';'||
               p.proleakproof||';'||l.lanname||';'||pg_get_userbyid(p.proowner)||';'||
               coalesce(array_to_string(p.proconfig,','),'')||';'||
               coalesce(p.proacl::text,'')||';'||md5(coalesce(p.prosrc,'')) AS x
        FROM pg_proc p JOIN pg_namespace ns ON ns.oid=p.pronamespace
        JOIN pg_language l ON l.oid=p.prolang
        WHERE ns.nspname IN ('public','admin_internal')) q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_triggers', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT c.relname||';'||t.tgname||';'||pg_get_triggerdef(t.oid) AS x
        FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
        JOIN pg_namespace ns ON ns.oid=c.relnamespace
        WHERE ns.nspname='public' AND NOT t.tgisinternal) q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_enums', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT t.typname||';'||e.enumlabel||';'||e.enumsortorder AS x
        FROM pg_type t JOIN pg_enum e ON e.enumtypid=t.oid
        JOIN pg_namespace ns ON ns.oid=t.typnamespace WHERE ns.nspname='public') q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_roles', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT rolname||';'||rolsuper||';'||rolinherit||';'||rolcreaterole||';'||rolcreatedb||';'||
               rolcanlogin||';'||rolreplication||';'||rolbypassrls||';'||rolconnlimit||';'||
               coalesce(rolvaliduntil::text,'')||';'||coalesce(array_to_string(rolconfig,','),'') AS x
        FROM pg_roles) q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_memberships', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT m.roleid::regrole::text||';'||m.member::regrole::text||';'||m.grantor::regrole::text||';'||
               m.admin_option||';'||m.inherit_option||';'||m.set_option AS x
        FROM pg_auth_members m) q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_defacl', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT coalesce(ns.nspname,'-')||';'||d.defaclrole::regrole::text||';'||d.defaclobjtype||';'||
               d.defaclacl::text AS x
        FROM pg_default_acl d LEFT JOIN pg_namespace ns ON ns.oid=d.defaclnamespace) q;

  INSERT INTO t_fp(phase,name,value)
  SELECT _phase,'fp_relacl', md5(coalesce(string_agg(x,'|' ORDER BY x),''))
  FROM (SELECT c.relname||';'||coalesce(c.relacl::text,'') AS x
        FROM pg_class c JOIN pg_namespace ns ON ns.oid=c.relnamespace
        WHERE ns.nspname='public' AND c.relkind IN ('r','p')) q;

  -- rowcounts por loop EXECUTE format (sem XPath)
  FOR r IN SELECT table_name FROM t_scope ORDER BY table_name LOOP
    EXECUTE format('SELECT count(*) FROM public.%I', r.table_name) INTO c;
    acc := acc || r.table_name || '=' || c::text || '|';
  END LOOP;
  INSERT INTO t_fp(phase,name,value) VALUES (_phase,'fp_rowcounts', md5(acc));
  INSERT INTO t_fp(phase,name,value) VALUES (_phase,'fp_rowcounts_detail', acc);

  -- migrations: ABSENT tratado sem tocar a relacao
  IF to_regclass('supabase_migrations.schema_migrations') IS NULL THEN
    INSERT INTO t_fp(phase,name,value) VALUES (_phase,'fp_migrations','ABSENT');
    INSERT INTO t_fp(phase,name,value) VALUES (_phase,'fp_migrations_columns','ABSENT');
  ELSE
    DECLARE cols text; sql text; h text;
    BEGIN
      SELECT string_agg(quote_ident(column_name), ',' ORDER BY ordinal_position)
        INTO cols FROM information_schema.columns
       WHERE table_schema='supabase_migrations' AND table_name='schema_migrations';
      INSERT INTO t_fp(phase,name,value) VALUES (_phase,'fp_migrations_columns', cols);
      sql := format(
        'SELECT md5(coalesce(string_agg(t::text, ''|'' ORDER BY t::text), '''')) FROM supabase_migrations.schema_migrations t');
      EXECUTE sql INTO h;
      INSERT INTO t_fp(phase,name,value) VALUES (_phase,'fp_migrations', h);
    END;
  END IF;
END;
$fn$;

DO $$ BEGIN PERFORM pg_temp.f_fingerprints('PRE'); END $$;

-- ---------------------------------------------------------------------
-- §14  REMEDIACAO CONDICIONAL — ESTRATEGIA B, EXCLUSIVAMENTE SUBTRATIVA
-- ---------------------------------------------------------------------
DO $$
DECLARE st text; r record;
BEGIN
  SELECT pre_state INTO st FROM t_state;
  IF st <> 'SOURCE' THEN
    RAISE NOTICE 'ESTADO = % — remediacao integralmente ignorada (zero mutacoes persistentes)', st;
    RETURN;
  END IF;

  -- 1) DEFAULT PRIVILEGES: remover defaults dos tres papeis no schema public
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon';
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM authenticated';
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM service_role';

  -- 2) anon: revogacao integral nas 11 tabelas
  FOR r IN SELECT table_name FROM t_scope ORDER BY table_name LOOP
    EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon', r.table_name);
  END LOOP;

  -- 3) authenticated: revogar D/x/t/m APENAS nas dez tabelas <> raw_attendances
  FOR r IN SELECT table_name FROM t_scope
            WHERE table_name <> 'raw_attendances' ORDER BY table_name LOOP
    EXECUTE format(
      'REVOKE TRUNCATE, REFERENCES, TRIGGER, MAINTAIN ON TABLE public.%I FROM authenticated',
      r.table_name);
  END LOOP;

  -- 4) service_role e owner postgres: nenhuma alteracao. Nenhum GRANT emitido.
  RAISE NOTICE 'REMEDIACAO APLICADA (subtrativa).';
END $$;

-- ---------------------------------------------------------------------
-- §15  CAPTURA POST + GATES FINAIS
-- ---------------------------------------------------------------------
DO $$ BEGIN PERFORM pg_temp.f_gates_critical('POST'); END $$;
DO $$ BEGIN PERFORM pg_temp.f_gate_defacl_global('POST'); END $$;

CREATE TEMP TABLE t_acl_post(
  table_name text, grantee text, grantor text,
  privilege_type text, is_grantable boolean
) ON COMMIT DROP;

INSERT INTO t_acl_post
SELECT c.relname::text,
       CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_get_userbyid(a.grantee) END,
       pg_get_userbyid(a.grantor),
       a.privilege_type::text,
       a.is_grantable
FROM pg_class c
JOIN pg_namespace ns ON ns.oid = c.relnamespace
CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
WHERE ns.nspname='public' AND c.relkind IN ('r','p');

DO $$
DECLARE n int; d int;
BEGIN
  SELECT count(*) INTO n FROM t_acl_post
   WHERE grantee NOT IN ('postgres','anon','authenticated','service_role');
  IF n <> 0 THEN RAISE EXCEPTION 'POST: % entrada(s) com grantee nao admitido', n; END IF;

  SELECT count(*) INTO n FROM t_acl_post WHERE grantor <> 'postgres' OR is_grantable;
  IF n <> 0 THEN RAISE EXCEPTION 'POST: % entrada(s) com grantor invalido ou grant option', n; END IF;

  -- igualdade conjuntista com o TARGET
  SELECT count(*) INTO d FROM (
    (SELECT table_name, grantee, privilege_type FROM t_acl_post
      WHERE grantee IN ('anon','authenticated','service_role')
     EXCEPT
     SELECT table_name, grantee, privilege_type FROM t_acl_target)
    UNION ALL
    (SELECT table_name, grantee, privilege_type FROM t_acl_target
     EXCEPT
     SELECT table_name, grantee, privilege_type FROM t_acl_post
      WHERE grantee IN ('anon','authenticated','service_role'))
  ) q;
  IF d <> 0 THEN RAISE EXCEPTION 'POST: estado final difere do TARGET em % entrada(s)', d; END IF;

  -- cardinalidades 0 / 43 / 88
  SELECT count(*) INTO n FROM t_acl_post WHERE grantee='anon';
  IF n <> 0 THEN RAISE EXCEPTION 'POST: anon = % (esperado 0)', n; END IF;
  SELECT count(*) INTO n FROM t_acl_post WHERE grantee='authenticated';
  IF n <> 43 THEN RAISE EXCEPTION 'POST: authenticated = % (esperado 43)', n; END IF;
  SELECT count(*) INTO n FROM t_acl_post WHERE grantee='service_role';
  IF n <> 88 THEN RAISE EXCEPTION 'POST: service_role = % (esperado 88)', n; END IF;
  SELECT count(*) INTO n FROM t_acl_post WHERE grantee='postgres';
  IF n <> 88 THEN RAISE EXCEPTION 'POST: owner postgres = % (esperado 88)', n; END IF;

  -- DEFAULT ACL do schema public: conjunto integralmente vazio
  SELECT count(*) INTO n
    FROM pg_default_acl d2
    JOIN pg_namespace ns ON ns.oid = d2.defaclnamespace
    CROSS JOIN LATERAL aclexplode(d2.defaclacl) a
   WHERE d2.defaclrole='postgres'::regrole AND d2.defaclobjtype='r' AND ns.nspname='public';
  IF n <> 0 THEN RAISE EXCEPTION 'POST: DEFAULT ACL de public nao vazio (% entradas)', n; END IF;
END $$;

-- ---------------------------------------------------------------------
-- §16  GATE 12 — FINGERPRINTS POST: NOMES E DEPOIS VALORES
-- ---------------------------------------------------------------------
DO $$ BEGIN PERFORM pg_temp.f_fingerprints('POST'); END $$;

DO $$
DECLARE d int; st text; r record;
BEGIN
  -- 12.1 diferenca simetrica dos NOMES
  SELECT count(*) INTO d FROM (
    (SELECT name FROM t_fp WHERE phase='PRE'
     EXCEPT
     SELECT name FROM t_fp WHERE phase='POST')
    UNION ALL
    (SELECT name FROM t_fp WHERE phase='POST'
     EXCEPT
     SELECT name FROM t_fp WHERE phase='PRE')
  ) q;
  IF d <> 0 THEN
    RAISE EXCEPTION 'GATE12: conjunto de nomes de fingerprints PRE <> POST (% divergencia(s))', d;
  END IF;

  -- 12.2 comparacao de VALORES
  SELECT pre_state INTO st FROM t_state;
  FOR r IN
    SELECT a.name, a.value AS pre_v, b.value AS post_v
      FROM t_fp a JOIN t_fp b ON b.phase='POST' AND b.name=a.name
     WHERE a.phase='PRE' AND a.value IS DISTINCT FROM b.value
  LOOP
    IF st = 'SOURCE' AND r.name IN ('fp_relacl','fp_defacl') THEN
      RAISE NOTICE 'GATE12: divergencia esperada em % (remediacao aplicada)', r.name;
    ELSE
      RAISE EXCEPTION 'GATE12: fingerprint % divergiu (estado=%)', r.name, st;
    END IF;
  END LOOP;
END $$;

-- ---------------------------------------------------------------------
-- §17  RELATORIO FINAL (somente leitura)
-- ---------------------------------------------------------------------
DO $$
DECLARE st text; a int; b int; c int;
BEGIN
  SELECT pre_state INTO st FROM t_state;
  SELECT count(*) INTO a FROM t_acl_post WHERE grantee='anon';
  SELECT count(*) INTO b FROM t_acl_post WHERE grantee='authenticated';
  SELECT count(*) INTO c FROM t_acl_post WHERE grantee='service_role';
  RAISE NOTICE '=== acl-remediation-r9 CONCLUIDO === estado_pre=% | POST anon=% authenticated=% service_role=% | DEFAULT ACL public=vazio | global=vazio',
    st, a, b, c;
END $$;

-- FIM.
