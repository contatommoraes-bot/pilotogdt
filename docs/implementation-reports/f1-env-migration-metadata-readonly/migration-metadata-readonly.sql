BEGIN TRANSACTION READ ONLY;

SELECT
  'READ_ONLY_CHECK' AS check_name,
  pg_catalog.current_setting('transaction_read_only') = 'on' AS confirmed;

SELECT pg_catalog.jsonb_build_object(
  'record_type', 'Q1_SCHEMA',
  'schema_exists', EXISTS (
    SELECT 1
    FROM pg_catalog.pg_namespace AS n
    WHERE n.nspname = 'supabase_migrations'
  ),
  'has_usage', CASE
    WHEN EXISTS (
      SELECT 1
      FROM pg_catalog.pg_namespace AS n
      WHERE n.nspname = 'supabase_migrations'
    ) THEN pg_catalog.has_schema_privilege(
      current_user,
      'supabase_migrations',
      'USAGE'
    )
    ELSE NULL
  END
)::text;

SELECT pg_catalog.jsonb_build_object(
  'record_type', 'Q2_RELATION',
  'relation_exists', true,
  'relation_kind_code', c.relkind::text,
  'has_select', CASE
    WHEN c.relkind IN ('r', 'p', 'v', 'm', 'f')
      THEN pg_catalog.has_table_privilege(current_user, c.oid, 'SELECT')
    ELSE NULL
  END
)::text
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'supabase_migrations'
  AND c.relname = 'schema_migrations';

SELECT pg_catalog.jsonb_build_object(
  'record_type', 'Q3_COLUMN',
  'column_name', a.attname,
  'type_name', pg_catalog.format_type(a.atttypid, a.atttypmod),
  'not_null', a.attnotnull,
  'ordinal_position', a.attnum
)::text
FROM pg_catalog.pg_attribute AS a
JOIN pg_catalog.pg_class AS c ON c.oid = a.attrelid
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname = 'supabase_migrations'
  AND c.relname = 'schema_migrations'
  AND a.attnum > 0
  AND NOT a.attisdropped
ORDER BY a.attnum;

SELECT pg_catalog.jsonb_build_object(
  'record_type', 'Q4_EXPECTED_OBJECT',
  'relation_exists', EXISTS (
    SELECT 1
    FROM pg_catalog.pg_class AS c
    JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
    WHERE n.nspname = 'supabase_migrations'
      AND c.relname = 'schema_migrations'
  ),
  'version_column_exists', EXISTS (
    SELECT 1
    FROM pg_catalog.pg_attribute AS a
    JOIN pg_catalog.pg_class AS c ON c.oid = a.attrelid
    JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
    WHERE n.nspname = 'supabase_migrations'
      AND c.relname = 'schema_migrations'
      AND a.attname = 'version'
      AND a.attnum > 0
      AND NOT a.attisdropped
  )
)::text;

SELECT pg_catalog.jsonb_build_object(
  'record_type', 'Q5_ALTERNATIVE_RELATION_COUNT',
  'relation_kind_code', c.relkind::text,
  'candidate_count', pg_catalog.count(*)
)::text
FROM pg_catalog.pg_class AS c
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
WHERE n.nspname <> 'pg_catalog'
  AND n.nspname <> 'information_schema'
  AND n.nspname !~ '^pg_toast'
  AND n.nspname !~ '^pg_temp_'
  AND n.nspname !~ '^pg_toast_temp_'
  AND (c.relname ~* 'migration' OR c.relname ~* 'version')
GROUP BY c.relkind
ORDER BY c.relkind::text;

SELECT pg_catalog.jsonb_build_object(
  'record_type', 'Q6_ALTERNATIVE_COLUMN_COUNT',
  'relation_kind_code', c.relkind::text,
  'type_category', CASE t.typcategory
    WHEN 'A' THEN 'array'
    WHEN 'B' THEN 'boolean'
    WHEN 'C' THEN 'composite'
    WHEN 'D' THEN 'datetime'
    WHEN 'E' THEN 'enum'
    WHEN 'G' THEN 'geometric'
    WHEN 'I' THEN 'network'
    WHEN 'N' THEN 'numeric'
    WHEN 'P' THEN 'pseudo'
    WHEN 'R' THEN 'range'
    WHEN 'S' THEN 'string'
    WHEN 'T' THEN 'timespan'
    WHEN 'U' THEN 'user_defined'
    WHEN 'V' THEN 'bit_string'
    WHEN 'X' THEN 'unknown'
    WHEN 'Z' THEN 'internal'
    ELSE 'other'
  END,
  'candidate_column_count', pg_catalog.count(*)
)::text
FROM pg_catalog.pg_attribute AS a
JOIN pg_catalog.pg_class AS c ON c.oid = a.attrelid
JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
JOIN pg_catalog.pg_type AS t ON t.oid = a.atttypid
WHERE a.attnum > 0
  AND NOT a.attisdropped
  AND n.nspname <> 'pg_catalog'
  AND n.nspname <> 'information_schema'
  AND n.nspname !~ '^pg_toast'
  AND n.nspname !~ '^pg_temp_'
  AND n.nspname !~ '^pg_toast_temp_'
  AND (a.attname ~* 'migration' OR a.attname ~* 'version')
GROUP BY c.relkind, t.typcategory
ORDER BY c.relkind::text, t.typcategory::text;

ROLLBACK;
