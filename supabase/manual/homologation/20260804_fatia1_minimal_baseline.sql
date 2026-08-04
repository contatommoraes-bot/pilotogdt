BEGIN;

-- 1. Cabeçalho e escopo
-- Execução exclusiva por psql em homologação.
-- Produção é proibida.
-- Este pacote não registra schema_migrations, não aplica a foundation e
-- não aplica a migration da Fatia 1.

-- 2. Transação, timeouts e lock
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '10s';
SELECT pg_catalog.pg_advisory_xact_lock(
  pg_catalog.hashtextextended('gdt:fatia1:minimal-baseline:v1', 0)
);

-- 3. Preflight estrutural fail-closed
DO $preflight$
DECLARE
  v_marker constant text := 'gdt:fatia1:minimal-baseline:v1';
  v_function record;
BEGIN
  IF current_database() <> 'postgres' THEN
    RAISE EXCEPTION 'Ambiente inválido: database deve ser postgres.';
  END IF;
  IF current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Ambiente inválido: current_user deve ser postgres.';
  END IF;
  IF current_setting('server_version_num')::integer < 170000
     OR current_setting('server_version_num')::integer >= 180000 THEN
    RAISE EXCEPTION 'Versão incompatível: PostgreSQL 17 é obrigatório.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated'
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role'
  ) THEN
    RAISE EXCEPTION 'Roles obrigatórias ausentes.';
  END IF;

  IF to_regnamespace('public') IS NULL OR to_regnamespace('auth') IS NULL THEN
    RAISE EXCEPTION 'Schemas public ou auth ausentes.';
  END IF;
  IF to_regclass('auth.users') IS NULL THEN
    RAISE EXCEPTION 'Tabela auth.users ausente.';
  END IF;
  IF to_regprocedure('auth.uid()') IS NULL THEN
    RAISE EXCEPTION 'Função auth.uid() ausente.';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc AS p
    WHERE p.proname = 'gen_random_uuid'
      AND pg_catalog.oidvectortypes(p.proargtypes) = ''
      AND pg_catalog.pg_get_function_result(p.oid) = 'uuid'
  ) THEN
    RAISE EXCEPTION 'Função gen_random_uuid() não resolvível.';
  END IF;

  IF to_regclass('public.user_profiles') IS NULL THEN
    RAISE EXCEPTION 'Tabela public.user_profiles ausente.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'user_profiles'
      AND column_name = 'id' AND data_type = 'uuid' AND is_nullable = 'NO'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'user_profiles'
      AND column_name = 'auth_user_id' AND data_type = 'uuid' AND is_nullable = 'NO'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'user_profiles'
      AND column_name = 'role' AND data_type = 'USER-DEFINED'
      AND udt_schema = 'public' AND udt_name = 'app_role' AND is_nullable = 'NO'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'user_profiles'
      AND column_name = 'status' AND data_type = 'USER-DEFINED'
      AND udt_schema = 'public' AND udt_name = 'user_status' AND is_nullable = 'NO'
  ) THEN
    RAISE EXCEPTION 'Estrutura de public.user_profiles incompatível.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_type AS t
    JOIN pg_catalog.pg_namespace AS n ON n.oid = t.typnamespace
    WHERE n.nspname = 'public' AND t.typname = 'app_role' AND t.typtype = 'e'
      AND ARRAY['admin','supervisor','gerencia','coordenacao','supervisao','consulta']::text[]
        <@ ARRAY(
          SELECT e.enumlabel::text
          FROM pg_catalog.pg_enum AS e
          WHERE e.enumtypid = t.oid
          ORDER BY e.enumsortorder
        )
  ) THEN
    RAISE EXCEPTION 'Enum public.app_role incompatível.';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_type AS t
    JOIN pg_catalog.pg_namespace AS n ON n.oid = t.typnamespace
    WHERE n.nspname = 'public' AND t.typname = 'user_status' AND t.typtype = 'e'
      AND ARRAY['active','pending','disabled']::text[]
        <@ ARRAY(
          SELECT e.enumlabel::text
          FROM pg_catalog.pg_enum AS e
          WHERE e.enumtypid = t.oid
          ORDER BY e.enumsortorder
        )
  ) THEN
    RAISE EXCEPTION 'Enum public.user_status incompatível.';
  END IF;

  IF to_regclass('public.data_sources') IS NOT NULL
     OR to_regclass('public.import_batches') IS NOT NULL
     OR EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema = 'public' AND table_name = 'raw_attendances'
         AND column_name = 'import_batch_id'
     ) THEN
    RAISE EXCEPTION 'Objetos da foundation já existem; pacote fora de ordem.';
  END IF;

  IF to_regnamespace('admin_internal') IS NOT NULL THEN
    IF pg_catalog.obj_description(to_regnamespace('admin_internal'), 'pg_namespace')
         IS DISTINCT FROM v_marker
       OR (SELECT r.rolname
           FROM pg_catalog.pg_namespace AS n
           JOIN pg_catalog.pg_roles AS r ON r.oid = n.nspowner
           WHERE n.oid = to_regnamespace('admin_internal')) <> 'postgres'
       OR (SELECT COUNT(*)
           FROM pg_catalog.aclexplode(
             COALESCE(
               (SELECT nspacl FROM pg_catalog.pg_namespace
                WHERE oid = to_regnamespace('admin_internal')),
               pg_catalog.acldefault(
                 'n',
                 (SELECT nspowner FROM pg_catalog.pg_namespace
                  WHERE oid = to_regnamespace('admin_internal'))
               )
             )
           )) <> 2
       OR EXISTS (
         SELECT 1
         FROM pg_catalog.aclexplode(
           COALESCE(
             (SELECT nspacl FROM pg_catalog.pg_namespace
              WHERE oid = to_regnamespace('admin_internal')),
             pg_catalog.acldefault(
               'n',
               (SELECT nspowner FROM pg_catalog.pg_namespace
                WHERE oid = to_regnamespace('admin_internal'))
             )
           )
         ) AS acl
         LEFT JOIN pg_catalog.pg_roles AS grantee ON grantee.oid = acl.grantee
         LEFT JOIN pg_catalog.pg_roles AS grantor ON grantor.oid = acl.grantor
         WHERE grantee.rolname IS DISTINCT FROM 'postgres'
            OR grantor.rolname IS DISTINCT FROM 'postgres'
            OR acl.privilege_type NOT IN ('CREATE','USAGE')
            OR acl.is_grantable
       )
       OR pg_catalog.has_schema_privilege('anon', 'admin_internal', 'CREATE')
       OR pg_catalog.has_schema_privilege('anon', 'admin_internal', 'USAGE')
       OR pg_catalog.has_schema_privilege('authenticated', 'admin_internal', 'CREATE')
       OR pg_catalog.has_schema_privilege('authenticated', 'admin_internal', 'USAGE')
       OR pg_catalog.has_schema_privilege('service_role', 'admin_internal', 'CREATE')
       OR pg_catalog.has_schema_privilege('service_role', 'admin_internal', 'USAGE') THEN
      RAISE EXCEPTION 'Schema admin_internal existente não pertence ao pacote.';
    END IF;
  END IF;

  IF to_regclass('public.user_extra_permissions') IS NOT NULL THEN
    IF pg_catalog.obj_description(
         to_regclass('public.user_extra_permissions'), 'pg_class'
       ) IS DISTINCT FROM v_marker
       OR (SELECT r.rolname
           FROM pg_catalog.pg_class AS c
           JOIN pg_catalog.pg_roles AS r ON r.oid = c.relowner
           WHERE c.oid = to_regclass('public.user_extra_permissions')) <> 'postgres'
       OR (SELECT COUNT(*) = 11
           FROM information_schema.columns
           WHERE table_schema = 'public' AND table_name = 'user_extra_permissions') IS NOT TRUE
       OR EXISTS (
         SELECT expected.column_name, expected.data_type, expected.nullable
         FROM (VALUES
           ('id','uuid','NO'),
           ('user_profile_id','uuid','NO'),
           ('permission','text','NO'),
           ('granted_by','uuid','YES'),
           ('granted_at','timestamp with time zone','NO'),
           ('active','boolean','NO'),
           ('grant_reason','text','YES'),
           ('revoked_at','timestamp with time zone','YES'),
           ('revoked_by','uuid','YES'),
           ('revoke_reason','text','YES'),
           ('updated_at','timestamp with time zone','NO')
         ) AS expected(column_name, data_type, nullable)
         EXCEPT
         SELECT column_name, data_type, is_nullable
         FROM information_schema.columns
         WHERE table_schema = 'public' AND table_name = 'user_extra_permissions'
       )
       OR (SELECT COUNT(*) FROM pg_catalog.pg_attrdef
           WHERE adrelid=to_regclass('public.user_extra_permissions')) <> 4
       OR EXISTS (
         SELECT expected.column_name, expected.default_expression
         FROM (VALUES
           ('id','gen_random_uuid()'),
           ('granted_at','now()'),
           ('active','true'),
           ('updated_at','now()')
         ) AS expected(column_name, default_expression)
         EXCEPT
         SELECT a.attname, pg_catalog.pg_get_expr(d.adbin, d.adrelid)
         FROM pg_catalog.pg_attrdef AS d
         JOIN pg_catalog.pg_attribute AS a
           ON a.attrelid=d.adrelid AND a.attnum=d.adnum
         WHERE d.adrelid=to_regclass('public.user_extra_permissions')
       )
       OR NOT EXISTS (
         SELECT 1 FROM pg_catalog.pg_class AS c
         WHERE c.oid=to_regclass('public.user_extra_permissions')
           AND c.relkind='r' AND c.relrowsecurity AND NOT c.relforcerowsecurity
       )
       OR EXISTS (
         SELECT 1 FROM pg_catalog.pg_policy
         WHERE polrelid = to_regclass('public.user_extra_permissions')
       )
       OR EXISTS (
         SELECT 1 FROM pg_catalog.pg_trigger
         WHERE tgrelid=to_regclass('public.user_extra_permissions')
           AND NOT tgisinternal
       )
       OR (SELECT COUNT(*) FROM pg_catalog.pg_constraint
           WHERE conrelid=to_regclass('public.user_extra_permissions')) <> 4
       OR NOT EXISTS (
         SELECT 1 FROM pg_catalog.pg_constraint AS c
         WHERE c.conrelid = to_regclass('public.user_extra_permissions')
           AND c.contype = 'p'
           AND c.conkey=ARRAY[(SELECT attnum FROM pg_catalog.pg_attribute
             WHERE attrelid=c.conrelid AND attname='id' AND NOT attisdropped)]::smallint[]
           AND c.convalidated AND NOT c.condeferrable AND NOT c.condeferred
       )
       OR NOT EXISTS (
         SELECT 1 FROM pg_catalog.pg_constraint AS c
         WHERE c.conrelid = to_regclass('public.user_extra_permissions')
           AND c.contype = 'u'
           AND c.conkey = ARRAY[
             (SELECT attnum FROM pg_catalog.pg_attribute
              WHERE attrelid=c.conrelid AND attname='user_profile_id' AND NOT attisdropped),
             (SELECT attnum FROM pg_catalog.pg_attribute
              WHERE attrelid=c.conrelid AND attname='permission' AND NOT attisdropped)
           ]::smallint[]
           AND c.convalidated AND NOT c.condeferrable AND NOT c.condeferred
       )
       OR NOT EXISTS (
         SELECT 1 FROM pg_catalog.pg_constraint AS c
         WHERE c.conrelid = to_regclass('public.user_extra_permissions')
           AND c.contype='f' AND c.confrelid=to_regclass('public.user_profiles')
           AND c.confdeltype='c' AND c.confupdtype='a' AND c.confmatchtype='s'
           AND c.conkey=ARRAY[(SELECT attnum FROM pg_catalog.pg_attribute
             WHERE attrelid=c.conrelid AND attname='user_profile_id' AND NOT attisdropped)]::smallint[]
           AND c.confkey=ARRAY[(SELECT attnum FROM pg_catalog.pg_attribute
             WHERE attrelid=c.confrelid AND attname='id' AND NOT attisdropped)]::smallint[]
           AND c.convalidated AND NOT c.condeferrable AND NOT c.condeferred
       )
       OR NOT EXISTS (
         SELECT 1 FROM pg_catalog.pg_constraint AS c
         WHERE c.conrelid = to_regclass('public.user_extra_permissions')
           AND c.contype='f' AND c.confrelid=to_regclass('auth.users')
           AND c.confdeltype='a' AND c.confupdtype='a' AND c.confmatchtype='s'
           AND c.conkey=ARRAY[(SELECT attnum FROM pg_catalog.pg_attribute
             WHERE attrelid=c.conrelid AND attname='granted_by' AND NOT attisdropped)]::smallint[]
           AND c.confkey=ARRAY[(SELECT attnum FROM pg_catalog.pg_attribute
             WHERE attrelid=c.confrelid AND attname='id' AND NOT attisdropped)]::smallint[]
           AND c.convalidated AND NOT c.condeferrable AND NOT c.condeferred
       )
       OR (SELECT COUNT(*) FROM pg_catalog.pg_index
           WHERE indrelid=to_regclass('public.user_extra_permissions')) <> 2
       OR EXISTS (
         SELECT 1 FROM pg_catalog.pg_index AS i
         LEFT JOIN pg_catalog.pg_constraint AS c ON c.conindid=i.indexrelid
         WHERE i.indrelid=to_regclass('public.user_extra_permissions')
           AND (c.contype NOT IN ('p','u') OR NOT i.indisvalid OR NOT i.indisready
                OR i.indexprs IS NOT NULL OR i.indpred IS NOT NULL)
       )
       OR (SELECT COUNT(*)
           FROM pg_catalog.aclexplode(COALESCE(
             (SELECT relacl FROM pg_catalog.pg_class
              WHERE oid=to_regclass('public.user_extra_permissions')),
             pg_catalog.acldefault('r', (
               SELECT relowner FROM pg_catalog.pg_class
               WHERE oid=to_regclass('public.user_extra_permissions')
             ))
           ))) <> 16
       OR EXISTS (
         SELECT 1
         FROM pg_catalog.aclexplode(COALESCE(
           (SELECT relacl FROM pg_catalog.pg_class
            WHERE oid=to_regclass('public.user_extra_permissions')),
           pg_catalog.acldefault('r', (
             SELECT relowner FROM pg_catalog.pg_class
             WHERE oid=to_regclass('public.user_extra_permissions')
           ))
         )) AS acl
         LEFT JOIN pg_catalog.pg_roles AS grantee ON grantee.oid=acl.grantee
         LEFT JOIN pg_catalog.pg_roles AS grantor ON grantor.oid=acl.grantor
         WHERE grantee.rolname NOT IN ('postgres','service_role')
            OR grantor.rolname IS DISTINCT FROM 'postgres'
            OR acl.privilege_type NOT IN (
              'SELECT','INSERT','UPDATE','DELETE','TRUNCATE',
              'REFERENCES','TRIGGER','MAINTAIN'
            )
            OR acl.is_grantable
       )
       OR EXISTS (
         SELECT 1
         FROM (VALUES
           ('SELECT'),('INSERT'),('UPDATE'),('DELETE'),('TRUNCATE'),
           ('REFERENCES'),('TRIGGER'),('MAINTAIN')
         ) AS privilege(name)
         WHERE pg_catalog.has_table_privilege(
           'anon', 'public.user_extra_permissions', privilege.name
         ) OR pg_catalog.has_table_privilege(
           'authenticated', 'public.user_extra_permissions', privilege.name
         ) OR NOT pg_catalog.has_table_privilege(
           'service_role', 'public.user_extra_permissions', privilege.name
         )
       )
       OR EXISTS (
         SELECT 1 FROM pg_catalog.pg_attribute
         WHERE attrelid=to_regclass('public.user_extra_permissions')
           AND attnum>0 AND NOT attisdropped AND attacl IS NOT NULL
       ) THEN
      RAISE EXCEPTION 'Tabela user_extra_permissions existente não pertence ao pacote.';
    END IF;
  END IF;

  FOR v_function IN
    SELECT * FROM (VALUES
      ('public', 'user_has_extra_permission', 'uuid, text', '_uid uuid, _permission text', ARRAY['_uid','_permission']::text[], 'boolean', 'sql', 's', true, 'search_path=public', 0, '8c7ced80240c463c0ca56d604f41badc'),
      ('admin_internal', 'can_use_extra_permission', 'uuid, text', '_uid uuid, _perm text', ARRAY['_uid','_perm']::text[], 'boolean', 'sql', 's', true, 'search_path=public', 0, 'a79d7adb15625aae02073b6dd118b93a'),
      ('public', 'is_active_profile', 'uuid', '_uid uuid DEFAULT auth.uid()', ARRAY['_uid']::text[], 'boolean', 'sql', 's', true, 'search_path=public', 1, '62fe3d9a1464a901da76a795ca7b9c15'),
      ('public', 'can_perform_action', 'text, uuid', '_action text, _uid uuid DEFAULT auth.uid()', ARRAY['_action','_uid']::text[], 'boolean', 'plpgsql', 's', true, 'search_path=pg_catalog, public', 1, 'b90eabfed929bc0e11808effbd02f0fb')
    ) AS expected(
      schema_name, function_name, arguments, named_arguments, argument_names, result_type,
      language_name, volatility, security_definer, search_path_setting,
      default_count, body_hash
    )
  LOOP
    IF EXISTS (
      SELECT 1
      FROM pg_catalog.pg_proc AS p
      JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
      WHERE n.nspname = v_function.schema_name
        AND p.proname = v_function.function_name
    ) THEN
      IF (SELECT COUNT(*)
          FROM pg_catalog.pg_proc AS p
          JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
          WHERE n.nspname = v_function.schema_name
            AND p.proname = v_function.function_name) <> 1
         OR NOT EXISTS (
           SELECT 1
           FROM pg_catalog.pg_proc AS p
           JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
           JOIN pg_catalog.pg_language AS l ON l.oid = p.prolang
           WHERE n.nspname = v_function.schema_name
             AND p.proname = v_function.function_name
             AND pg_catalog.oidvectortypes(p.proargtypes) = v_function.arguments
             AND pg_catalog.pg_get_function_arguments(p.oid) = v_function.named_arguments
             AND p.proargnames = v_function.argument_names
             AND pg_catalog.pg_get_function_result(p.oid) = v_function.result_type
             AND l.lanname = v_function.language_name
             AND p.provolatile = v_function.volatility
             AND p.prosecdef = v_function.security_definer
             AND p.proconfig = ARRAY[v_function.search_path_setting]
             AND p.pronargdefaults = v_function.default_count
             AND (v_function.default_count = 0
                  OR pg_catalog.pg_get_expr(p.proargdefaults, 0) = 'auth.uid()')
             AND md5(regexp_replace(p.prosrc, '[[:space:]]+', '', 'g'))
                   = v_function.body_hash
             AND (SELECT r.rolname FROM pg_catalog.pg_roles AS r
                  WHERE r.oid = p.proowner) = 'postgres'
             AND pg_catalog.obj_description(p.oid, 'pg_proc') = v_marker
         ) THEN
        RAISE EXCEPTION 'Função %.% existente não pertence ao pacote.',
          v_function.schema_name, v_function.function_name;
      END IF;
    END IF;
  END LOOP;

  IF to_regprocedure('public.user_has_extra_permission(uuid,text)') IS NOT NULL
     AND (
       pg_catalog.has_function_privilege('anon', 'public.user_has_extra_permission(uuid,text)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'public.user_has_extra_permission(uuid,text)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('service_role', 'public.user_has_extra_permission(uuid,text)', 'EXECUTE')
     ) THEN
    RAISE EXCEPTION 'ACL existente incompatível para user_has_extra_permission.';
  END IF;
  IF to_regprocedure('admin_internal.can_use_extra_permission(uuid,text)') IS NOT NULL
     AND (
       pg_catalog.has_function_privilege('anon', 'admin_internal.can_use_extra_permission(uuid,text)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('authenticated', 'admin_internal.can_use_extra_permission(uuid,text)', 'EXECUTE')
       OR pg_catalog.has_function_privilege('service_role', 'admin_internal.can_use_extra_permission(uuid,text)', 'EXECUTE')
     ) THEN
    RAISE EXCEPTION 'ACL existente incompatível para can_use_extra_permission.';
  END IF;
  IF to_regprocedure('public.is_active_profile(uuid)') IS NOT NULL
     AND (
       pg_catalog.has_function_privilege('anon', 'public.is_active_profile(uuid)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.is_active_profile(uuid)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('service_role', 'public.is_active_profile(uuid)', 'EXECUTE')
     ) THEN
    RAISE EXCEPTION 'ACL existente incompatível para is_active_profile.';
  END IF;
  IF to_regprocedure('public.can_perform_action(text,uuid)') IS NOT NULL
     AND (
       pg_catalog.has_function_privilege('anon', 'public.can_perform_action(text,uuid)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('authenticated', 'public.can_perform_action(text,uuid)', 'EXECUTE')
       OR NOT pg_catalog.has_function_privilege('service_role', 'public.can_perform_action(text,uuid)', 'EXECUTE')
     ) THEN
    RAISE EXCEPTION 'ACL existente incompatível para can_perform_action.';
  END IF;

  IF EXISTS (
    WITH expected(function_oid, allowed_roles) AS (
      VALUES
        (to_regprocedure('public.user_has_extra_permission(uuid,text)'), ARRAY['postgres','service_role']::text[]),
        (to_regprocedure('admin_internal.can_use_extra_permission(uuid,text)'), ARRAY['postgres']::text[]),
        (to_regprocedure('public.is_active_profile(uuid)'), ARRAY['postgres','authenticated','service_role']::text[]),
        (to_regprocedure('public.can_perform_action(text,uuid)'), ARRAY['postgres','authenticated','service_role']::text[])
    ), direct_acl AS (
      SELECT e.function_oid, e.allowed_roles, grantee.rolname AS grantee,
             grantor.rolname AS grantor, acl.privilege_type, acl.is_grantable
      FROM expected AS e
      JOIN pg_catalog.pg_proc AS p ON p.oid=e.function_oid
      CROSS JOIN LATERAL pg_catalog.aclexplode(
        COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))
      ) AS acl
      LEFT JOIN pg_catalog.pg_roles AS grantee ON grantee.oid=acl.grantee
      LEFT JOIN pg_catalog.pg_roles AS grantor ON grantor.oid=acl.grantor
    ), direct_summary AS (
      SELECT e.function_oid, e.allowed_roles,
             COUNT(d.function_oid) AS acl_count,
             COUNT(DISTINCT d.grantee) FILTER (
               WHERE d.grantee=ANY(e.allowed_roles)
             ) AS expected_grantee_count,
             COALESCE(bool_or(
               d.grantee IS NULL OR d.grantee<>ALL(e.allowed_roles)
               OR d.grantor IS DISTINCT FROM 'postgres'
               OR d.privilege_type<>'EXECUTE' OR d.is_grantable
             ), true) AS invalid_acl
      FROM expected AS e
      LEFT JOIN direct_acl AS d ON d.function_oid=e.function_oid
      WHERE e.function_oid IS NOT NULL
      GROUP BY e.function_oid, e.allowed_roles
    ), effective AS (
      SELECT e.function_oid, e.allowed_roles, role_name,
             pg_catalog.has_function_privilege(role_name, e.function_oid, 'EXECUTE') AS can_execute
      FROM expected AS e
      CROSS JOIN (VALUES ('postgres'),('anon'),('authenticated'),('service_role')) AS roles(role_name)
      WHERE e.function_oid IS NOT NULL
    )
    SELECT 1 FROM direct_summary
    WHERE acl_count<>cardinality(allowed_roles)
       OR expected_grantee_count<>cardinality(allowed_roles)
       OR invalid_acl
    UNION ALL
    SELECT 1 FROM effective
    WHERE can_execute IS DISTINCT FROM (role_name=ANY(allowed_roles))
  ) THEN
    RAISE EXCEPTION 'ACL direta ou efetiva existente das funções é incompatível.';
  END IF;
END
$preflight$;

-- 4. Schema interno
DO $create_schema$
BEGIN
  IF to_regnamespace('admin_internal') IS NULL THEN
    EXECUTE 'CREATE SCHEMA admin_internal AUTHORIZATION postgres';
  END IF;
END
$create_schema$;
REVOKE ALL ON SCHEMA admin_internal FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON SCHEMA admin_internal IS 'gdt:fatia1:minimal-baseline:v1';

-- 5. Tabela de permissões extras
DO $create_table$
BEGIN
  IF to_regclass('public.user_extra_permissions') IS NULL THEN
    EXECUTE $sql$
      CREATE TABLE public.user_extra_permissions (
        id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
        user_profile_id uuid NOT NULL
          REFERENCES public.user_profiles(id) ON DELETE CASCADE,
        permission text NOT NULL,
        granted_by uuid REFERENCES auth.users(id),
        granted_at timestamptz NOT NULL DEFAULT now(),
        active boolean NOT NULL DEFAULT true,
        grant_reason text,
        revoked_at timestamptz,
        revoked_by uuid,
        revoke_reason text,
        updated_at timestamptz NOT NULL DEFAULT now(),
        UNIQUE (user_profile_id, permission)
      )
    $sql$;
  END IF;
END
$create_table$;
ALTER TABLE public.user_extra_permissions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.user_extra_permissions FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.user_extra_permissions TO service_role;
COMMENT ON TABLE public.user_extra_permissions IS 'gdt:fatia1:minimal-baseline:v1';

-- 6. Helpers de permissões
DO $create_permission_helpers$
BEGIN
  IF to_regprocedure('public.user_has_extra_permission(uuid,text)') IS NULL THEN
    EXECUTE $sql$
      CREATE FUNCTION public.user_has_extra_permission(_uid uuid, _permission text)
      RETURNS boolean
      LANGUAGE sql
      STABLE SECURITY DEFINER
      SET search_path = 'public'
      AS $body$
        SELECT EXISTS (
          SELECT 1 FROM public.user_extra_permissions uep
          JOIN public.user_profiles p ON p.id = uep.user_profile_id
          WHERE p.auth_user_id = _uid
            AND p.status = 'active'
            AND uep.permission = _permission
            AND uep.active = true
        );
      $body$
    $sql$;
  END IF;

  IF to_regprocedure('admin_internal.can_use_extra_permission(uuid,text)') IS NULL THEN
    EXECUTE $sql$
      CREATE FUNCTION admin_internal.can_use_extra_permission(_uid uuid, _perm text)
      RETURNS boolean
      LANGUAGE sql STABLE SECURITY DEFINER
      SET search_path = public
      AS $body$
        SELECT EXISTS(
          SELECT 1 FROM public.user_profiles p
          WHERE p.auth_user_id = _uid
            AND p.status = 'active'
            AND p.role::text IN ('admin','gerencia','coordenacao')
        ) AND public.user_has_extra_permission(_uid, _perm);
      $body$
    $sql$;
  END IF;
END
$create_permission_helpers$;

COMMENT ON FUNCTION public.user_has_extra_permission(uuid, text)
  IS 'gdt:fatia1:minimal-baseline:v1';
COMMENT ON FUNCTION admin_internal.can_use_extra_permission(uuid, text)
  IS 'gdt:fatia1:minimal-baseline:v1';

-- 7. Helpers públicos
DO $create_public_helpers$
BEGIN
  IF to_regprocedure('public.is_active_profile(uuid)') IS NULL THEN
    EXECUTE $sql$
      CREATE FUNCTION public.is_active_profile(_uid uuid DEFAULT auth.uid())
      RETURNS boolean
      LANGUAGE sql
      STABLE SECURITY DEFINER
      SET search_path = public
      AS $body$
        SELECT EXISTS (
          SELECT 1 FROM public.user_profiles p
          WHERE p.auth_user_id = _uid AND p.status = 'active'
        );
      $body$
    $sql$;
  END IF;

  IF to_regprocedure('public.can_perform_action(text,uuid)') IS NULL THEN
    EXECUTE $sql$
      CREATE FUNCTION public.can_perform_action(_action text, _uid uuid DEFAULT auth.uid())
      RETURNS boolean
      LANGUAGE plpgsql
      STABLE SECURITY DEFINER
      SET search_path TO 'pg_catalog', 'public'
      AS $body$
      DECLARE v_role text; v_status text;
      BEGIN
        SELECT role::text, status INTO v_role, v_status
          FROM public.user_profiles WHERE auth_user_id = _uid LIMIT 1;
        IF v_role IS NULL OR v_status <> 'active' THEN RETURN false; END IF;
        IF v_role = 'admin' THEN RETURN true; END IF;
        IF v_role = 'consulta' THEN RETURN false; END IF;

        IF _action = 'manage_downtime_codes' THEN
          IF v_role = 'gerencia' THEN RETURN true; END IF;
          RETURN public.user_has_extra_permission(_uid, 'manage_downtime_codes');
        END IF;

        IF _action = 'manage_service_groups' THEN
          IF v_role = 'gerencia' THEN RETURN true; END IF;
          RETURN public.user_has_extra_permission(_uid, 'manage_service_groups');
        END IF;

        IF _action = 'view_technicians' THEN
          RETURN v_role IN ('gerencia','coordenacao','supervisao','supervisor');
        END IF;

        IF _action = 'manage_technicians' THEN
          IF v_role = 'gerencia' THEN RETURN true; END IF;
          IF v_role = 'coordenacao' THEN
            RETURN admin_internal.can_use_extra_permission(_uid, 'manage_technicians');
          END IF;
          RETURN false;
        END IF;

        IF v_role = 'gerencia' THEN
          RETURN _action IN ('import','consolidate','manage_base','fix_geo','retry_geocode','calculate_route','add_manual_stop','exclude_waypoint','edit_sequence','approve_route','reopen_route','manage_teams','manage_operational_areas');
        END IF;
        IF v_role = 'coordenacao' THEN
          RETURN _action IN ('import','consolidate','manage_base','fix_geo','retry_geocode','calculate_route','add_manual_stop','exclude_waypoint','edit_sequence','approve_route','reopen_route','manage_teams','manage_operational_areas');
        END IF;
        IF v_role IN ('supervisao','supervisor') THEN
          RETURN _action IN ('manage_base','fix_geo','retry_geocode','calculate_route','add_manual_stop','exclude_waypoint','edit_sequence','approve_route');
        END IF;

        RETURN false;
      END;
      $body$
    $sql$;
  END IF;
END
$create_public_helpers$;

COMMENT ON FUNCTION public.is_active_profile(uuid)
  IS 'gdt:fatia1:minimal-baseline:v1';
COMMENT ON FUNCTION public.can_perform_action(text, uuid)
  IS 'gdt:fatia1:minimal-baseline:v1';

-- 8. Grants e revokes
REVOKE EXECUTE ON FUNCTION public.user_has_extra_permission(uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.user_has_extra_permission(uuid, text)
  TO service_role;

REVOKE EXECUTE ON FUNCTION admin_internal.can_use_extra_permission(uuid, text)
  FROM PUBLIC, anon, authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.is_active_profile(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_active_profile(uuid)
  TO authenticated, service_role;

REVOKE EXECUTE ON FUNCTION public.can_perform_action(text, uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_perform_action(text, uuid)
  TO authenticated, service_role;

-- 9. Validação final fail-closed
DO $final_validation$
DECLARE
  v_marker constant text := 'gdt:fatia1:minimal-baseline:v1';
  v_function record;
BEGIN
  IF to_regnamespace('admin_internal') IS NULL
     OR pg_catalog.obj_description(
          to_regnamespace('admin_internal'), 'pg_namespace'
        ) IS DISTINCT FROM v_marker
     OR (SELECT r.rolname
         FROM pg_catalog.pg_namespace AS n
         JOIN pg_catalog.pg_roles AS r ON r.oid = n.nspowner
         WHERE n.oid = to_regnamespace('admin_internal')) <> 'postgres' THEN
    RAISE EXCEPTION 'Validação final falhou para schema admin_internal.';
  END IF;

  IF (SELECT COUNT(*)
      FROM pg_catalog.aclexplode(
        COALESCE(
          (SELECT nspacl FROM pg_catalog.pg_namespace
           WHERE oid = to_regnamespace('admin_internal')),
          pg_catalog.acldefault(
            'n',
            (SELECT nspowner FROM pg_catalog.pg_namespace
             WHERE oid = to_regnamespace('admin_internal'))
          )
        )
      )) <> 2
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(
         COALESCE(
           (SELECT nspacl FROM pg_catalog.pg_namespace
            WHERE oid = to_regnamespace('admin_internal')),
           pg_catalog.acldefault(
             'n',
             (SELECT nspowner FROM pg_catalog.pg_namespace
              WHERE oid = to_regnamespace('admin_internal'))
           )
         )
       ) AS acl
       LEFT JOIN pg_catalog.pg_roles AS grantee ON grantee.oid = acl.grantee
       LEFT JOIN pg_catalog.pg_roles AS grantor ON grantor.oid = acl.grantor
       WHERE grantee.rolname IS DISTINCT FROM 'postgres'
          OR grantor.rolname IS DISTINCT FROM 'postgres'
          OR acl.privilege_type NOT IN ('CREATE','USAGE')
          OR acl.is_grantable
     )
     OR pg_catalog.has_schema_privilege('anon', 'admin_internal', 'CREATE')
     OR pg_catalog.has_schema_privilege('anon', 'admin_internal', 'USAGE')
     OR pg_catalog.has_schema_privilege('authenticated', 'admin_internal', 'CREATE')
     OR pg_catalog.has_schema_privilege('authenticated', 'admin_internal', 'USAGE')
     OR pg_catalog.has_schema_privilege('service_role', 'admin_internal', 'CREATE')
     OR pg_catalog.has_schema_privilege('service_role', 'admin_internal', 'USAGE') THEN
    RAISE EXCEPTION 'ACL final incompatível para schema admin_internal.';
  END IF;

  IF to_regclass('public.user_extra_permissions') IS NULL
     OR pg_catalog.obj_description(
          to_regclass('public.user_extra_permissions'), 'pg_class'
        ) IS DISTINCT FROM v_marker
     OR (SELECT r.rolname
         FROM pg_catalog.pg_class AS c
         JOIN pg_catalog.pg_roles AS r ON r.oid = c.relowner
         WHERE c.oid = to_regclass('public.user_extra_permissions')) <> 'postgres'
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_class AS c
       WHERE c.oid=to_regclass('public.user_extra_permissions')
         AND c.relkind='r' AND c.relrowsecurity AND NOT c.relforcerowsecurity
     )
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_policy
       WHERE polrelid = to_regclass('public.user_extra_permissions')
     ) THEN
    RAISE EXCEPTION 'Validação final falhou para user_extra_permissions.';
  END IF;

  IF (SELECT COUNT(*) = 11
      FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'user_extra_permissions') IS NOT TRUE
     OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='id' AND data_type='uuid' AND is_nullable='NO'
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='user_profile_id' AND data_type='uuid' AND is_nullable='NO'
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='permission' AND data_type='text' AND is_nullable='NO'
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='granted_by' AND data_type='uuid' AND is_nullable='YES'
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='granted_at' AND data_type='timestamp with time zone'
         AND is_nullable='NO'
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='active' AND data_type='boolean' AND is_nullable='NO'
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='grant_reason' AND data_type='text' AND is_nullable='YES'
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='revoked_at' AND data_type='timestamp with time zone'
         AND is_nullable='YES'
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='revoked_by' AND data_type='uuid' AND is_nullable='YES'
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='revoke_reason' AND data_type='text' AND is_nullable='YES'
     ) OR NOT EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema='public' AND table_name='user_extra_permissions'
         AND column_name='updated_at' AND data_type='timestamp with time zone'
         AND is_nullable='NO'
     ) OR (SELECT COUNT(*) FROM pg_catalog.pg_attrdef
           WHERE adrelid=to_regclass('public.user_extra_permissions')) <> 4
     OR EXISTS (
       SELECT expected.column_name, expected.default_expression
       FROM (VALUES
         ('id','gen_random_uuid()'),
         ('granted_at','now()'),
         ('active','true'),
         ('updated_at','now()')
       ) AS expected(column_name, default_expression)
       EXCEPT
       SELECT a.attname, pg_catalog.pg_get_expr(d.adbin, d.adrelid)
       FROM pg_catalog.pg_attrdef AS d
       JOIN pg_catalog.pg_attribute AS a
         ON a.attrelid=d.adrelid AND a.attnum=d.adnum
       WHERE d.adrelid=to_regclass('public.user_extra_permissions')
     ) THEN
    RAISE EXCEPTION 'Colunas de user_extra_permissions incompatíveis.';
  END IF;

  IF (SELECT COUNT(*) FROM pg_catalog.pg_constraint
      WHERE conrelid=to_regclass('public.user_extra_permissions')) <> 4
  OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_trigger
    WHERE tgrelid=to_regclass('public.user_extra_permissions')
      AND NOT tgisinternal
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint AS c
    WHERE c.conrelid = to_regclass('public.user_extra_permissions')
      AND c.contype = 'p'
      AND c.conkey = ARRAY[
        (SELECT attnum FROM pg_catalog.pg_attribute
         WHERE attrelid = c.conrelid AND attname = 'id' AND NOT attisdropped)
      ]::smallint[]
      AND c.convalidated AND NOT c.condeferrable AND NOT c.condeferred
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint AS c
    WHERE c.conrelid = to_regclass('public.user_extra_permissions')
      AND c.contype = 'u'
      AND c.conkey = ARRAY[
        (SELECT attnum FROM pg_catalog.pg_attribute
         WHERE attrelid = c.conrelid AND attname = 'user_profile_id' AND NOT attisdropped),
        (SELECT attnum FROM pg_catalog.pg_attribute
         WHERE attrelid = c.conrelid AND attname = 'permission' AND NOT attisdropped)
      ]::smallint[]
      AND c.convalidated AND NOT c.condeferrable AND NOT c.condeferred
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint AS c
    WHERE c.conrelid = to_regclass('public.user_extra_permissions')
      AND c.contype = 'f' AND c.confrelid = to_regclass('public.user_profiles')
      AND c.confdeltype = 'c' AND c.confupdtype='a' AND c.confmatchtype='s'
      AND c.conkey = ARRAY[
        (SELECT attnum FROM pg_catalog.pg_attribute
         WHERE attrelid = c.conrelid AND attname = 'user_profile_id' AND NOT attisdropped)
      ]::smallint[]
      AND c.confkey = ARRAY[
        (SELECT attnum FROM pg_catalog.pg_attribute
         WHERE attrelid = c.confrelid AND attname = 'id' AND NOT attisdropped)
      ]::smallint[]
      AND c.convalidated AND NOT c.condeferrable AND NOT c.condeferred
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_constraint AS c
    WHERE c.conrelid = to_regclass('public.user_extra_permissions')
      AND c.contype = 'f' AND c.confrelid = to_regclass('auth.users')
      AND c.confdeltype = 'a' AND c.confupdtype='a' AND c.confmatchtype='s'
      AND c.conkey = ARRAY[
        (SELECT attnum FROM pg_catalog.pg_attribute
         WHERE attrelid = c.conrelid AND attname = 'granted_by' AND NOT attisdropped)
      ]::smallint[]
      AND c.confkey = ARRAY[
        (SELECT attnum FROM pg_catalog.pg_attribute
         WHERE attrelid = c.confrelid AND attname = 'id' AND NOT attisdropped)
      ]::smallint[]
      AND c.convalidated AND NOT c.condeferrable AND NOT c.condeferred
  ) OR (SELECT COUNT(*) FROM pg_catalog.pg_index
        WHERE indrelid=to_regclass('public.user_extra_permissions')) <> 2
  OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_index AS i
    LEFT JOIN pg_catalog.pg_constraint AS c ON c.conindid=i.indexrelid
    WHERE i.indrelid=to_regclass('public.user_extra_permissions')
      AND (c.contype NOT IN ('p','u') OR NOT i.indisvalid OR NOT i.indisready
           OR i.indexprs IS NOT NULL OR i.indpred IS NOT NULL)
  ) THEN
    RAISE EXCEPTION 'Constraints de user_extra_permissions incompatíveis.';
  END IF;

  IF (SELECT COUNT(*)
      FROM pg_catalog.aclexplode(COALESCE(
        (SELECT relacl FROM pg_catalog.pg_class
         WHERE oid=to_regclass('public.user_extra_permissions')),
        pg_catalog.acldefault('r', (
          SELECT relowner FROM pg_catalog.pg_class
          WHERE oid=to_regclass('public.user_extra_permissions')
        ))
      ))) <> 16
     OR EXISTS (
       SELECT 1
       FROM pg_catalog.aclexplode(COALESCE(
         (SELECT relacl FROM pg_catalog.pg_class
          WHERE oid=to_regclass('public.user_extra_permissions')),
         pg_catalog.acldefault('r', (
           SELECT relowner FROM pg_catalog.pg_class
           WHERE oid=to_regclass('public.user_extra_permissions')
         ))
       )) AS acl
       LEFT JOIN pg_catalog.pg_roles AS grantee ON grantee.oid=acl.grantee
       LEFT JOIN pg_catalog.pg_roles AS grantor ON grantor.oid=acl.grantor
       WHERE grantee.rolname NOT IN ('postgres','service_role')
          OR grantor.rolname IS DISTINCT FROM 'postgres'
          OR acl.privilege_type NOT IN (
            'SELECT','INSERT','UPDATE','DELETE','TRUNCATE',
            'REFERENCES','TRIGGER','MAINTAIN'
          )
          OR acl.is_grantable
     )
     OR EXISTS (
       SELECT 1
       FROM (VALUES
         ('SELECT'),('INSERT'),('UPDATE'),('DELETE'),('TRUNCATE'),
         ('REFERENCES'),('TRIGGER'),('MAINTAIN')
       ) AS privilege(name)
       WHERE pg_catalog.has_table_privilege(
         'anon', 'public.user_extra_permissions', privilege.name
       ) OR pg_catalog.has_table_privilege(
         'authenticated', 'public.user_extra_permissions', privilege.name
       ) OR NOT pg_catalog.has_table_privilege(
         'service_role', 'public.user_extra_permissions', privilege.name
       )
     )
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_attribute
       WHERE attrelid=to_regclass('public.user_extra_permissions')
         AND attnum>0 AND NOT attisdropped AND attacl IS NOT NULL
     ) THEN
    RAISE EXCEPTION 'ACL final incompatível para user_extra_permissions.';
  END IF;

  FOR v_function IN
    SELECT * FROM (VALUES
      ('public', 'user_has_extra_permission', 'uuid, text', '_uid uuid, _permission text', ARRAY['_uid','_permission']::text[], 'boolean', 'sql', 's', true, 'search_path=public', 0, '8c7ced80240c463c0ca56d604f41badc'),
      ('admin_internal', 'can_use_extra_permission', 'uuid, text', '_uid uuid, _perm text', ARRAY['_uid','_perm']::text[], 'boolean', 'sql', 's', true, 'search_path=public', 0, 'a79d7adb15625aae02073b6dd118b93a'),
      ('public', 'is_active_profile', 'uuid', '_uid uuid DEFAULT auth.uid()', ARRAY['_uid']::text[], 'boolean', 'sql', 's', true, 'search_path=public', 1, '62fe3d9a1464a901da76a795ca7b9c15'),
      ('public', 'can_perform_action', 'text, uuid', '_action text, _uid uuid DEFAULT auth.uid()', ARRAY['_action','_uid']::text[], 'boolean', 'plpgsql', 's', true, 'search_path=pg_catalog, public', 1, 'b90eabfed929bc0e11808effbd02f0fb')
    ) AS expected(
      schema_name, function_name, arguments, named_arguments, argument_names, result_type,
      language_name, volatility, security_definer, search_path_setting,
      default_count, body_hash
    )
  LOOP
    IF (SELECT COUNT(*)
        FROM pg_catalog.pg_proc AS p
        JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
        WHERE n.nspname = v_function.schema_name
          AND p.proname = v_function.function_name) <> 1
       OR NOT EXISTS (
         SELECT 1
         FROM pg_catalog.pg_proc AS p
         JOIN pg_catalog.pg_namespace AS n ON n.oid = p.pronamespace
         JOIN pg_catalog.pg_language AS l ON l.oid = p.prolang
         JOIN pg_catalog.pg_roles AS owner_role ON owner_role.oid = p.proowner
         WHERE n.nspname = v_function.schema_name
           AND p.proname = v_function.function_name
           AND pg_catalog.oidvectortypes(p.proargtypes) = v_function.arguments
           AND pg_catalog.pg_get_function_arguments(p.oid) = v_function.named_arguments
           AND p.proargnames = v_function.argument_names
           AND pg_catalog.pg_get_function_result(p.oid) = v_function.result_type
           AND l.lanname = v_function.language_name
           AND p.provolatile = v_function.volatility
           AND p.prosecdef = v_function.security_definer
           AND p.proconfig = ARRAY[v_function.search_path_setting]
           AND p.pronargdefaults = v_function.default_count
           AND (v_function.default_count = 0
                OR pg_catalog.pg_get_expr(p.proargdefaults, 0) = 'auth.uid()')
           AND md5(regexp_replace(p.prosrc, '[[:space:]]+', '', 'g'))
                 = v_function.body_hash
           AND owner_role.rolname = 'postgres'
           AND pg_catalog.obj_description(p.oid, 'pg_proc') = v_marker
       ) THEN
      RAISE EXCEPTION 'Validação final falhou para função %.%.',
        v_function.schema_name, v_function.function_name;
    END IF;
  END LOOP;

  IF pg_catalog.has_function_privilege('anon', 'public.user_has_extra_permission(uuid,text)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated', 'public.user_has_extra_permission(uuid,text)', 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role', 'public.user_has_extra_permission(uuid,text)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', 'admin_internal.can_use_extra_permission(uuid,text)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('authenticated', 'admin_internal.can_use_extra_permission(uuid,text)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role', 'admin_internal.can_use_extra_permission(uuid,text)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', 'public.is_active_profile(uuid)', 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated', 'public.is_active_profile(uuid)', 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role', 'public.is_active_profile(uuid)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', 'public.can_perform_action(text,uuid)', 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated', 'public.can_perform_action(text,uuid)', 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('service_role', 'public.can_perform_action(text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Privilégios finais das funções incompatíveis.';
  END IF;

  IF EXISTS (
    WITH expected(function_oid, allowed_roles) AS (
      VALUES
        (to_regprocedure('public.user_has_extra_permission(uuid,text)'), ARRAY['postgres','service_role']::text[]),
        (to_regprocedure('admin_internal.can_use_extra_permission(uuid,text)'), ARRAY['postgres']::text[]),
        (to_regprocedure('public.is_active_profile(uuid)'), ARRAY['postgres','authenticated','service_role']::text[]),
        (to_regprocedure('public.can_perform_action(text,uuid)'), ARRAY['postgres','authenticated','service_role']::text[])
    ), direct_acl AS (
      SELECT e.function_oid, e.allowed_roles, grantee.rolname AS grantee,
             grantor.rolname AS grantor, acl.privilege_type, acl.is_grantable
      FROM expected AS e
      JOIN pg_catalog.pg_proc AS p ON p.oid=e.function_oid
      CROSS JOIN LATERAL pg_catalog.aclexplode(
        COALESCE(p.proacl, pg_catalog.acldefault('f', p.proowner))
      ) AS acl
      LEFT JOIN pg_catalog.pg_roles AS grantee ON grantee.oid=acl.grantee
      LEFT JOIN pg_catalog.pg_roles AS grantor ON grantor.oid=acl.grantor
    ), direct_summary AS (
      SELECT e.function_oid, e.allowed_roles,
             COUNT(d.function_oid) AS acl_count,
             COUNT(DISTINCT d.grantee) FILTER (
               WHERE d.grantee=ANY(e.allowed_roles)
             ) AS expected_grantee_count,
             COALESCE(bool_or(
               d.grantee IS NULL OR d.grantee<>ALL(e.allowed_roles)
               OR d.grantor IS DISTINCT FROM 'postgres'
               OR d.privilege_type<>'EXECUTE' OR d.is_grantable
             ), true) AS invalid_acl
      FROM expected AS e
      LEFT JOIN direct_acl AS d ON d.function_oid=e.function_oid
      GROUP BY e.function_oid, e.allowed_roles
    ), effective AS (
      SELECT e.function_oid, e.allowed_roles, role_name,
             pg_catalog.has_function_privilege(role_name, e.function_oid, 'EXECUTE') AS can_execute
      FROM expected AS e
      CROSS JOIN (VALUES ('postgres'),('anon'),('authenticated'),('service_role')) AS roles(role_name)
    )
    SELECT 1 FROM direct_summary
    WHERE acl_count<>cardinality(allowed_roles)
       OR expected_grantee_count<>cardinality(allowed_roles)
       OR invalid_acl
    UNION ALL
    SELECT 1 FROM effective
    WHERE can_execute IS DISTINCT FROM (role_name=ANY(allowed_roles))
  ) THEN
    RAISE EXCEPTION 'ACL direta ou efetiva final das funções é incompatível.';
  END IF;

  IF to_regclass('public.data_sources') IS NOT NULL
     OR to_regclass('public.import_batches') IS NOT NULL
     OR EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema = 'public' AND table_name = 'raw_attendances'
         AND column_name = 'import_batch_id'
     ) THEN
    RAISE EXCEPTION 'Objetos fora do escopo foram detectados.';
  END IF;
END
$final_validation$;

-- 10. Commit
COMMIT;
