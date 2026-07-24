-- =====================================================================
-- F1-test-plan-r3.1.sql
-- PCP INGEST v1 — FASE F1 — PLANO DE TESTES DOCUMENTAL (Turno C)
--
-- Status:                RASCUNHO DOCUMENTAL.
-- F1-EXEC:               NÃO INICIADA e NÃO AUTORIZADA.
-- Executar SQL agora:    PROIBIDO (nem local, nem remoto).
--
-- Sub-turno corrente:    C.1.d (fechamento documental).
--                        Escopo desta entrega, exclusivamente:
--                          * T59 reescrito como verificação comportamental
--                            real da primitiva de hash (public.pcp_hash_token)
--                            — fórmula, tamanho, separação de domínios,
--                            determinismo e comportamento STRICT.
--                          * T60 reescrito como gate final real pré-rollback
--                            — assinaturas das seis RPCs F1, presença única
--                            de data_sources.code='connect' com active=true,
--                            estrutura mínima (tabelas, ENUMs, triggers,
--                            colunas F1 de import_batches), segurança
--                            (SECURITY DEFINER, owner=postgres, EXECUTE
--                            restrito a service_role).
--                          * T29 movido MECANICAMENTE para o final da suíte
--                            (após T60), sem alteração de bytes internos.
--                          * Cabeçalho e rodapé atualizados apenas para
--                            refletir o Sub-turno corrente.
--                        Nada mais foi alterado. Byte a byte preservados:
--                          * todos os helpers (originais e adicionados no
--                            C.1.c);
--                          * T1..T28;
--                          * T30..T58;
--                          * o conteúdo executável do T29 (heading, corpo,
--                            BEGIN/COMMIT internos e verificações
--                            pós-rollback).
--
-- Sub-turnos anteriores:
--   * C.1.c APROVADO E CONGELADO (T21..T27 e T30..T58, helpers C.1.c).
--   * C.1.b APROVADO E CONGELADO (helpers pg_temp e T1..T20).
--   * C.1.a APROVADO E CONGELADO (baseline mecânica, T28 fixture normativa).
--
-- Estado geral do Turno C:
--   * Turno C AINDA AGUARDANDO AUDITORIA FINAL INDEPENDENTE.
--   * A Lovable NÃO autoaprova o C.1.d nem o Turno C.
--   * F1-EXEC NÃO INICIADA e NÃO AUTORIZADA.
--
-- Base normativa congelada:
--   * F0-4-pre-f1-architectural-decisions-r1.md  (APROVADO)
--   * F1-technical-plan-r2-final.md              (APROVADO — erratas E1..E6)
--   * F1-schema-preflight-r3.1.md                (Turno A.4.1 APROVADO)
--       SHA-256 = 8323560c101de1749da00b360757f0a5df7bca0a6af0d865a66a4b98bc7af0f2
--   * F1-migration-draft-r3.1.sql                (Turno B.2 APROVADO)
--       SHA-256 = 6796e0ff9649646b27303d768d5ee39385d6658e4db64143d62772ca58ee7419
--       marcador BEGIN linha 1721
--       marcador END   linha 1832
--   * F1-sql-review-manifest-r3.1.md             (C.1.a.4 APROVADO)
--       Baseline mecânica congelada é a fonte única de verdade normativa.
--
-- Este arquivo contém fisicamente os testes T1..T60. Nenhum teste é
-- coberto apenas por comentário, referência ou manifesto. T29 é o último
-- teste físico da suíte e incorpora literalmente o rollback executável
-- extraído entre os marcadores literais do migration draft indicado
-- (extração byte a byte, apenas as duas linhas de marcador são omitidas).
--
-- Ordem física após C.1.d:
--   T1..T28 → T30..T60 → T29 → rodapé.
--
-- Convenções (inalteradas):
--   * Sintaxe válida: DO $tag$ DECLARE ... BEGIN ... END $tag$;
--     Proibido: DO ... BEGIN DECLARE ... BEGIN.
--   * PROIBIDO declarar FUNCTION/PROCEDURE dentro do DECLARE de DO.
--     Toda lógica auxiliar vive em helpers pg_temp criados UMA vez
--     antes de T1 (e um bloco C.1.c adicional imediatamente antes de T21).
--   * RPCs jsonb são chamadas exclusivamente via SELECT ... INTO
--     <var jsonb>; leitura por chaves reais. Nunca por campo de record.
--   * Cada T1..T27, T30..T60 possui isolamento externo próprio
--     (BEGIN;/ROLLBACK;). T28 usa BEGIN;/ROLLBACK; único. T29 executa
--     BEGIN;/COMMIT; (rollback executável congelado) e é o último teste
--     físico da suíte.
--   * Nenhum BEGIN/COMMIT/ROLLBACK/SAVEPOINT dentro de DO ou funções.
--   * Helpers vivem em pg_temp (schema temporário da sessão).
--   * Nenhum objeto permanente é criado por esta suíte.
--   * Contagens totais esperadas após C.1.d: 60 headings únicos,
--     60 BEGIN externos, 59 ROLLBACK externos, 1 COMMIT (exclusivo do
--     T29). Nenhum atalho no-op na suíte; nenhuma prova por texto-fonte.
-- =====================================================================

\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------
-- HARNESS: guardrail de ambiente (falha explícita fora do alvo).
-- Marcador local aprovado: pcp.test_env deve ser 'local' OU 'homolog'.
-- Nenhum objeto é criado; nenhum SQL de produção é tocado.
-- ---------------------------------------------------------------------
DO $harness$
DECLARE
  v_env  text := current_setting('pcp.test_env', true);
  v_srv  int  := current_setting('server_version_num')::int;
BEGIN
  IF v_env IS NULL OR v_env NOT IN ('local','homolog') THEN
    RAISE EXCEPTION
      'harness_env_reject: set pcp.test_env=''local''|''homolog'' before executing'
      USING ERRCODE = 'P0001';
  END IF;
  IF v_srv < 150000 THEN
    RAISE EXCEPTION 'harness_env_reject:pg_version<15 got=%', v_srv
      USING ERRCODE = 'P0001';
  END IF;
END
$harness$;

-- ---------------------------------------------------------------------
-- HELPERS EFÊMEROS (pg_temp) — criados UMA vez, antes de T1.
-- Zero objetos permanentes. Zero subprogramas locais dentro dos DOs.
-- ---------------------------------------------------------------------

-- pg_temp.assert_true(_cond, _msg): falha explícita quando _cond não é TRUE.
CREATE OR REPLACE FUNCTION pg_temp.assert_true(_cond boolean, _msg text)
RETURNS void LANGUAGE plpgsql AS $fn$
BEGIN
  IF _cond IS NULL OR NOT _cond THEN
    RAISE EXCEPTION 'assert_true_failed: %', _msg USING ERRCODE = 'P0001';
  END IF;
END
$fn$;

-- pg_temp.assert_raises(_stmt, _sqlstate, _msg_needle, _detail_needle, _label):
--   * _sqlstate      : SQLSTATE esperado; NULL = não checar.
--   * _msg_needle    : substring exigida em MESSAGE_TEXT; NULL = não checar.
--   * _detail_needle : substring exigida em PG_EXCEPTION_DETAIL; NULL = não checar.
--   * Falha se NENHUMA exceção ocorrer.
--   * Falha se SQLSTATE, mensagem ou DETAIL divergirem quando exigidos.
CREATE OR REPLACE FUNCTION pg_temp.assert_raises(
  _stmt text,
  _sqlstate text,
  _msg_needle text,
  _detail_needle text,
  _label text
) RETURNS void LANGUAGE plpgsql AS $fn$
DECLARE
  v_state  text;
  v_msg    text;
  v_detail text;
BEGIN
  BEGIN
    EXECUTE _stmt;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS
      v_state  = RETURNED_SQLSTATE,
      v_msg    = MESSAGE_TEXT,
      v_detail = PG_EXCEPTION_DETAIL;
    IF _sqlstate IS NOT NULL AND v_state IS DISTINCT FROM _sqlstate THEN
      RAISE EXCEPTION
        'assert_raises_sqlstate_mismatch label=% expected=% got=% msg=%',
        _label, _sqlstate, v_state, v_msg USING ERRCODE = 'P0001';
    END IF;
    IF _msg_needle IS NOT NULL AND position(_msg_needle in coalesce(v_msg,'')) = 0 THEN
      RAISE EXCEPTION
        'assert_raises_msg_mismatch label=% needle=% got=%',
        _label, _msg_needle, coalesce(v_msg,'<null>')
        USING ERRCODE = 'P0001';
    END IF;
    IF _detail_needle IS NOT NULL
       AND (v_detail IS NULL OR position(_detail_needle in v_detail) = 0) THEN
      RAISE EXCEPTION
        'assert_raises_detail_mismatch label=% needle=% got=%',
        _label, _detail_needle, coalesce(v_detail,'<null>')
        USING ERRCODE = 'P0001';
    END IF;
    RETURN;
  END;
  RAISE EXCEPTION 'assert_raises_no_error label=%', _label USING ERRCODE = 'P0001';
END
$fn$;

-- Sobrecarga de compatibilidade (C.1.b.1): três argumentos delegando à
-- versão canônica de cinco. SQLSTATE esperado e DETAIL exigido = NULL.
-- Preserva blocos T21..T27, T29..T60 sem editá-los.
CREATE OR REPLACE FUNCTION pg_temp.assert_raises(
  _stmt text,
  _msg_needle text,
  _label text
) RETURNS void LANGUAGE plpgsql AS $fn$
BEGIN
  PERFORM pg_temp.assert_raises(_stmt, NULL::text, _msg_needle, NULL::text, _label);
END
$fn$;


-- pg_temp.func_exists(_sig): confere assinatura qualificada por schema.
CREATE OR REPLACE FUNCTION pg_temp.func_exists(_sig text) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT EXISTS (
    SELECT 1
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname || '.' || p.proname
           || '(' || pg_get_function_identity_arguments(p.oid) || ')'
           = _sig
  )
$$;

-- pg_temp.hex64(): 64 caracteres hex sintéticos (SEM hashing, SEM sha256).
-- Dois UUIDs concatenados = 32 + 32 = 64 hex chars.
CREATE OR REPLACE FUNCTION pg_temp.hex64() RETURNS text LANGUAGE sql AS $$
  SELECT replace(gen_random_uuid()::text, '-', '')
      || replace(gen_random_uuid()::text, '-', '')
$$;

-- ---------------------------------------------------------------------
-- Helpers de catálogo (C.1.b.2): substituem os subprogramas locais
-- anteriormente declarados em DECLARE de DO. Cada função é independente
-- e vive em pg_temp; nenhuma cria objeto permanente.
-- ---------------------------------------------------------------------

-- pg_temp.assert_index_definition: retorna (uniq, partial, cols, pred)
-- para (schema, tabela, nome). Falha se o índice não existir.
CREATE OR REPLACE FUNCTION pg_temp.assert_index_definition(
  _schema text, _table text, _name text,
  OUT uniq bool, OUT partial bool, OUT cols text, OUT pred text
) RETURNS record LANGUAGE plpgsql STABLE AS $fn$
BEGIN
  SELECT ix.indisunique,
         ix.indpred IS NOT NULL,
         (SELECT string_agg(att.attname, ',' ORDER BY k.ord)
            FROM unnest(ix.indkey::int[]) WITH ORDINALITY k(colnum, ord)
            JOIN pg_attribute att
              ON att.attrelid = ix.indrelid
             AND att.attnum   = k.colnum),
         pg_get_expr(ix.indpred, ix.indrelid)
    INTO uniq, partial, cols, pred
    FROM pg_class     c
    JOIN pg_namespace n  ON n.oid  = c.relnamespace
    JOIN pg_index     ix ON ix.indexrelid = c.oid
    JOIN pg_class     t  ON t.oid  = ix.indrelid
    JOIN pg_namespace tn ON tn.oid = t.relnamespace
   WHERE n.nspname = _schema
     AND c.relname = _name
     AND tn.nspname = _schema
     AND t.relname  = _table;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'assert_index_definition: index %.%.% not found',
      _schema, _table, _name USING ERRCODE = 'P0001';
  END IF;
END
$fn$;

-- pg_temp.assert_fk_definition: resolve destino/coluna/confdeltype/
-- deferrability de UMA FK identificada pela combinação exata
-- (schema de origem, tabela de origem, nome da constraint). Filtra
-- fisicamente por conrelid = format('%I.%I', _src_schema, _src_table)
-- ::regclass, exigindo exatamente uma linha. Não seleciona por conname
-- isolado — evita colisão com FKs homônimas em outros schemas/tabelas.
CREATE OR REPLACE FUNCTION pg_temp.assert_fk_definition(
  _src_schema text, _src_table text, _conname text,
  OUT src_schema text, OUT src_tbl text, OUT src_col text,
  OUT dst_schema text, OUT dst_tbl text, OUT dst_col text,
  OUT confdel "char", OUT defer bool, OUT deferred bool
) RETURNS record LANGUAGE plpgsql STABLE AS $fn$
DECLARE
  v_count int;
BEGIN
  SELECT count(*) INTO v_count
    FROM pg_constraint c
   WHERE c.conrelid = format('%I.%I', _src_schema, _src_table)::regclass
     AND c.conname  = _conname
     AND c.contype  = 'f';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'assert_fk_definition: expected EXACTLY 1 FK %.%.% (conrelid+conname), got %',
      _src_schema, _src_table, _conname, v_count
      USING ERRCODE = 'P0001';
  END IF;

  SELECT sn.nspname, st.relname,
         (SELECT sa.attname FROM pg_attribute sa
           WHERE sa.attrelid = c.conrelid AND sa.attnum = c.conkey[1]),
         dn.nspname, dt.relname,
         (SELECT da.attname FROM pg_attribute da
           WHERE da.attrelid = c.confrelid AND da.attnum = c.confkey[1]),
         c.confdeltype, c.condeferrable, c.condeferred
    INTO src_schema, src_tbl, src_col,
         dst_schema, dst_tbl, dst_col,
         confdel, defer, deferred
    FROM pg_constraint c
    JOIN pg_class     st ON st.oid = c.conrelid
    JOIN pg_namespace sn ON sn.oid = st.relnamespace
    JOIN pg_class     dt ON dt.oid = c.confrelid
    JOIN pg_namespace dn ON dn.oid = dt.relnamespace
   WHERE c.conrelid = format('%I.%I', _src_schema, _src_table)::regclass
     AND c.conname  = _conname
     AND c.contype  = 'f';
END
$fn$;

-- pg_temp.assert_trigger_definition: pg_get_triggerdef qualificado por
-- schema. Filtra por CONSTRAINT TRIGGER (tgconstraint <> 0) e ignora
-- triggers internos.
CREATE OR REPLACE FUNCTION pg_temp.assert_trigger_definition(_name text)
RETURNS text LANGUAGE plpgsql STABLE AS $fn$
DECLARE r text;
BEGIN
  SELECT pg_get_triggerdef(tg.oid, true)
    INTO r
    FROM pg_trigger tg
    JOIN pg_class   t ON t.oid = tg.tgrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
   WHERE n.nspname = 'public'
     AND tg.tgname = _name
     AND NOT tg.tgisinternal
     AND tg.tgconstraint <> 0;
  IF r IS NULL THEN
    RAISE EXCEPTION 'assert_trigger_definition: CONSTRAINT TRIGGER % not found', _name
      USING ERRCODE = 'P0001';
  END IF;
  RETURN r;
END
$fn$;

-- pg_temp.assert_function_signature: resolve OID por to_regprocedure,
-- confere retorno via format_type(prorettype). Falha se OID NULL ou
-- retorno divergir.
CREATE OR REPLACE FUNCTION pg_temp.assert_function_signature(
  _sig text, _expected_ret text
) RETURNS void LANGUAGE plpgsql STABLE AS $fn$
DECLARE
  v_oid oid;
  v_ret text;
BEGIN
  v_oid := to_regprocedure(_sig);
  IF v_oid IS NULL THEN
    RAISE EXCEPTION 'assert_function_signature: signature % not found', _sig
      USING ERRCODE = 'P0001';
  END IF;
  SELECT pg_catalog.format_type(p.prorettype, NULL)
    INTO v_ret
    FROM pg_proc p
   WHERE p.oid = v_oid;
  IF v_ret IS DISTINCT FROM _expected_ret THEN
    RAISE EXCEPTION 'assert_function_signature: % must RETURN %, got %',
      _sig, _expected_ret, v_ret USING ERRCODE = 'P0001';
  END IF;
END
$fn$;

-- Helpers de análise booleana consciente de profundidade (C.1.b.4).
-- Usados por T6 e T17 para preservar o agrupamento lógico dos parênteses,
-- rejeitando árvores AND/OR semanticamente diferentes que colapsariam sob
-- uma remoção global de parênteses. Nenhum destes helpers cria objeto
-- permanente; todos vivem em pg_temp e são criados uma única vez antes
-- de T1. Percorrem a expressão caractere a caractere respeitando strings
-- SQL (aspas simples com escape por aspa dupla) e profundidade de
-- parênteses. Não removem parênteses de chamadas de função (ex.
-- auth.uid(), is_management(...)).

-- pg_temp.pcp_strip_outer_parens(_s): remove SOMENTE pares de parênteses
-- que envolvem integralmente a expressão inteira. Aplica-se em loop até
-- não haver mais casca externa redundante. Nunca remove parênteses
-- internos de agrupamentos AND/OR nem de chamadas de função.
CREATE OR REPLACE FUNCTION pg_temp.pcp_strip_outer_parens(_s text)
RETURNS text LANGUAGE plpgsql IMMUTABLE AS $fn$
DECLARE
  s      text := btrim(coalesce(_s,''));
  n      int;
  i      int;
  depth  int;
  in_str boolean;
  ch     text;
  wraps  boolean;
BEGIN
  LOOP
    s := btrim(s);
    n := length(s);
    IF n < 2 OR left(s,1) <> '(' OR right(s,1) <> ')' THEN
      RETURN s;
    END IF;
    depth  := 0;
    in_str := false;
    wraps  := true;
    i      := 1;
    WHILE i <= n LOOP
      ch := substr(s, i, 1);
      IF in_str THEN
        IF ch = '''' THEN
          IF i < n AND substr(s, i+1, 1) = '''' THEN
            i := i + 1;  -- aspa duplicada dentro de string
          ELSE
            in_str := false;
          END IF;
        END IF;
      ELSE
        IF ch = '''' THEN
          in_str := true;
        ELSIF ch = '(' THEN
          depth := depth + 1;
        ELSIF ch = ')' THEN
          depth := depth - 1;
          IF depth = 0 AND i < n THEN
            wraps := false;
            EXIT;
          END IF;
        END IF;
      END IF;
      i := i + 1;
    END LOOP;
    IF NOT wraps THEN
      RETURN s;
    END IF;
    s := substr(s, 2, n - 2);
  END LOOP;
END
$fn$;

-- pg_temp.pcp_split_top(_s,_op): devolve os ramos separados pelo operador
-- AND/OR quando encontrado EXCLUSIVAMENTE no nível zero de parênteses e
-- fora de strings SQL. Match por palavra (word-boundary manual, ASCII) e
-- case-insensitive. Ramos internos com o mesmo operador dentro de um
-- grupo parentetizado NÃO são divididos. Devolve o array de trechos na
-- ordem de ocorrência; sem ocorrência de nível zero, devolve um array de
-- um único elemento igual à expressão inteira.
CREATE OR REPLACE FUNCTION pg_temp.pcp_split_top(_s text, _op text)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE AS $fn$
DECLARE
  s         text := coalesce(_s,'');
  n         int  := length(s);
  i         int  := 1;
  depth     int  := 0;
  in_str    boolean := false;
  ch        text;
  parts     text[] := ARRAY[]::text[];
  start_pos int  := 1;
  oplen     int  := length(_op);
  before_c  text;
  after_c   text;
  advanced  boolean;
BEGIN
  WHILE i <= n LOOP
    advanced := false;
    ch := substr(s, i, 1);
    IF in_str THEN
      IF ch = '''' THEN
        IF i < n AND substr(s, i+1, 1) = '''' THEN
          i := i + 2;
          advanced := true;
        ELSE
          in_str := false;
        END IF;
      END IF;
    ELSE
      IF ch = '''' THEN
        in_str := true;
      ELSIF ch = '(' THEN
        depth := depth + 1;
      ELSIF ch = ')' THEN
        depth := depth - 1;
      ELSIF depth = 0
        AND i + oplen - 1 <= n
        AND upper(substr(s, i, oplen)) = upper(_op)
      THEN
        before_c := CASE WHEN i = 1 THEN ' ' ELSE substr(s, i-1, 1) END;
        after_c  := CASE WHEN i + oplen > n THEN ' ' ELSE substr(s, i+oplen, 1) END;
        IF before_c !~ '[A-Za-z0-9_]' AND after_c !~ '[A-Za-z0-9_]' THEN
          parts := parts || substr(s, start_pos, i - start_pos);
          i := i + oplen;
          start_pos := i;
          advanced := true;
        END IF;
      END IF;
    END IF;
    IF NOT advanced THEN
      i := i + 1;
    END IF;
  END LOOP;
  parts := parts || substr(s, start_pos, n - start_pos + 1);
  RETURN parts;
END
$fn$;

-- pg_temp.pcp_norm_atom(_s): normaliza um átomo escalar (folha da árvore
-- booleana, sem AND/OR de nível zero). Preserva parênteses de chamadas
-- de função; remove SOMENTE parênteses que envolvem integralmente o
-- átomo. Colapsa whitespace, tira ::text, tira qualificação public.,
-- normaliza espaço ao redor de '=' e capitaliza IS NULL / IS NOT NULL.
CREATE OR REPLACE FUNCTION pg_temp.pcp_norm_atom(_s text)
RETURNS text LANGUAGE plpgsql IMMUTABLE AS $fn$
DECLARE
  s text := _s;
BEGIN
  s := pg_temp.pcp_strip_outer_parens(s);
  s := regexp_replace(s, '::text', '', 'g');
  s := regexp_replace(s, 'public\.', '', 'g');
  s := regexp_replace(s, '\s+', ' ', 'g');
  s := btrim(s);
  s := regexp_replace(s, '\s*=\s*', '=', 'g');
  s := regexp_replace(s, '\mis\s+not\s+null\M', 'IS NOT NULL', 'gi');
  s := regexp_replace(s, '\mis\s+null\M', 'IS NULL', 'gi');
  RETURN s;
END
$fn$;

-- T1: quatro ENUMs F1 existem no schema public com labels físicos
--     EXATOS, na quantidade e ordem aprovadas. Qualquer ausência,
--     excesso, troca ou reordenação falha o teste.
-- =====================================================================
BEGIN;
DO $t1$
DECLARE
  v_ing  text[];
  v_att  text[];
  v_ic   text[];
  v_ec   text[];
BEGIN
  SELECT array_agg(e.enumlabel ORDER BY e.enumsortorder)
    INTO v_ing
    FROM pg_type t
    JOIN pg_namespace n ON n.oid = t.typnamespace
    JOIN pg_enum e ON e.enumtypid = t.oid
   WHERE n.nspname = 'public' AND t.typname = 'pcp_ingestion_status';
  PERFORM pg_temp.assert_true(
    v_ing = ARRAY['active','succeeded','failed','orphaned']::text[],
    format('T1: pcp_ingestion_status labels mismatch, got=%s', v_ing::text));

  SELECT array_agg(e.enumlabel ORDER BY e.enumsortorder)
    INTO v_att
    FROM pg_type t
    JOIN pg_namespace n ON n.oid = t.typnamespace
    JOIN pg_enum e ON e.enumtypid = t.oid
   WHERE n.nspname = 'public' AND t.typname = 'pcp_attempt_state';
  PERFORM pg_temp.assert_true(
    v_att = ARRAY['reserved','uploaded','processing','succeeded',
                  'failed_retryable','failed_terminal','expired','orphaned']::text[],
    format('T1: pcp_attempt_state labels mismatch, got=%s', v_att::text));

  SELECT array_agg(e.enumlabel ORDER BY e.enumsortorder)
    INTO v_ic
    FROM pg_type t
    JOIN pg_namespace n ON n.oid = t.typnamespace
    JOIN pg_enum e ON e.enumtypid = t.oid
   WHERE n.nspname = 'public' AND t.typname = 'pcp_integrity_cause';
  PERFORM pg_temp.assert_true(
    v_ic = ARRAY['sha_mismatch','size_mismatch','object_missing',
                 'object_path_conflict','unknown']::text[],
    format('T1: pcp_integrity_cause labels mismatch, got=%s', v_ic::text));

  SELECT array_agg(e.enumlabel ORDER BY e.enumsortorder)
    INTO v_ec
    FROM pg_type t
    JOIN pg_namespace n ON n.oid = t.typnamespace
    JOIN pg_enum e ON e.enumtypid = t.oid
   WHERE n.nspname = 'public' AND t.typname = 'pcp_error_code';
  PERFORM pg_temp.assert_true(
    v_ec = ARRAY['transient_storage_error','transient_worker_error',
                 'transient_dependency_timeout','content_integrity_conflict',
                 'schema_validation_failed','invariant_violated',
                 'unrecoverable_processing_error']::text[],
    format('T1: pcp_error_code labels mismatch, got=%s', v_ec::text));
END
$t1$;
ROLLBACK;

-- =====================================================================
-- T2: pcp_attempt_state contém EXATAMENTE os 8 rótulos aprovados, na ordem
--     reserved, uploaded, processing, succeeded, failed_retryable,
--     failed_terminal, expired, orphaned.
-- =====================================================================
BEGIN;
DO $t2$
DECLARE v_labels text[];
BEGIN
  SELECT array_agg(e.enumlabel ORDER BY e.enumsortorder)
    INTO v_labels
    FROM pg_type t
    JOIN pg_namespace n ON n.oid = t.typnamespace
    JOIN pg_enum e ON e.enumtypid = t.oid
   WHERE n.nspname = 'public' AND t.typname = 'pcp_attempt_state';
  PERFORM pg_temp.assert_true(
    v_labels = ARRAY['reserved','uploaded','processing','succeeded',
                     'failed_retryable','failed_terminal','expired','orphaned']::text[],
    format('T2: pcp_attempt_state labels mismatch, got=%s', v_labels::text));
END
$t2$;
ROLLBACK;

-- =====================================================================
-- T3: pcp_ingestions e pcp_ingestion_attempts existem no schema public
--     com tipo 'r' (ordinary table) e owner postgres.
-- =====================================================================
BEGIN;
DO $t3$
DECLARE v_bad int;
BEGIN
  SELECT count(*) INTO v_bad
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_roles r ON r.oid = c.relowner
   WHERE n.nspname = 'public'
     AND c.relname IN ('pcp_ingestions','pcp_ingestion_attempts')
     AND c.relkind = 'r'
     AND r.rolname = 'postgres';
  PERFORM pg_temp.assert_true(v_bad = 2,
    format('T3: expected 2 tables (r, owner=postgres), got %s', v_bad));
END
$t3$;
ROLLBACK;

-- =====================================================================
-- T4: import_batches ganhou colunas F1 actor_kind / origin / pcp_attempt_id
--     com tipos, nullability e defaults FÍSICOS exigidos individualmente.
--     Nenhuma coluna pode faltar; ausência falha o teste.
-- =====================================================================
BEGIN;
DO $t4$
DECLARE
  v_ak_type text; v_ak_null text; v_ak_def text;
  v_or_type text; v_or_null text; v_or_def text;
  v_at_type text; v_at_null text; v_at_def text;
BEGIN
  SELECT data_type, is_nullable, column_default
    INTO v_ak_type, v_ak_null, v_ak_def
    FROM information_schema.columns
   WHERE table_schema='public' AND table_name='import_batches'
     AND column_name='actor_kind';
  PERFORM pg_temp.assert_true(v_ak_type IS NOT NULL,
    'T4: import_batches.actor_kind missing');
  PERFORM pg_temp.assert_true(v_ak_type = 'text',
    format('T4: actor_kind type must be text, got %s', v_ak_type));
  PERFORM pg_temp.assert_true(v_ak_null = 'NO',
    format('T4: actor_kind must be NOT NULL, got %s', v_ak_null));
  PERFORM pg_temp.assert_true(v_ak_def IS NOT NULL
                              AND position('''user''::text' in v_ak_def) > 0,
    format('T4: actor_kind default must be ''user''::text, got %s',
           coalesce(v_ak_def,'<null>')));

  SELECT data_type, is_nullable, column_default
    INTO v_or_type, v_or_null, v_or_def
    FROM information_schema.columns
   WHERE table_schema='public' AND table_name='import_batches'
     AND column_name='origin';
  PERFORM pg_temp.assert_true(v_or_type IS NOT NULL,
    'T4: import_batches.origin missing');
  PERFORM pg_temp.assert_true(v_or_type = 'text',
    format('T4: origin type must be text, got %s', v_or_type));
  PERFORM pg_temp.assert_true(v_or_null = 'YES',
    format('T4: origin must be NULLABLE, got %s', v_or_null));
  PERFORM pg_temp.assert_true(v_or_def IS NULL,
    format('T4: origin must have no default, got %s', coalesce(v_or_def,'<null>')));

  SELECT data_type, is_nullable, column_default
    INTO v_at_type, v_at_null, v_at_def
    FROM information_schema.columns
   WHERE table_schema='public' AND table_name='import_batches'
     AND column_name='pcp_attempt_id';
  PERFORM pg_temp.assert_true(v_at_type IS NOT NULL,
    'T4: import_batches.pcp_attempt_id missing');
  PERFORM pg_temp.assert_true(v_at_type = 'uuid',
    format('T4: pcp_attempt_id type must be uuid, got %s', v_at_type));
  PERFORM pg_temp.assert_true(v_at_null = 'YES',
    format('T4: pcp_attempt_id must be nullable, got %s', v_at_null));
  PERFORM pg_temp.assert_true(v_at_def IS NULL,
    format('T4: pcp_attempt_id must have no default, got %s', coalesce(v_at_def,'<null>')));
END
$t4$;
ROLLBACK;

-- =====================================================================
-- T5: import_batches.imported_by é NULLABLE após F1 (necessário para
--     actor_kind='system' com imported_by IS NULL).
-- =====================================================================
BEGIN;
DO $t5$
DECLARE v_null text;
BEGIN
  SELECT is_nullable INTO v_null
    FROM information_schema.columns
   WHERE table_schema='public' AND table_name='import_batches'
     AND column_name='imported_by';
  PERFORM pg_temp.assert_true(v_null = 'YES',
    format('T5: imported_by must be nullable after F1, got %s', v_null));
END
$t5$;
ROLLBACK;

-- =====================================================================
-- =====================================================================
-- T6: import_batches_actor_shape_chk é EXATAMENTE UMA CHECK constraint em
--     public.import_batches e a árvore booleana da expressão parseada
--     (pg_get_expr sobre conbin) precisa possuir EXATAMENTE a forma:
--
--       (raiz OR de nível superior, com dois ramos AND fechados)
--
--         ( actor_kind = 'user'
--           AND imported_by  IS NOT NULL
--           AND origin       IS NULL
--           AND pcp_attempt_id IS NULL )
--         OR
--         ( actor_kind = 'system'
--           AND imported_by  IS NULL
--           AND origin       = 'pcp-connect'
--           AND pcp_attempt_id IS NOT NULL )
--
--     A validação (C.1.b.4) é feita por análise consciente de
--     profundidade de parênteses (helpers pg_temp.pcp_strip_outer_parens,
--     pcp_split_top, pcp_norm_atom). NÃO usa remoção global de
--     parênteses; parênteses de agrupamento lógico são preservados.
--
--     Exemplos de árvore booleana ACEITA / REJEITADA:
--       ACEITA  : (A AND B AND C AND D) OR (E AND F AND G AND H)
--       REJEITA : A AND B AND C AND (D OR E) AND F AND G AND H
--       REJEITA : qualquer OR dentro de um ramo, qualquer AND acima do
--                 OR raiz, terceiro ramo, condição deslocada, átomo
--                 adicional, ausente, duplicado ou operador divergente.
-- =====================================================================
BEGIN;
DO $t6$
DECLARE
  v_count       int;
  v_expr        text;
  v_root        text;
  v_or_parts    text[];
  v_left        text;
  v_right       text;
  v_left_ands   text[];
  v_right_ands  text[];
  v_left_atoms  text[];
  v_right_atoms text[];
  v_atom        text;
  v_and_check   text[];
  i             int;
  c_left_expected  constant text[] := ARRAY[
    'actor_kind=''user''',
    'imported_by IS NOT NULL',
    'origin IS NULL',
    'pcp_attempt_id IS NULL'
  ];
  c_right_expected constant text[] := ARRAY[
    'actor_kind=''system''',
    'imported_by IS NULL',
    'origin=''pcp-connect''',
    'pcp_attempt_id IS NOT NULL'
  ];
BEGIN
  -- 1) exatamente uma CHECK constraint com o nome esperado.
  SELECT count(*)
    INTO v_count
    FROM pg_constraint c
   WHERE c.conname  = 'import_batches_actor_shape_chk'
     AND c.conrelid = 'public.import_batches'::regclass
     AND c.contype  = 'c';
  PERFORM pg_temp.assert_true(v_count = 1,
    format('T6: expected EXACTLY 1 CHECK import_batches_actor_shape_chk on public.import_batches, got %s',
           v_count));

  -- 2) expressão inteira via pg_get_expr sobre conbin (árvore parseada).
  SELECT pg_get_expr(c.conbin, c.conrelid, false)
    INTO v_expr
    FROM pg_constraint c
   WHERE c.conname  = 'import_batches_actor_shape_chk'
     AND c.conrelid = 'public.import_batches'::regclass
     AND c.contype  = 'c';
  PERFORM pg_temp.assert_true(v_expr IS NOT NULL,
    'T6: pg_get_expr(conbin) returned NULL for import_batches_actor_shape_chk');

  -- 3) raiz precisa ser um OR de nível superior com EXATAMENTE dois
  --    ramos. Casca externa redundante é removida somente quando
  --    envolve integralmente a expressão inteira; parênteses internos
  --    de agrupamento permanecem intactos.
  v_root := pg_temp.pcp_strip_outer_parens(v_expr);
  v_or_parts := pg_temp.pcp_split_top(v_root, 'OR');
  PERFORM pg_temp.assert_true(
    array_length(v_or_parts, 1) = 2,
    format('T6: root must be a top-level OR with EXACTLY 2 branches, got %s. raw=%L root=%L',
           array_length(v_or_parts, 1), v_expr, v_root));

  v_left  := pg_temp.pcp_strip_outer_parens(v_or_parts[1]);
  v_right := pg_temp.pcp_strip_outer_parens(v_or_parts[2]);

  -- 4) NENHUM ramo pode conter OR de nível superior (rejeita árvores em
  --    que o OR raiz é sombreado por AND acima ou por OR dentro do ramo).
  v_and_check := pg_temp.pcp_split_top(v_left, 'OR');
  PERFORM pg_temp.assert_true(
    array_length(v_and_check, 1) = 1,
    format('T6: left branch must NOT contain a top-level OR. branch=%L', v_left));
  v_and_check := pg_temp.pcp_split_top(v_right, 'OR');
  PERFORM pg_temp.assert_true(
    array_length(v_and_check, 1) = 1,
    format('T6: right branch must NOT contain a top-level OR. branch=%L', v_right));

  -- 5) cada ramo é um AND de EXATAMENTE quatro átomos escalares.
  v_left_ands  := pg_temp.pcp_split_top(v_left,  'AND');
  v_right_ands := pg_temp.pcp_split_top(v_right, 'AND');
  PERFORM pg_temp.assert_true(
    array_length(v_left_ands, 1) = 4,
    format('T6: left branch must be AND with EXACTLY 4 atoms, got %s. branch=%L',
           array_length(v_left_ands, 1), v_left));
  PERFORM pg_temp.assert_true(
    array_length(v_right_ands, 1) = 4,
    format('T6: right branch must be AND with EXACTLY 4 atoms, got %s. branch=%L',
           array_length(v_right_ands, 1), v_right));

  -- 6) normaliza os átomos preservando parênteses de agrupamento.
  v_left_atoms  := ARRAY[]::text[];
  v_right_atoms := ARRAY[]::text[];
  FOR i IN 1..4 LOOP
    v_atom := pg_temp.pcp_norm_atom(v_left_ands[i]);
    v_left_atoms := v_left_atoms || v_atom;
    v_atom := pg_temp.pcp_norm_atom(v_right_ands[i]);
    v_right_atoms := v_right_atoms || v_atom;
  END LOOP;

  -- 7) compara átomos como CONJUNTO fechado (ordem entre átomos de um
  --    AND é semanticamente irrelevante, mas o CONJUNTO é fechado).
  PERFORM pg_temp.assert_true(
    (SELECT count(*)::int FROM unnest(v_left_atoms) a
      WHERE a = ANY (c_left_expected)) = 4
      AND (SELECT count(DISTINCT a)::int FROM unnest(v_left_atoms) a) = 4,
    format('T6: left branch atoms must be exactly %L, got %L. raw=%L',
           c_left_expected, v_left_atoms, v_left));
  PERFORM pg_temp.assert_true(
    (SELECT count(*)::int FROM unnest(v_right_atoms) a
      WHERE a = ANY (c_right_expected)) = 4
      AND (SELECT count(DISTINCT a)::int FROM unnest(v_right_atoms) a) = 4,
    format('T6: right branch atoms must be exactly %L, got %L. raw=%L',
           c_right_expected, v_right_atoms, v_right));
END
$t6$;
ROLLBACK;


-- =====================================================================
-- T7: cinco índices de pcp_ingestion_attempts com propriedades EXATAS
--     — schema, tabela, colunas e ordem, uniqueness, parcialidade e
--     predicado físico fechado.
--     Helper usado: pg_temp.assert_index_definition. Nenhum subprograma
--     local é declarado dentro de DO.
-- =====================================================================
BEGIN;
DO $t7$
DECLARE
  v_uniq bool; v_partial bool;
  v_cols text; v_pred text;
  v_state_lits text[];
  v_pred_norm text;
BEGIN
  -- github_run_uk: UNIQUE, NÃO parcial, (ingestion_id, github_run_id)
  SELECT * INTO v_uniq, v_partial, v_cols, v_pred
    FROM pg_temp.assert_index_definition(
      'public','pcp_ingestion_attempts','pcp_attempts_github_run_uk');
  PERFORM pg_temp.assert_true(v_uniq IS TRUE,
    'T7: pcp_attempts_github_run_uk must be UNIQUE');
  PERFORM pg_temp.assert_true(v_partial IS FALSE,
    format('T7: pcp_attempts_github_run_uk must NOT be partial, pred=%s', v_pred));
  PERFORM pg_temp.assert_true(v_cols = 'ingestion_id,github_run_id',
    format('T7: pcp_attempts_github_run_uk columns must be (ingestion_id,github_run_id), got %s', v_cols));

  -- number_uk: UNIQUE, NÃO parcial, (ingestion_id, attempt_number)
  SELECT * INTO v_uniq, v_partial, v_cols, v_pred
    FROM pg_temp.assert_index_definition(
      'public','pcp_ingestion_attempts','pcp_attempts_number_uk');
  PERFORM pg_temp.assert_true(v_uniq IS TRUE,
    'T7: pcp_attempts_number_uk must be UNIQUE');
  PERFORM pg_temp.assert_true(v_partial IS FALSE,
    format('T7: pcp_attempts_number_uk must NOT be partial, pred=%s', v_pred));
  PERFORM pg_temp.assert_true(v_cols = 'ingestion_id,attempt_number',
    format('T7: pcp_attempts_number_uk columns must be (ingestion_id,attempt_number), got %s', v_cols));

  -- ingestion_state_idx: NÃO UNIQUE, NÃO parcial, (ingestion_id, state)
  SELECT * INTO v_uniq, v_partial, v_cols, v_pred
    FROM pg_temp.assert_index_definition(
      'public','pcp_ingestion_attempts','pcp_attempts_ingestion_state_idx');
  PERFORM pg_temp.assert_true(v_uniq IS FALSE,
    'T7: pcp_attempts_ingestion_state_idx must NOT be UNIQUE');
  PERFORM pg_temp.assert_true(v_partial IS FALSE,
    format('T7: pcp_attempts_ingestion_state_idx must NOT be partial, pred=%s', v_pred));
  PERFORM pg_temp.assert_true(v_cols = 'ingestion_id,state',
    format('T7: pcp_attempts_ingestion_state_idx columns must be (ingestion_id,state), got %s', v_cols));

  -- one_open_per_ingestion_uk: UNIQUE, parcial
  -- predicado com EXATAMENTE {reserved, uploaded, processing} sobre state.
  SELECT * INTO v_uniq, v_partial, v_cols, v_pred
    FROM pg_temp.assert_index_definition(
      'public','pcp_ingestion_attempts','pcp_attempts_one_open_per_ingestion_uk');
  PERFORM pg_temp.assert_true(v_uniq IS TRUE,
    'T7: pcp_attempts_one_open_per_ingestion_uk must be UNIQUE');
  PERFORM pg_temp.assert_true(v_partial IS TRUE,
    'T7: pcp_attempts_one_open_per_ingestion_uk must be PARTIAL');
  PERFORM pg_temp.assert_true(v_cols = 'ingestion_id',
    format('T7: pcp_attempts_one_open_per_ingestion_uk columns must be (ingestion_id), got %s', v_cols));
  PERFORM pg_temp.assert_true(v_pred ~ '\ystate\y',
    format('T7: one_open predicate must reference column state, got %s', v_pred));

  -- Comparação INTEGRAL do predicado one_open. Aceita apenas diferenças
  -- mecânicas do deparser (whitespace, parênteses redundantes, casts
  -- ::pcp_attempt_state / ::pcp_attempt_state[], qualificação public.).
  -- Rejeita AND/OR adicional, coluna adicional, literal a mais/menos,
  -- NOT, comparação divergente ou qualquer expressão fora do conjunto
  -- fechado {reserved,uploaded,processing}.
  DECLARE
    v_pred_int_norm text;
    c_expected_one_open constant text :=
      'state=ANYARRAY[''reserved'',''uploaded'',''processing'']';
  BEGIN
    v_pred_int_norm := regexp_replace(coalesce(v_pred,''), '::(public\.)?pcp_attempt_state(\[\])?', '', 'g');
    v_pred_int_norm := regexp_replace(v_pred_int_norm, 'public\.', '', 'g');
    v_pred_int_norm := regexp_replace(v_pred_int_norm, '[\s()]+', '', 'g');
    PERFORM pg_temp.assert_true(
      v_pred_int_norm = c_expected_one_open,
      format('T7: one_open predicate must be canonically equivalent to state = ANY (ARRAY[''reserved'',''uploaded'',''processing'']::pcp_attempt_state[]). expected_norm=%L got_norm=%L raw=%L',
             c_expected_one_open, v_pred_int_norm, v_pred));
  END;

  -- one_batch_uk: UNIQUE, parcial; predicado semanticamente
  -- equivalente somente a (import_batch_id IS NOT NULL).
  SELECT * INTO v_uniq, v_partial, v_cols, v_pred
    FROM pg_temp.assert_index_definition(
      'public','pcp_ingestion_attempts','pcp_attempts_one_batch_uk');
  PERFORM pg_temp.assert_true(v_uniq IS TRUE,
    'T7: pcp_attempts_one_batch_uk must be UNIQUE');
  PERFORM pg_temp.assert_true(v_partial IS TRUE,
    'T7: pcp_attempts_one_batch_uk must be PARTIAL');
  PERFORM pg_temp.assert_true(v_cols = 'import_batch_id',
    format('T7: pcp_attempts_one_batch_uk columns must be (import_batch_id), got %s', v_cols));

  v_pred_norm := regexp_replace(upper(coalesce(v_pred,'')), '[\s()]', '', 'g');
  PERFORM pg_temp.assert_true(
    v_pred_norm = 'IMPORT_BATCH_IDISNOTNULL',
    format('T7: one_batch predicate must be exactly (import_batch_id IS NOT NULL), got %s', v_pred));
END
$t7$;
ROLLBACK;

-- =====================================================================
-- T8: import_batches_pcp_attempt_uk é UNIQUE PARCIAL sobre a coluna
--     pcp_attempt_id da tabela import_batches, com predicado
--     semanticamente equivalente somente a (pcp_attempt_id IS NOT NULL).
-- =====================================================================
BEGIN;
DO $t8$
DECLARE
  v_uniq bool; v_partial bool;
  v_cols text; v_pred text;
  v_pred_norm text;
BEGIN
  SELECT * INTO v_uniq, v_partial, v_cols, v_pred
    FROM pg_temp.assert_index_definition(
      'public','import_batches','import_batches_pcp_attempt_uk');

  PERFORM pg_temp.assert_true(v_uniq IS TRUE,
    'T8: import_batches_pcp_attempt_uk must be UNIQUE');
  PERFORM pg_temp.assert_true(v_partial IS TRUE,
    'T8: import_batches_pcp_attempt_uk must be PARTIAL');
  PERFORM pg_temp.assert_true(v_cols = 'pcp_attempt_id',
    format('T8: columns must be (pcp_attempt_id), got %s', v_cols));

  v_pred_norm := regexp_replace(upper(coalesce(v_pred,'')), '[\s()]', '', 'g');
  PERFORM pg_temp.assert_true(
    v_pred_norm = 'PCP_ATTEMPT_IDISNOTNULL',
    format('T8: predicate must be exactly (pcp_attempt_id IS NOT NULL), got %s', v_pred));
END
$t8$;
ROLLBACK;

-- =====================================================================
-- T9: cinco FKs F1 verificadas individualmente por (schema/tabela/coluna
--     de origem e destino, confdeltype, deferrability). Helper usado:
--     pg_temp.assert_fk_definition. Nenhum subprograma local dentro do DO.
--       * pcp_ingestions_current_attempt_fk    : NO ACTION, DEFERRABLE INITIALLY DEFERRED
--       * pcp_ingestions_succeeded_attempt_fk  : NO ACTION, DEFERRABLE INITIALLY DEFERRED
--       * pcp_ingestion_attempts.ingestion_id  → pcp_ingestions.id      : RESTRICT (r)
--       * pcp_ingestion_attempts.import_batch_id → import_batches.id     : RESTRICT (r)
--       * import_batches.pcp_attempt_id        → pcp_ingestion_attempts.id : RESTRICT (r)
-- =====================================================================
BEGIN;
DO $t9$
DECLARE
  v_src_schema text; v_src_tbl text; v_src_col text;
  v_dst_schema text; v_dst_tbl text; v_dst_col text;
  v_confdel "char"; v_defer bool; v_deferred bool;
BEGIN
  -- current_attempt_fk (circular, NO ACTION, DEFERRABLE INITIALLY DEFERRED)
  SELECT * INTO v_src_schema, v_src_tbl, v_src_col,
                v_dst_schema, v_dst_tbl, v_dst_col,
                v_confdel, v_defer, v_deferred
    FROM pg_temp.assert_fk_definition('public','pcp_ingestions','pcp_ingestions_current_attempt_fk');
  PERFORM pg_temp.assert_true(
    v_src_schema='public' AND v_src_tbl='pcp_ingestions' AND v_src_col='current_attempt_id',
    format('T9: current_attempt_fk source must be public.pcp_ingestions.current_attempt_id, got %I.%I.%I',
           v_src_schema, v_src_tbl, v_src_col));
  PERFORM pg_temp.assert_true(
    v_dst_schema='public' AND v_dst_tbl='pcp_ingestion_attempts' AND v_dst_col='id',
    format('T9: current_attempt_fk target must be public.pcp_ingestion_attempts.id, got %I.%I.%I',
           v_dst_schema, v_dst_tbl, v_dst_col));
  PERFORM pg_temp.assert_true(
    v_confdel = 'a' AND v_defer AND v_deferred,
    format('T9: current_attempt_fk must be NO ACTION DEFERRABLE INITIALLY DEFERRED, got confdel=%s defer=%s deferred=%s',
           v_confdel, v_defer, v_deferred));

  -- succeeded_attempt_fk (idem)
  SELECT * INTO v_src_schema, v_src_tbl, v_src_col,
                v_dst_schema, v_dst_tbl, v_dst_col,
                v_confdel, v_defer, v_deferred
    FROM pg_temp.assert_fk_definition('public','pcp_ingestions','pcp_ingestions_succeeded_attempt_fk');
  PERFORM pg_temp.assert_true(
    v_src_schema='public' AND v_src_tbl='pcp_ingestions' AND v_src_col='succeeded_attempt_id',
    format('T9: succeeded_attempt_fk source must be public.pcp_ingestions.succeeded_attempt_id, got %I.%I.%I',
           v_src_schema, v_src_tbl, v_src_col));
  PERFORM pg_temp.assert_true(
    v_dst_schema='public' AND v_dst_tbl='pcp_ingestion_attempts' AND v_dst_col='id',
    format('T9: succeeded_attempt_fk target must be public.pcp_ingestion_attempts.id, got %I.%I.%I',
           v_dst_schema, v_dst_tbl, v_dst_col));
  PERFORM pg_temp.assert_true(
    v_confdel = 'a' AND v_defer AND v_deferred,
    format('T9: succeeded_attempt_fk must be NO ACTION DEFERRABLE INITIALLY DEFERRED, got confdel=%s defer=%s deferred=%s',
           v_confdel, v_defer, v_deferred));

  -- attempts.ingestion_id → ingestions.id (RESTRICT)
  SELECT * INTO v_src_schema, v_src_tbl, v_src_col,
                v_dst_schema, v_dst_tbl, v_dst_col,
                v_confdel, v_defer, v_deferred
    FROM pg_temp.assert_fk_definition('public','pcp_ingestion_attempts','pcp_ingestion_attempts_ingestion_id_fkey');
  PERFORM pg_temp.assert_true(
    v_src_schema='public' AND v_src_tbl='pcp_ingestion_attempts' AND v_src_col='ingestion_id',
    format('T9: attempts.ingestion_id FK source mismatch, got %I.%I.%I',
           v_src_schema, v_src_tbl, v_src_col));
  PERFORM pg_temp.assert_true(
    v_dst_schema='public' AND v_dst_tbl='pcp_ingestions' AND v_dst_col='id',
    format('T9: attempts.ingestion_id FK target mismatch, got %I.%I.%I',
           v_dst_schema, v_dst_tbl, v_dst_col));
  PERFORM pg_temp.assert_true(v_confdel = 'r',
    format('T9: attempts.ingestion_id FK must be RESTRICT (r), got %s', v_confdel));

  -- attempts.import_batch_id → import_batches.id (RESTRICT)
  SELECT * INTO v_src_schema, v_src_tbl, v_src_col,
                v_dst_schema, v_dst_tbl, v_dst_col,
                v_confdel, v_defer, v_deferred
    FROM pg_temp.assert_fk_definition('public','pcp_ingestion_attempts','pcp_ingestion_attempts_import_batch_id_fkey');
  PERFORM pg_temp.assert_true(
    v_src_schema='public' AND v_src_tbl='pcp_ingestion_attempts' AND v_src_col='import_batch_id',
    format('T9: attempts.import_batch_id FK source mismatch, got %I.%I.%I',
           v_src_schema, v_src_tbl, v_src_col));
  PERFORM pg_temp.assert_true(
    v_dst_schema='public' AND v_dst_tbl='import_batches' AND v_dst_col='id',
    format('T9: attempts.import_batch_id FK target mismatch, got %I.%I.%I',
           v_dst_schema, v_dst_tbl, v_dst_col));
  PERFORM pg_temp.assert_true(v_confdel = 'r',
    format('T9: attempts.import_batch_id FK must be RESTRICT (r), got %s', v_confdel));

  -- import_batches.pcp_attempt_id → attempts.id (RESTRICT)
  SELECT * INTO v_src_schema, v_src_tbl, v_src_col,
                v_dst_schema, v_dst_tbl, v_dst_col,
                v_confdel, v_defer, v_deferred
    FROM pg_temp.assert_fk_definition('public','import_batches','import_batches_pcp_attempt_id_fkey');
  PERFORM pg_temp.assert_true(
    v_src_schema='public' AND v_src_tbl='import_batches' AND v_src_col='pcp_attempt_id',
    format('T9: import_batches.pcp_attempt_id FK source mismatch, got %I.%I.%I',
           v_src_schema, v_src_tbl, v_src_col));
  PERFORM pg_temp.assert_true(
    v_dst_schema='public' AND v_dst_tbl='pcp_ingestion_attempts' AND v_dst_col='id',
    format('T9: import_batches.pcp_attempt_id FK target mismatch, got %I.%I.%I',
           v_dst_schema, v_dst_tbl, v_dst_col));
  PERFORM pg_temp.assert_true(v_confdel = 'r',
    format('T9: import_batches.pcp_attempt_id FK must be RESTRICT (r), got %s', v_confdel));
END
$t9$;
ROLLBACK;

-- =====================================================================
-- T10: quatro CONSTRAINT TRIGGERs F1 validados por CATÁLOGO EXATO
--      (pg_trigger.tgtype bits, tgconstraint, tgdeferrable,
--      tginitdeferred, tgfoid, tgrelid, tgattr), com contagem global
--      fechada = 4 sobre as quatro funções F1. pg_get_triggerdef é
--      utilizado apenas como diagnóstico complementar. Cada trigger é
--      resolvido pela combinação (tgrelid, tgname, NOT tgisinternal) e
--      deve existir em EXATAMENTE uma linha.
--
--      Regras exigidas por trigger (via pg_trigger):
--        * tgconstraint <> 0      (CONSTRAINT TRIGGER)
--        * tgdeferrable = true
--        * tginitdeferred = true
--        * tgfoid = OID exato da função F1 alvo
--        * tgrelid = OID exato da tabela alvo
--        * tgtype ROW bit (1) SET     → FOR EACH ROW
--        * tgtype BEFORE bit (2) CLEAR → AFTER
--        * tgtype INSTEAD OF bit (64) CLEAR
--        * tgtype INSERT bit (4) SET
--        * tgtype UPDATE bit (16) SET
--        * tgtype DELETE bit (8) CLEAR
--        * tgtype TRUNCATE bit (32) CLEAR
--        * tgattr contém EXATAMENTE 1 coluna cujo attnum = UPDATE OF
--          esperado.
-- =====================================================================
BEGIN;
DO $t10$
DECLARE
  c_triggers RECORD;
  v_tgrelid oid; v_expected_tgrelid oid;
  v_tgfoid  oid; v_expected_tgfoid  oid;
  v_tgtype  smallint;
  v_tgconstraint oid;
  v_tgdeferrable bool; v_tginitdeferred bool;
  v_tgattr  int2vector;
  v_attnums smallint[];
  v_expected_attnum smallint;
  v_row_count int;
  v_global_count int;
  v_def_diag text;
BEGIN
  FOR c_triggers IN
    SELECT * FROM (VALUES
      ('pcp_attempt_batch_mirror_chk',
       'public','pcp_ingestion_attempts',
       'public','pcp_check_attempt_batch_mirror',
       'import_batch_id'),
      ('pcp_batch_attempt_mirror_chk',
       'public','import_batches',
       'public','pcp_check_batch_attempt_mirror',
       'pcp_attempt_id'),
      ('pcp_ingestions_current_attempt_chk',
       'public','pcp_ingestions',
       'public','pcp_ingestions_check_current_attempt',
       'current_attempt_id'),
      ('pcp_ingestions_succeeded_attempt_chk',
       'public','pcp_ingestions',
       'public','pcp_ingestions_check_succeeded_attempt',
       'succeeded_attempt_id')
    ) AS t(tg_name, tbl_schema, tbl_name, fn_schema, fn_name, upd_of_col)
  LOOP
    v_expected_tgrelid := format('%I.%I', c_triggers.tbl_schema, c_triggers.tbl_name)::regclass::oid;
    v_expected_tgfoid  := to_regprocedure(format('%I.%I()', c_triggers.fn_schema, c_triggers.fn_name));
    IF v_expected_tgfoid IS NULL THEN
      RAISE EXCEPTION 'T10: trigger fn %.%() not found',
        c_triggers.fn_schema, c_triggers.fn_name
        USING ERRCODE = 'P0001';
    END IF;

    -- Resolução por (tgrelid, tgname, NOT tgisinternal) — EXATAMENTE 1 linha.
    SELECT count(*) INTO v_row_count
      FROM pg_trigger tg
     WHERE tg.tgrelid = v_expected_tgrelid
       AND tg.tgname  = c_triggers.tg_name
       AND NOT tg.tgisinternal;
    PERFORM pg_temp.assert_true(v_row_count = 1,
      format('T10: expected EXACTLY 1 non-internal trigger % on %s, got %s',
             c_triggers.tg_name, v_expected_tgrelid::regclass, v_row_count));

    SELECT tg.tgrelid, tg.tgfoid, tg.tgtype,
           tg.tgconstraint, tg.tgdeferrable, tg.tginitdeferred,
           tg.tgattr
      INTO v_tgrelid, v_tgfoid, v_tgtype,
           v_tgconstraint, v_tgdeferrable, v_tginitdeferred,
           v_tgattr
      FROM pg_trigger tg
     WHERE tg.tgrelid = v_expected_tgrelid
       AND tg.tgname  = c_triggers.tg_name
       AND NOT tg.tgisinternal;

    -- CONSTRAINT TRIGGER + deferrability por catálogo.
    PERFORM pg_temp.assert_true(v_tgconstraint <> 0::oid,
      format('T10: % must be a CONSTRAINT TRIGGER (pg_trigger.tgconstraint<>0), got tgconstraint=%s',
             c_triggers.tg_name, v_tgconstraint));
    PERFORM pg_temp.assert_true(v_tgdeferrable IS TRUE,
      format('T10: % must be DEFERRABLE (tgdeferrable=true)', c_triggers.tg_name));
    PERFORM pg_temp.assert_true(v_tginitdeferred IS TRUE,
      format('T10: % must be INITIALLY DEFERRED (tginitdeferred=true)', c_triggers.tg_name));

    -- Função e tabela: comparação por OID exato.
    PERFORM pg_temp.assert_true(v_tgfoid = v_expected_tgfoid,
      format('T10: % must EXECUTE FUNCTION %s, got %s',
             c_triggers.tg_name, v_expected_tgfoid::regprocedure, v_tgfoid::regprocedure));
    PERFORM pg_temp.assert_true(v_tgrelid = v_expected_tgrelid,
      format('T10: % must be on %s, got %s',
             c_triggers.tg_name, v_expected_tgrelid::regclass, v_tgrelid::regclass));

    -- Bits de tgtype: ROW=1, BEFORE=2, INSERT=4, DELETE=8, UPDATE=16,
    -- TRUNCATE=32, INSTEAD OF=64. Cada evento é verificado individualmente
    -- por presença (SET) ou ausência (CLEAR) do bit correspondente.
    PERFORM pg_temp.assert_true((v_tgtype & 1) <> 0,
      format('T10: % must be FOR EACH ROW (tgtype ROW bit SET), tgtype=%s',
             c_triggers.tg_name, v_tgtype));
    PERFORM pg_temp.assert_true((v_tgtype & 2) = 0,
      format('T10: % must be AFTER (tgtype BEFORE bit CLEAR), tgtype=%s',
             c_triggers.tg_name, v_tgtype));
    PERFORM pg_temp.assert_true((v_tgtype & 64) = 0,
      format('T10: % must NOT be INSTEAD OF (tgtype INSTEAD bit CLEAR), tgtype=%s',
             c_triggers.tg_name, v_tgtype));
    PERFORM pg_temp.assert_true((v_tgtype & 4) <> 0,
      format('T10: % must fire on INSERT (tgtype INSERT bit SET), tgtype=%s',
             c_triggers.tg_name, v_tgtype));
    PERFORM pg_temp.assert_true((v_tgtype & 16) <> 0,
      format('T10: % must fire on UPDATE (tgtype UPDATE bit SET), tgtype=%s',
             c_triggers.tg_name, v_tgtype));
    PERFORM pg_temp.assert_true((v_tgtype & 8) = 0,
      format('T10: % must NOT fire on DELETE (tgtype DELETE bit CLEAR), tgtype=%s',
             c_triggers.tg_name, v_tgtype));
    PERFORM pg_temp.assert_true((v_tgtype & 32) = 0,
      format('T10: % must NOT fire on TRUNCATE (tgtype TRUNCATE bit CLEAR), tgtype=%s',
             c_triggers.tg_name, v_tgtype));

    -- tgattr: EXATAMENTE 1 coluna, cujo attnum = coluna UPDATE OF esperada.
    v_attnums := string_to_array(btrim(v_tgattr::text), ' ')::smallint[];
    PERFORM pg_temp.assert_true(
      v_attnums IS NOT NULL AND array_length(v_attnums, 1) = 1,
      format('T10: % must reference EXACTLY ONE UPDATE OF column via tgattr, got tgattr=%L',
             c_triggers.tg_name, v_tgattr::text));
    SELECT att.attnum INTO v_expected_attnum
      FROM pg_attribute att
     WHERE att.attrelid = v_expected_tgrelid
       AND att.attname  = c_triggers.upd_of_col
       AND att.attnum > 0
       AND NOT att.attisdropped;
    PERFORM pg_temp.assert_true(v_expected_attnum IS NOT NULL,
      format('T10: column %s.%s not found for UPDATE OF resolution',
             c_triggers.tbl_name, c_triggers.upd_of_col));
    PERFORM pg_temp.assert_true(v_attnums[1] = v_expected_attnum,
      format('T10: % UPDATE OF column must be %s (attnum=%s), got tgattr=%L',
             c_triggers.tg_name, c_triggers.upd_of_col,
             v_expected_attnum, v_tgattr::text));

    -- Diagnóstico complementar (NÃO normativo) via pg_get_triggerdef.
    v_def_diag := pg_temp.assert_trigger_definition(c_triggers.tg_name);
    PERFORM pg_temp.assert_true(
      position('CONSTRAINT TRIGGER' in v_def_diag) > 0,
      format('T10: diagnostic — pg_get_triggerdef for % must include CONSTRAINT TRIGGER, def=%s',
             c_triggers.tg_name, v_def_diag));
  END LOOP;

  -- Contagem global fechada: EXATAMENTE 4 triggers não-internos usando as
  -- quatro funções F1 (rejeita quinto trigger reutilizando as mesmas fns).
  SELECT count(*) INTO v_global_count
    FROM pg_trigger tg
    JOIN pg_proc    p ON p.oid = tg.tgfoid
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE NOT tg.tgisinternal
     AND n.nspname = 'public'
     AND p.proname IN (
       'pcp_check_attempt_batch_mirror',
       'pcp_check_batch_attempt_mirror',
       'pcp_ingestions_check_current_attempt',
       'pcp_ingestions_check_succeeded_attempt'
     );
  PERFORM pg_temp.assert_true(v_global_count = 4,
    format('T10: expected EXACTLY 4 non-internal triggers using the 4 F1 trigger functions, got %s',
           v_global_count));
END
$t10$;
ROLLBACK;

-- =====================================================================
-- T11: as quatro trigger functions são owner=postgres, SECURITY DEFINER,
--      plpgsql e sem EXECUTE para PUBLIC/anon/authenticated/service_role.
-- =====================================================================
BEGIN;
DO $t11$
DECLARE
  v_ok int;
  v_exec int;
BEGIN
  SELECT count(*) INTO v_ok
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    JOIN pg_language l ON l.oid = p.prolang
    JOIN pg_roles    r ON r.oid = p.proowner
   WHERE n.nspname='public'
     AND p.proname IN ('pcp_check_attempt_batch_mirror','pcp_check_batch_attempt_mirror',
                       'pcp_ingestions_check_current_attempt','pcp_ingestions_check_succeeded_attempt')
     AND l.lanname='plpgsql'
     AND p.prosecdef IS TRUE
     AND r.rolname='postgres';
  PERFORM pg_temp.assert_true(v_ok = 4,
    format('T11: expected 4 plpgsql SECDEF owner=postgres trigger fns, got %s', v_ok));

  SELECT count(*) INTO v_exec
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace,
         aclexplode(coalesce(p.proacl, '{}'::aclitem[])) a
    LEFT JOIN pg_roles gr ON gr.oid = a.grantee
   WHERE n.nspname='public'
     AND p.proname IN ('pcp_check_attempt_batch_mirror','pcp_check_batch_attempt_mirror',
                       'pcp_ingestions_check_current_attempt','pcp_ingestions_check_succeeded_attempt')
     AND a.privilege_type='EXECUTE'
     AND (a.grantee = 0 OR gr.rolname IN ('anon','authenticated','service_role'));
  PERFORM pg_temp.assert_true(v_exec = 0,
    format('T11: trigger fns must have no EXECUTE for PUBLIC/anon/auth/service_role, got %s', v_exec));
END
$t11$;
ROLLBACK;

-- =====================================================================
-- T12: search_path exato das quatro trigger functions:
--      pg_catalog, public, pg_temp
-- =====================================================================
BEGIN;
DO $t12$
DECLARE v_ok int;
BEGIN
  SELECT count(*) INTO v_ok
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname='public'
     AND p.proname IN ('pcp_check_attempt_batch_mirror','pcp_check_batch_attempt_mirror',
                       'pcp_ingestions_check_current_attempt','pcp_ingestions_check_succeeded_attempt')
     AND 'search_path=pg_catalog, public, pg_temp' = ANY (coalesce(p.proconfig,'{}'::text[]));
  PERFORM pg_temp.assert_true(v_ok = 4,
    format('T12: expected 4 trigger fns with search_path=pg_catalog, public, pg_temp — got %s', v_ok));
END
$t12$;
ROLLBACK;
-- =====================================================================
-- T13: inventário FECHADO de exatamente 18 funções F1 no schema public,
--      cada uma com assinatura EXATA e retorno EXATO. Também rejeita
--      overloads adicionais com os mesmos nomes. Helper usado:
--      pg_temp.assert_function_signature. Sem PROCEDURE/FUNCTION local.
-- =====================================================================
BEGIN;
DO $t13$
DECLARE
  v_count int;
  r RECORD;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      -- 8 helpers
      ('public.pcp_hash_token(text,text)',                                                                           'bytea'),
      ('public.pcp_bytea_eq_ct(bytea,bytea)',                                                                        'boolean'),
      ('public.pcp_norm_extracted_at(timestamp with time zone)',                                                     'text'),
      ('public.pcp_error_message_for(text,public.pcp_error_code)',                                                   'text'),
      ('public.pcp_json_to_uint32(jsonb,boolean)',                                                                   'bigint'),
      ('public.pcp_normalize_counters(jsonb,text)',                                                                  'jsonb'),
      ('public.pcp_normalize_integrity_facts(jsonb)',                                                                'jsonb'),
      ('public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb,text)',                                            'bytea'),
      -- 4 trigger functions
      ('public.pcp_check_attempt_batch_mirror()',                                                                    'trigger'),
      ('public.pcp_check_batch_attempt_mirror()',                                                                    'trigger'),
      ('public.pcp_ingestions_check_current_attempt()',                                                              'trigger'),
      ('public.pcp_ingestions_check_succeeded_attempt()',                                                            'trigger'),
      -- 6 RPCs
      ('public.pcp_prepare(text,bigint,integer,date,timestamp with time zone,text,bytea)',                            'jsonb'),
      ('public.pcp_commit_begin(uuid,text,integer,text,text,interval)',                                              'jsonb'),
      ('public.pcp_lease_renew(uuid,text,integer,text,interval)',                                                    'jsonb'),
      ('public.pcp_lease_takeover(uuid,text,text,interval)',                                                         'jsonb'),
      ('public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer)',                          'uuid'),
      ('public.pcp_finalize(uuid,text,integer,text,text,jsonb,text,jsonb,public.pcp_error_code)',                     'jsonb')
    ) AS t(sig, ret)
  LOOP
    PERFORM pg_temp.assert_function_signature(r.sig, r.ret);
  END LOOP;

  -- Inventário FECHADO: nenhum overload adicional com nomes F1.
  SELECT count(*) INTO v_count
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public'
     AND p.proname IN ('pcp_hash_token','pcp_bytea_eq_ct','pcp_norm_extracted_at',
                       'pcp_error_message_for','pcp_json_to_uint32',
                       'pcp_normalize_counters','pcp_normalize_integrity_facts',
                       'pcp_finalization_digest',
                       'pcp_check_attempt_batch_mirror','pcp_check_batch_attempt_mirror',
                       'pcp_ingestions_check_current_attempt',
                       'pcp_ingestions_check_succeeded_attempt',
                       'pcp_prepare','pcp_commit_begin','pcp_lease_renew',
                       'pcp_lease_takeover','pcp_open_import_batch_system','pcp_finalize');
  PERFORM pg_temp.assert_true(v_count = 18,
    format('T13: F1 name-space must expose exactly 18 functions (no extra overloads), got %s', v_count));
END
$t13$;
ROLLBACK;

-- =====================================================================
-- T14: seis RPCs F1 são owner=postgres, SECURITY DEFINER, search_path
--      exato pg_catalog, public, pg_temp.
-- =====================================================================
BEGIN;
DO $t14$
DECLARE v_ok int;
BEGIN
  SELECT count(*) INTO v_ok
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    JOIN pg_roles    r ON r.oid = p.proowner
   WHERE n.nspname='public'
     AND p.proname IN ('pcp_prepare','pcp_commit_begin','pcp_lease_renew',
                       'pcp_lease_takeover','pcp_open_import_batch_system','pcp_finalize')
     AND r.rolname = 'postgres'
     AND p.prosecdef IS TRUE
     AND 'search_path=pg_catalog, public, pg_temp' = ANY (coalesce(p.proconfig,'{}'::text[]));
  PERFORM pg_temp.assert_true(v_ok = 6,
    format('T14: expected 6 RPCs owner=postgres SECDEF search_path exact, got %s', v_ok));
END
$t14$;
ROLLBACK;

-- =====================================================================
-- T15: RLS habilitado em pcp_ingestions e pcp_ingestion_attempts.
-- =====================================================================
BEGIN;
DO $t15$
DECLARE v_ok int;
BEGIN
  SELECT count(*) INTO v_ok
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname='public'
     AND c.relname IN ('pcp_ingestions','pcp_ingestion_attempts')
     AND c.relrowsecurity IS TRUE;
  PERFORM pg_temp.assert_true(v_ok = 2,
    format('T15: expected RLS enabled on 2 pcp_* tables, got %s', v_ok));
END
$t15$;
ROLLBACK;

-- =====================================================================
-- T16: zero policies em pcp_ingestions e zero em pcp_ingestion_attempts.
-- =====================================================================
BEGIN;
DO $t16$
DECLARE v_ing int; v_att int;
BEGIN
  SELECT count(*) INTO v_ing FROM pg_policies
   WHERE schemaname='public' AND tablename='pcp_ingestions';
  PERFORM pg_temp.assert_true(v_ing = 0,
    format('T16: pcp_ingestions must have 0 policies, got %s', v_ing));

  SELECT count(*) INTO v_att FROM pg_policies
   WHERE schemaname='public' AND tablename='pcp_ingestion_attempts';
  PERFORM pg_temp.assert_true(v_att = 0,
    format('T16: pcp_ingestion_attempts must have 0 policies, got %s', v_att));
END
$t16$;
ROLLBACK;
-- =====================================================================
-- T17: policy import_batches_select_own_or_mgmt em import_batches:
--      * existe EXATAMENTE UMA linha com esse nome;
--      * cmd = SELECT;
--      * roles = exatamente {authenticated};
--      * expressão USING com árvore booleana EXATA:
--
--          (raiz OR de nível superior, com dois ramos)
--
--          public.is_management(auth.uid())
--          OR
--          ( actor_kind = 'user' AND imported_by = auth.uid() )
--
--      A validação (C.1.b.4) é feita por análise consciente de
--      profundidade de parênteses (helpers pg_temp.pcp_strip_outer_parens,
--      pcp_split_top, pcp_norm_atom). Parênteses de chamadas de função
--      (auth.uid(), is_management(...)) e parênteses que definem o
--      agrupamento AND do ramo direito são preservados.
--
--      Exemplos de árvore booleana REJEITADA:
--        REJEITA : (is_management(auth.uid()) OR actor_kind='user')
--                  AND imported_by=auth.uid()
--          — nesse caso a raiz é AND, não OR; e o ramo direito perde o
--          grupo actor_kind AND imported_by esperado.
--        REJEITA : terceiro ramo OR, condição adicional em qualquer
--          ramo, AND acima do OR raiz, OR dentro do ramo AND,
--          inversão de agrupamento, ou qualquer outra função/coluna.
-- =====================================================================
BEGIN;
DO $t17$
DECLARE
  v_count       int;
  v_cmd         text;
  v_roles       text[];
  v_using       text;
  v_root        text;
  v_or_parts    text[];
  v_left        text;
  v_right       text;
  v_left_check  text[];
  v_right_ands  text[];
  v_right_atoms text[];
  v_left_atom   text;
  i             int;
  c_left_expected  constant text := 'is_management(auth.uid())';
  c_right_expected constant text[] := ARRAY[
    'actor_kind=''user''',
    'imported_by=auth.uid()'
  ];
BEGIN
  SELECT count(*) INTO v_count
    FROM pg_policies
   WHERE schemaname='public' AND tablename='import_batches'
     AND policyname='import_batches_select_own_or_mgmt';
  PERFORM pg_temp.assert_true(v_count = 1,
    format('T17: expected EXACTLY 1 policy import_batches_select_own_or_mgmt, got %s',
           v_count));

  SELECT cmd, roles, qual
    INTO v_cmd, v_roles, v_using
    FROM pg_policies
   WHERE schemaname='public' AND tablename='import_batches'
     AND policyname='import_batches_select_own_or_mgmt';

  PERFORM pg_temp.assert_true(v_cmd = 'SELECT',
    format('T17: cmd must be SELECT, got %s', v_cmd));
  PERFORM pg_temp.assert_true(
    v_roles = ARRAY['authenticated']::text[],
    format('T17: roles must be exactly {authenticated}, got %s', v_roles::text));

  PERFORM pg_temp.assert_true(v_using IS NOT NULL,
    'T17: pg_policies.qual returned NULL for import_batches_select_own_or_mgmt');

  -- Raiz precisa ser OR de nível superior com EXATAMENTE dois ramos.
  v_root := pg_temp.pcp_strip_outer_parens(v_using);
  v_or_parts := pg_temp.pcp_split_top(v_root, 'OR');
  PERFORM pg_temp.assert_true(
    array_length(v_or_parts, 1) = 2,
    format('T17: root must be a top-level OR with EXACTLY 2 branches, got %s. raw=%L root=%L',
           array_length(v_or_parts, 1), v_using, v_root));

  v_left  := pg_temp.pcp_strip_outer_parens(v_or_parts[1]);
  v_right := pg_temp.pcp_strip_outer_parens(v_or_parts[2]);

  -- Nenhum ramo pode conter OR de nível superior.
  v_left_check := pg_temp.pcp_split_top(v_left, 'OR');
  PERFORM pg_temp.assert_true(
    array_length(v_left_check, 1) = 1,
    format('T17: left branch must NOT contain a top-level OR. branch=%L', v_left));
  v_left_check := pg_temp.pcp_split_top(v_right, 'OR');
  PERFORM pg_temp.assert_true(
    array_length(v_left_check, 1) = 1,
    format('T17: right branch must NOT contain a top-level OR. branch=%L', v_right));

  -- Ramo esquerdo: átomo único = chamada de função is_management(auth.uid()).
  --                não pode ser um AND (rejeita agrupamento indevido).
  v_left_check := pg_temp.pcp_split_top(v_left, 'AND');
  PERFORM pg_temp.assert_true(
    array_length(v_left_check, 1) = 1,
    format('T17: left branch must be a single atom (no top-level AND), got %s parts. branch=%L',
           array_length(v_left_check, 1), v_left));
  v_left_atom := pg_temp.pcp_norm_atom(v_left);
  PERFORM pg_temp.assert_true(
    v_left_atom = c_left_expected,
    format('T17: left branch must be exactly %L, got %L. raw=%L',
           c_left_expected, v_left_atom, v_left));

  -- Ramo direito: AND de EXATAMENTE dois átomos, no conjunto fechado.
  v_right_ands := pg_temp.pcp_split_top(v_right, 'AND');
  PERFORM pg_temp.assert_true(
    array_length(v_right_ands, 1) = 2,
    format('T17: right branch must be AND with EXACTLY 2 atoms, got %s. branch=%L',
           array_length(v_right_ands, 1), v_right));

  v_right_atoms := ARRAY[]::text[];
  FOR i IN 1..2 LOOP
    v_right_atoms := v_right_atoms || pg_temp.pcp_norm_atom(v_right_ands[i]);
  END LOOP;

  PERFORM pg_temp.assert_true(
    (SELECT count(*)::int FROM unnest(v_right_atoms) a
      WHERE a = ANY (c_right_expected)) = 2
      AND (SELECT count(DISTINCT a)::int FROM unnest(v_right_atoms) a) = 2,
    format('T17: right branch atoms must be exactly %L, got %L. raw=%L',
           c_right_expected, v_right_atoms, v_right));
END
$t17$;
ROLLBACK;


-- =====================================================================
-- T18: EXECUTE efetivo nulo para anon e authenticated sobre TODAS as 18
--      assinaturas F1. A verificação usa has_function_privilege por OID,
--      cobrindo grant direto, grant via PUBLIC e privilégios herdados.
-- =====================================================================
BEGIN;
DO $t18$
DECLARE
  v_oid oid;
  v_sig text;
  v_role text;
  v_bad int := 0;
  v_total int := 0;
  v_signatures text[] := ARRAY[
    'public.pcp_hash_token(text,text)',
    'public.pcp_bytea_eq_ct(bytea,bytea)',
    'public.pcp_norm_extracted_at(timestamp with time zone)',
    'public.pcp_error_message_for(text,public.pcp_error_code)',
    'public.pcp_json_to_uint32(jsonb,boolean)',
    'public.pcp_normalize_counters(jsonb,text)',
    'public.pcp_normalize_integrity_facts(jsonb)',
    'public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb,text)',
    'public.pcp_check_attempt_batch_mirror()',
    'public.pcp_check_batch_attempt_mirror()',
    'public.pcp_ingestions_check_current_attempt()',
    'public.pcp_ingestions_check_succeeded_attempt()',
    'public.pcp_prepare(text,bigint,integer,date,timestamp with time zone,text,bytea)',
    'public.pcp_commit_begin(uuid,text,integer,text,text,interval)',
    'public.pcp_lease_renew(uuid,text,integer,text,interval)',
    'public.pcp_lease_takeover(uuid,text,text,interval)',
    'public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer)',
    'public.pcp_finalize(uuid,text,integer,text,text,jsonb,text,jsonb,public.pcp_error_code)'
  ];
BEGIN
  FOREACH v_sig IN ARRAY v_signatures LOOP
    v_oid := to_regprocedure(v_sig);
    IF v_oid IS NULL THEN
      RAISE EXCEPTION 'T18: signature % not found (OID lookup failed)', v_sig;
    END IF;
    v_total := v_total + 1;
    FOREACH v_role IN ARRAY ARRAY['anon','authenticated'] LOOP
      IF has_function_privilege(v_role, v_oid, 'EXECUTE') THEN
        RAISE EXCEPTION 'T18: role % has effective EXECUTE on %', v_role, v_sig;
      END IF;
    END LOOP;
  END LOOP;
  PERFORM pg_temp.assert_true(v_total = 18,
    format('T18: expected 18 signatures inspected, got %s', v_total));
END
$t18$;
ROLLBACK;

-- =====================================================================
-- T19: authenticated NÃO possui privilégio efetivo (SELECT/INSERT/UPDATE/
--      DELETE/TRUNCATE/REFERENCES/TRIGGER; e MAINTAIN quando PG>=17) em
--      pcp_ingestions/pcp_ingestion_attempts. service_role possui TODOS
--      os privilégios clássicos EM CADA tabela (validados um a um).
-- =====================================================================
BEGIN;
DO $t19$
DECLARE
  v_tbl  text;
  v_priv text;
  v_srv_maintain bool;
  v_pg_ver int := current_setting('server_version_num')::int;
  v_privs_classic text[] :=
    ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER'];
BEGIN
  FOREACH v_tbl IN ARRAY ARRAY['pcp_ingestions','pcp_ingestion_attempts'] LOOP
    FOREACH v_priv IN ARRAY v_privs_classic LOOP
      IF has_table_privilege('authenticated',
                             format('public.%I', v_tbl)::regclass, v_priv) THEN
        RAISE EXCEPTION 'T19: authenticated must NOT have % on public.%',
          v_priv, v_tbl;
      END IF;
      IF NOT has_table_privilege('service_role',
                                 format('public.%I', v_tbl)::regclass, v_priv) THEN
        RAISE EXCEPTION 'T19: service_role must have % on public.%',
          v_priv, v_tbl;
      END IF;
    END LOOP;

    IF v_pg_ver >= 170000 THEN
      -- MAINTAIN existe a partir do PG17.
      IF has_table_privilege('authenticated',
                             format('public.%I', v_tbl)::regclass, 'MAINTAIN') THEN
        RAISE EXCEPTION 'T19: authenticated must NOT have MAINTAIN on public.%',
          v_tbl;
      END IF;
      IF NOT has_table_privilege('service_role',
                                 format('public.%I', v_tbl)::regclass, 'MAINTAIN') THEN
        RAISE EXCEPTION 'T19: service_role must have MAINTAIN on public.% (PG>=17)',
          v_tbl;
      END IF;
    END IF;
  END LOOP;
END
$t19$;
ROLLBACK;
-- =====================================================================
-- T20: privilégios efetivos por assinatura/OID e tabela.
--      * service_role: EXECUTE em cada uma das 8 helpers + 6 RPCs = 14;
--      * service_role: SEM EXECUTE em cada uma das 4 trigger functions;
--      * import_batches: authenticated exatamente {SELECT} (efetivo);
--                        service_role todos os clássicos (+ MAINTAIN PG17);
--                        anon e PUBLIC sem privilégio efetivo, incluindo
--                        ausência de MAINTAIN em PG>=17;
--      * sandbox_exec (quando existir): zero privilégio efetivo em
--        qualquer das 18 fns F1 e ausência de MAINTAIN (PG>=17) nas
--        tabelas pcp_ingestions, pcp_ingestion_attempts e import_batches;
--        além dos privilégios clássicos já validados como ausentes.
-- =====================================================================
BEGIN;
DO $t20$
DECLARE
  v_sig  text;
  v_oid  oid;
  v_priv text;
  v_pg_ver int := current_setting('server_version_num')::int;
  v_all_privs text[] :=
    ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER'];

  v_srv_exec  text[] := ARRAY[
    'public.pcp_hash_token(text,text)',
    'public.pcp_bytea_eq_ct(bytea,bytea)',
    'public.pcp_norm_extracted_at(timestamp with time zone)',
    'public.pcp_error_message_for(text,public.pcp_error_code)',
    'public.pcp_json_to_uint32(jsonb,boolean)',
    'public.pcp_normalize_counters(jsonb,text)',
    'public.pcp_normalize_integrity_facts(jsonb)',
    'public.pcp_finalization_digest(uuid,text,jsonb,text,jsonb,text)',
    'public.pcp_prepare(text,bigint,integer,date,timestamp with time zone,text,bytea)',
    'public.pcp_commit_begin(uuid,text,integer,text,text,interval)',
    'public.pcp_lease_renew(uuid,text,integer,text,interval)',
    'public.pcp_lease_takeover(uuid,text,text,interval)',
    'public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer)',
    'public.pcp_finalize(uuid,text,integer,text,text,jsonb,text,jsonb,public.pcp_error_code)'
  ];
  v_srv_noexec text[] := ARRAY[
    'public.pcp_check_attempt_batch_mirror()',
    'public.pcp_check_batch_attempt_mirror()',
    'public.pcp_ingestions_check_current_attempt()',
    'public.pcp_ingestions_check_succeeded_attempt()'
  ];
  v_all_fns text[];
  v_tbl text;
BEGIN
  -- service_role possui EXECUTE nas 14 assinaturas alvo.
  FOREACH v_sig IN ARRAY v_srv_exec LOOP
    v_oid := to_regprocedure(v_sig);
    IF v_oid IS NULL THEN
      RAISE EXCEPTION 'T20: signature % not found', v_sig;
    END IF;
    IF NOT has_function_privilege('service_role', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'T20: service_role must have EXECUTE on %', v_sig;
    END IF;
  END LOOP;

  -- service_role NÃO possui EXECUTE nas 4 trigger functions.
  FOREACH v_sig IN ARRAY v_srv_noexec LOOP
    v_oid := to_regprocedure(v_sig);
    IF v_oid IS NULL THEN
      RAISE EXCEPTION 'T20: trigger fn % not found', v_sig;
    END IF;
    IF has_function_privilege('service_role', v_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'T20: service_role must NOT have EXECUTE on %', v_sig;
    END IF;
  END LOOP;

  -- import_batches: authenticated exatamente {SELECT} efetivo.
  IF NOT has_table_privilege('authenticated',
                             'public.import_batches'::regclass, 'SELECT') THEN
    RAISE EXCEPTION 'T20: authenticated must have effective SELECT on import_batches';
  END IF;
  FOREACH v_priv IN ARRAY ARRAY['INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER'] LOOP
    IF has_table_privilege('authenticated',
                           'public.import_batches'::regclass, v_priv) THEN
      RAISE EXCEPTION 'T20: authenticated must NOT have % on import_batches', v_priv;
    END IF;
  END LOOP;
  IF v_pg_ver >= 170000 THEN
    IF has_table_privilege('authenticated',
                           'public.import_batches'::regclass, 'MAINTAIN') THEN
      RAISE EXCEPTION 'T20: authenticated must NOT have MAINTAIN on import_batches';
    END IF;
  END IF;

  -- import_batches: service_role possui todos os clássicos (+ MAINTAIN PG17).
  FOREACH v_priv IN ARRAY v_all_privs LOOP
    IF NOT has_table_privilege('service_role',
                               'public.import_batches'::regclass, v_priv) THEN
      RAISE EXCEPTION 'T20: service_role must have % on import_batches', v_priv;
    END IF;
  END LOOP;
  IF v_pg_ver >= 170000 THEN
    IF NOT has_table_privilege('service_role',
                               'public.import_batches'::regclass, 'MAINTAIN') THEN
      RAISE EXCEPTION 'T20: service_role must have MAINTAIN on import_batches (PG>=17)';
    END IF;
  END IF;

  -- import_batches: anon e PUBLIC sem privilégio efetivo (clássicos).
  FOREACH v_priv IN ARRAY v_all_privs LOOP
    IF has_table_privilege('anon',
                           'public.import_batches'::regclass, v_priv) THEN
      RAISE EXCEPTION 'T20: anon must NOT have % on import_batches', v_priv;
    END IF;
    IF has_table_privilege('PUBLIC',
                           'public.import_batches'::regclass, v_priv) THEN
      RAISE EXCEPTION 'T20: PUBLIC must NOT have % on import_batches', v_priv;
    END IF;
  END LOOP;

  -- import_batches: anon e PUBLIC também NÃO podem ter MAINTAIN em PG>=17.
  IF v_pg_ver >= 170000 THEN
    IF has_table_privilege('anon',
                           'public.import_batches'::regclass, 'MAINTAIN') THEN
      RAISE EXCEPTION 'T20: anon must NOT have MAINTAIN on import_batches (PG>=17)';
    END IF;
    IF has_table_privilege('PUBLIC',
                           'public.import_batches'::regclass, 'MAINTAIN') THEN
      RAISE EXCEPTION 'T20: PUBLIC must NOT have MAINTAIN on import_batches (PG>=17)';
    END IF;
  END IF;

  -- sandbox_exec (opcional): zero privilégio efetivo em 18 fns e 3 tabelas.
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname='sandbox_exec') THEN
    v_all_fns := v_srv_exec || v_srv_noexec;
    FOREACH v_sig IN ARRAY v_all_fns LOOP
      v_oid := to_regprocedure(v_sig);
      IF v_oid IS NULL THEN
        RAISE EXCEPTION 'T20: signature % not found (sandbox_exec check)', v_sig;
      END IF;
      IF has_function_privilege('sandbox_exec', v_oid, 'EXECUTE') THEN
        RAISE EXCEPTION 'T20: sandbox_exec must NOT have EXECUTE on %', v_sig;
      END IF;
    END LOOP;

    FOREACH v_priv IN ARRAY v_all_privs LOOP
      IF has_table_privilege('sandbox_exec',
                             'public.pcp_ingestions'::regclass, v_priv) THEN
        RAISE EXCEPTION 'T20: sandbox_exec must NOT have % on pcp_ingestions', v_priv;
      END IF;
      IF has_table_privilege('sandbox_exec',
                             'public.pcp_ingestion_attempts'::regclass, v_priv) THEN
        RAISE EXCEPTION 'T20: sandbox_exec must NOT have % on pcp_ingestion_attempts', v_priv;
      END IF;
      IF has_table_privilege('sandbox_exec',
                             'public.import_batches'::regclass, v_priv) THEN
        RAISE EXCEPTION 'T20: sandbox_exec must NOT have % on import_batches', v_priv;
      END IF;
    END LOOP;

    -- PG>=17: sandbox_exec também NÃO pode ter MAINTAIN nas 3 tabelas.
    IF v_pg_ver >= 170000 THEN
      FOREACH v_tbl IN ARRAY ARRAY['pcp_ingestions','pcp_ingestion_attempts','import_batches'] LOOP
        IF has_table_privilege('sandbox_exec',
                               format('public.%I', v_tbl)::regclass, 'MAINTAIN') THEN
          RAISE EXCEPTION 'T20: sandbox_exec must NOT have MAINTAIN on public.% (PG>=17)', v_tbl;
        END IF;
      END LOOP;
    END IF;
  END IF;
END
$t20$;
ROLLBACK;

-- =====================================================================
-- =====================================================================
-- SUB-TURNO C.1.c — HELPERS pg_temp ADICIONAIS
-- =====================================================================
-- Estes helpers atendem exclusivamente às asserções comportamentais
-- reescritas em T21..T27 e T30..T58. Eles NÃO substituem os 12 helpers
-- pg_temp herdados de C.1.b.4 (preservados byte a byte acima). Cada
-- helper permanece dentro do namespace pg_temp e é destruído ao fim
-- da sessão psql. Nenhum objeto permanente é criado.
--
-- Convenções:
--   * assert_raises_exact compara SQLSTATE, MESSAGE_TEXT e DETAIL por
--     igualdade estrita (não substring). Quando _expected_detail é
--     NULL, aceita apenas DETAIL ausente ou string vazia. Falha
--     imediatamente se nenhuma exceção ocorrer ou se qualquer campo
--     divergir. Erros do próprio helper propagam sem serem engolidos.
--   * Os helpers de fixture geram valores únicos por rótulo textual
--     (sha256/token raw/github_run_id) sem escrever no schema public.
--     A geração se dá por hash de rótulo+clock_timestamp() para
--     unicidade dentro do ROLLBACK externo do teste.
--   * O SHA e o token raw retornados são hex64 (32 bytes serializados).
--   * pcp_prepare recebe reservation_token_hash como bytea de 32 bytes
--     obtido via public.pcp_hash_token('reservation:v1', <raw>).
-- =====================================================================

CREATE FUNCTION pg_temp.assert_raises_exact(
  _stmt              text,
  _expected_sqlstate text,
  _expected_message  text,
  _expected_detail   text,
  _label             text
) RETURNS void
LANGUAGE plpgsql
AS $c1c_are$
DECLARE
  v_state  text;
  v_msg    text;
  v_det    text;
  v_raised boolean := false;
BEGIN
  BEGIN
    EXECUTE _stmt;
  EXCEPTION WHEN OTHERS THEN
    v_raised := true;
    GET STACKED DIAGNOSTICS
      v_state = RETURNED_SQLSTATE,
      v_msg   = MESSAGE_TEXT,
      v_det   = PG_EXCEPTION_DETAIL;
  END;

  IF NOT v_raised THEN
    RAISE EXCEPTION
      'assert_raises_exact[%]: nenhuma exceção ocorreu; stmt=%',
      _label, _stmt;
  END IF;

  IF v_state IS DISTINCT FROM _expected_sqlstate THEN
    RAISE EXCEPTION
      'assert_raises_exact[%]: SQLSTATE esperado=% recebido=%; msg=%',
      _label, _expected_sqlstate, COALESCE(v_state, '<NULL>'), COALESCE(v_msg, '<NULL>');
  END IF;

  IF v_msg IS DISTINCT FROM _expected_message THEN
    RAISE EXCEPTION
      'assert_raises_exact[%]: MESSAGE esperada=% recebida=%',
      _label, _expected_message, COALESCE(v_msg, '<NULL>');
  END IF;

  IF _expected_detail IS NULL THEN
    IF v_det IS NOT NULL AND v_det <> '' THEN
      RAISE EXCEPTION
        'assert_raises_exact[%]: DETAIL esperado ausente/vazio, recebido=%',
        _label, v_det;
    END IF;
  ELSE
    IF v_det IS DISTINCT FROM _expected_detail THEN
      RAISE EXCEPTION
        'assert_raises_exact[%]: DETAIL esperado=% recebido=%',
        _label, _expected_detail, COALESCE(v_det, '<NULL>');
    END IF;
  END IF;
END
$c1c_are$;

-- Fixture: SHA-256 hex64 único por rótulo textual + clock_timestamp().
-- Não persiste linhas em nenhuma tabela; apenas devolve o hex.
CREATE FUNCTION pg_temp.pcp_fixture_sha(_label text) RETURNS text
LANGUAGE sql
AS $c1c_fsha$
  SELECT encode(
           pg_catalog.sha256(
             pg_catalog.convert_to(
               'sha:' || _label || ':' || clock_timestamp()::text,
               'UTF8'
             )
           ),
           'hex'
         )
$c1c_fsha$;

-- Fixture: token raw hex64 único por rótulo textual + clock_timestamp().
CREATE FUNCTION pg_temp.pcp_fixture_token(_label text) RETURNS text
LANGUAGE sql
AS $c1c_ftok$
  SELECT encode(
           pg_catalog.sha256(
             pg_catalog.convert_to(
               'tok:' || _label || ':' || clock_timestamp()::text,
               'UTF8'
             )
           ),
           'hex'
         )
$c1c_ftok$;

-- Fixture: github_run_id único por rótulo textual + clock_timestamp().
CREATE FUNCTION pg_temp.pcp_fixture_run_id(_label text) RETURNS text
LANGUAGE sql
AS $c1c_frun$
  SELECT 'run-' || _label || '-' ||
         replace(replace(clock_timestamp()::text, ' ', 'T'), '+', 'p')
$c1c_frun$;

-- Comparação de tolerância pequena em segundos entre dois instantes.
CREATE FUNCTION pg_temp.pcp_within(
  _a timestamptz, _b timestamptz, _tolerance interval
) RETURNS boolean
LANGUAGE sql
AS $c1c_win$
  SELECT _a IS NOT NULL AND _b IS NOT NULL
     AND abs(extract(epoch FROM (_a - _b))) <= extract(epoch FROM _tolerance)
$c1c_win$;

-- Contador oficial para row_count = 1 (usado em sucessos T24/T49).
CREATE FUNCTION pg_temp.pcp_counters_ok_one() RETURNS jsonb
LANGUAGE sql
AS $c1c_cnt1$
  SELECT jsonb_build_object(
    'imported', 1,
    'duplicatesIgnored', 0,
    'invalidCodDiscarded', 0,
    'invalidRowsDiscarded', 0,
    'totalRows', 1
  )
$c1c_cnt1$;

-- =====================================================================
-- T21: pcp_prepare — nova ingestão cria pcp_ingestions + attempt reserved
-- =====================================================================
-- Sub-turno C.1.c: reescrita comportamental. pcp_prepare retorna jsonb;
-- lemos por chaves reais. Contagens restringidas ao ingestion_id/attempt_id
-- criados pela própria fixture — nunca à tabela inteira.
-- =====================================================================
BEGIN;
DO $t21$
DECLARE
  v_sha         text  := pg_temp.pcp_fixture_sha('t21');
  v_tok         text  := pg_temp.pcp_fixture_token('t21');
  v_hash        bytea := public.pcp_hash_token('reservation:v1', v_tok);
  v_run         text  := pg_temp.pcp_fixture_run_id('t21');
  v_ref_date    date  := current_date;
  v_extracted   timestamptz := clock_timestamp();
  v_prep        jsonb;
  v_ing_id      uuid;
  v_att_id      uuid;
  r_ing         public.pcp_ingestions%ROWTYPE;
  r_att         public.pcp_ingestion_attempts%ROWTYPE;
  v_count       integer;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 1024::bigint, 1, v_ref_date, v_extracted, v_run, v_hash
         )
    INTO v_prep;

  IF v_prep IS NULL THEN
    RAISE EXCEPTION 'T21: pcp_prepare retornou NULL';
  END IF;
  IF (v_prep->>'resolution') IS DISTINCT FROM 'new_ingestion' THEN
    RAISE EXCEPTION 'T21: resolution esperada=new_ingestion recebida=%', v_prep->>'resolution';
  END IF;

  v_ing_id := (v_prep->>'ingestion_id')::uuid;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  IF v_ing_id IS NULL OR v_att_id IS NULL THEN
    RAISE EXCEPTION 'T21: ingestion_id/attempt_id nulo';
  END IF;
  IF (v_prep->>'reservation_token_version')::int IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'T21: reservation_token_version=% esperado=1', v_prep->>'reservation_token_version';
  END IF;
  IF (v_prep->>'commit_deadline')::timestamptz IS NULL THEN
    RAISE EXCEPTION 'T21: commit_deadline nulo';
  END IF;
  IF (v_prep->>'token_may_remain_valid_until')::timestamptz IS NULL THEN
    RAISE EXCEPTION 'T21: token_may_remain_valid_until nulo';
  END IF;
  IF (v_prep->>'internal_path') IS NULL OR length(v_prep->>'internal_path') = 0 THEN
    RAISE EXCEPTION 'T21: internal_path vazio';
  END IF;

  -- Contagem restrita ao ingestion criado pela fixture.
  SELECT count(*) INTO v_count
    FROM public.pcp_ingestions WHERE id = v_ing_id;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'T21: pcp_ingestions com id da fixture count=%', v_count;
  END IF;

  SELECT * INTO r_ing FROM public.pcp_ingestions WHERE id = v_ing_id;
  IF r_ing.source IS DISTINCT FROM 'pcp-connect' THEN
    RAISE EXCEPTION 'T21: source=% esperado=pcp-connect', r_ing.source;
  END IF;
  IF r_ing.sha256 IS DISTINCT FROM lower(v_sha) THEN
    RAISE EXCEPTION 'T21: sha256 divergente';
  END IF;
  IF r_ing.size_bytes IS DISTINCT FROM 1024 THEN
    RAISE EXCEPTION 'T21: size_bytes divergente';
  END IF;
  IF r_ing.row_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'T21: row_count divergente';
  END IF;
  IF r_ing.reference_date IS DISTINCT FROM v_ref_date THEN
    RAISE EXCEPTION 'T21: reference_date divergente';
  END IF;
  IF r_ing.status IS DISTINCT FROM 'active'::public.pcp_ingestion_status THEN
    RAISE EXCEPTION 'T21: status=% esperado=active', r_ing.status;
  END IF;
  IF r_ing.current_attempt_id IS DISTINCT FROM v_att_id THEN
    RAISE EXCEPTION 'T21: current_attempt_id divergente';
  END IF;
  IF r_ing.succeeded_attempt_id IS NOT NULL THEN
    RAISE EXCEPTION 'T21: succeeded_attempt_id deveria ser NULL';
  END IF;

  -- Contagem restrita ao ingestion_id da fixture.
  SELECT count(*) INTO v_count
    FROM public.pcp_ingestion_attempts WHERE ingestion_id = v_ing_id;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'T21: attempts vinculados ao ingestion count=%', v_count;
  END IF;

  SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  IF r_att.ingestion_id IS DISTINCT FROM v_ing_id THEN
    RAISE EXCEPTION 'T21: attempt.ingestion_id divergente';
  END IF;
  IF r_att.attempt_number IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'T21: attempt_number=% esperado=1', r_att.attempt_number;
  END IF;
  IF r_att.state IS DISTINCT FROM 'reserved'::public.pcp_attempt_state THEN
    RAISE EXCEPTION 'T21: state=% esperado=reserved', r_att.state;
  END IF;
  IF r_att.github_run_id IS DISTINCT FROM v_run THEN
    RAISE EXCEPTION 'T21: github_run_id divergente';
  END IF;
  IF r_att.extracted_at IS DISTINCT FROM v_extracted THEN
    RAISE EXCEPTION 'T21: extracted_at divergente';
  END IF;
  IF r_att.reservation_token_hash IS DISTINCT FROM v_hash THEN
    RAISE EXCEPTION 'T21: reservation_token_hash divergente';
  END IF;
  IF r_att.reservation_token_version IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'T21: attempt.reservation_token_version divergente';
  END IF;
  IF r_att.commit_deadline IS NULL
     OR r_att.token_may_remain_valid_until IS NULL THEN
    RAISE EXCEPTION 'T21: attempt deadlines nulos';
  END IF;
  IF r_att.import_batch_id IS NOT NULL THEN
    RAISE EXCEPTION 'T21: attempt.import_batch_id deveria ser NULL após prepare';
  END IF;
END
$t21$;
ROLLBACK;

-- =====================================================================
-- T22: pcp_prepare — replay reservado incrementa reservation_token_version
-- =====================================================================
-- Sub-turno C.1.c: NÃO comparamos deadlines gerados por chamadas
-- consecutivas no mesmo BEGIN (now() é estável na transação). Em vez
-- disso, capturamos o deadline original, adulteramos os prazos físicos
-- da attempt para valores anteriores dentro da mesma transação, e após
-- o replay confirmamos que o attempt permanece o mesmo, a versão foi
-- incrementada, o hash trocado e os prazos restaurados aos valores
-- derivados de now() + 15 minutos e now() + 2 horas (isto é, iguais
-- aos originais dentro desta transação).
-- =====================================================================
BEGIN;
DO $t22$
DECLARE
  v_sha             text  := pg_temp.pcp_fixture_sha('t22');
  v_tok1            text  := pg_temp.pcp_fixture_token('t22-a');
  v_tok2            text  := pg_temp.pcp_fixture_token('t22-b');
  v_hash1           bytea := public.pcp_hash_token('reservation:v1', v_tok1);
  v_hash2           bytea := public.pcp_hash_token('reservation:v1', v_tok2);
  v_run             text  := pg_temp.pcp_fixture_run_id('t22');
  v_ref_date        date  := current_date;
  v_extracted       timestamptz := clock_timestamp();
  v_prep1           jsonb;
  v_prep2           jsonb;
  v_att_id          uuid;
  v_ing_id          uuid;
  v_orig_commit     timestamptz;
  v_orig_may_until  timestamptz;
  r_att             public.pcp_ingestion_attempts%ROWTYPE;
  v_count           integer;
  v_ver1            integer;
  v_expected_commit    timestamptz;
  v_expected_may_until timestamptz;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 2048::bigint, 1, v_ref_date, v_extracted, v_run, v_hash1
         )
    INTO v_prep1;

  v_ing_id       := (v_prep1->>'ingestion_id')::uuid;
  v_att_id       := (v_prep1->>'attempt_id')::uuid;
  v_ver1         := (v_prep1->>'reservation_token_version')::int;
  v_orig_commit  := (v_prep1->>'commit_deadline')::timestamptz;
  v_orig_may_until := (v_prep1->>'token_may_remain_valid_until')::timestamptz;

  -- Adultera prazos físicos para valores anteriores dentro da própria
  -- transação; assim provamos que o replay restaura os valores derivados
  -- de now() sem depender de deltas positivos entre chamadas.
  UPDATE public.pcp_ingestion_attempts
     SET commit_deadline              = timestamptz '2000-01-01 00:00:00+00',
         token_may_remain_valid_until = timestamptz '2000-01-01 00:00:00+00'
   WHERE id = v_att_id;

  SELECT public.pcp_prepare(
           v_sha, 2048::bigint, 1, v_ref_date, v_extracted, v_run, v_hash2
         )
    INTO v_prep2;

  IF (v_prep2->>'resolution') IS DISTINCT FROM 'replay' THEN
    RAISE EXCEPTION 'T22: resolution esperada=replay recebida=%', v_prep2->>'resolution';
  END IF;
  IF (v_prep2->>'ingestion_id')::uuid IS DISTINCT FROM v_ing_id THEN
    RAISE EXCEPTION 'T22: ingestion_id divergiu entre chamadas';
  END IF;
  IF (v_prep2->>'attempt_id')::uuid IS DISTINCT FROM v_att_id THEN
    RAISE EXCEPTION 'T22: attempt_id divergiu (nova tentativa não permitida)';
  END IF;
  IF (v_prep2->>'reservation_token_version')::int IS DISTINCT FROM (v_ver1 + 1) THEN
    RAISE EXCEPTION 'T22: reservation_token_version não incrementou +1 (v1=% v2=%)',
      v_ver1, v_prep2->>'reservation_token_version';
  END IF;

  SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  IF r_att.state IS DISTINCT FROM 'reserved'::public.pcp_attempt_state THEN
    RAISE EXCEPTION 'T22: state=% esperado=reserved', r_att.state;
  END IF;
  IF r_att.reservation_token_hash IS DISTINCT FROM v_hash2 THEN
    RAISE EXCEPTION 'T22: hash armazenado não foi atualizado para o segundo';
  END IF;
  IF r_att.reservation_token_hash = v_hash1 THEN
    RAISE EXCEPTION 'T22: hash antigo permaneceu armazenado';
  END IF;

  -- Prazos restaurados: como now() é estável na transação, os valores
  -- restaurados devem ser exatamente iguais aos originais capturados
  -- antes da adulteração (transaction_timestamp() + 15 min / + 2 h).
  v_expected_commit    := transaction_timestamp() + interval '15 minutes';
  v_expected_may_until := transaction_timestamp() + interval '2 hours';
  IF r_att.commit_deadline IS DISTINCT FROM v_expected_commit THEN
    RAISE EXCEPTION 'T22: commit_deadline pós-replay=% esperado=%',
      r_att.commit_deadline, v_expected_commit;
  END IF;
  IF r_att.token_may_remain_valid_until IS DISTINCT FROM v_expected_may_until THEN
    RAISE EXCEPTION 'T22: token_may_remain_valid_until pós-replay=% esperado=%',
      r_att.token_may_remain_valid_until, v_expected_may_until;
  END IF;
  IF r_att.commit_deadline IS DISTINCT FROM v_orig_commit THEN
    RAISE EXCEPTION 'T22: commit_deadline pós-replay difere do original capturado';
  END IF;
  IF r_att.token_may_remain_valid_until IS DISTINCT FROM v_orig_may_until THEN
    RAISE EXCEPTION 'T22: token_may_remain_valid_until pós-replay difere do original';
  END IF;
  IF r_att.last_upload_token_issued_at IS NULL THEN
    RAISE EXCEPTION 'T22: last_upload_token_issued_at nulo';
  END IF;

  SELECT count(*) INTO v_count
    FROM public.pcp_ingestion_attempts WHERE ingestion_id = v_ing_id;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'T22: replay não deve criar nova tentativa (n=%)', v_count;
  END IF;
END
$t22$;
ROLLBACK;

-- =====================================================================
-- T23: pcp_prepare — content_metadata_conflict em size/row_count/reference_date
-- =====================================================================
-- Cada divergência gera exatamente P0001 / content_metadata_conflict /
-- DETAIL NULL e não cria nova tentativa. Uso obrigatório de
-- pg_temp.assert_raises_exact.
-- =====================================================================
BEGIN;
DO $t23$
DECLARE
  v_sha       text  := pg_temp.pcp_fixture_sha('t23');
  v_tok       text  := pg_temp.pcp_fixture_token('t23');
  v_hash      bytea := public.pcp_hash_token('reservation:v1', v_tok);
  v_run       text  := pg_temp.pcp_fixture_run_id('t23-base');
  v_ref_date  date  := current_date;
  v_extracted timestamptz := clock_timestamp();
  v_prep      jsonb;
  v_ing_id    uuid;
  v_att_before integer;
  v_att_after  integer;
  v_hash_lit   text;
  v_sha_lit    text;
  v_ref_lit    text;
  v_ext_lit    text;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 4096::bigint, 3, v_ref_date, v_extracted, v_run, v_hash
         )
    INTO v_prep;
  v_ing_id := (v_prep->>'ingestion_id')::uuid;

  SELECT count(*) INTO v_att_before
    FROM public.pcp_ingestion_attempts WHERE ingestion_id = v_ing_id;

  v_hash_lit := 'decode(''' || encode(v_hash, 'hex') || ''', ''hex'')';
  v_sha_lit  := quote_literal(v_sha);
  v_ref_lit  := quote_literal(v_ref_date::text) || '::date';
  v_ext_lit  := quote_literal(v_extracted::text) || '::timestamptz';

  PERFORM pg_temp.assert_raises_exact(
    'SELECT public.pcp_prepare(' || v_sha_lit || ', 9999::bigint, 3, '
      || v_ref_lit || ', ' || v_ext_lit || ', '
      || quote_literal('run-t23-size') || ', ' || v_hash_lit || ')',
    'P0001', 'content_metadata_conflict', NULL,
    'T23-size_bytes'
  );

  PERFORM pg_temp.assert_raises_exact(
    'SELECT public.pcp_prepare(' || v_sha_lit || ', 4096::bigint, 99, '
      || v_ref_lit || ', ' || v_ext_lit || ', '
      || quote_literal('run-t23-rows') || ', ' || v_hash_lit || ')',
    'P0001', 'content_metadata_conflict', NULL,
    'T23-row_count'
  );

  PERFORM pg_temp.assert_raises_exact(
    'SELECT public.pcp_prepare(' || v_sha_lit || ', 4096::bigint, 3, '
      || quote_literal((v_ref_date + 1)::text) || '::date, '
      || v_ext_lit || ', '
      || quote_literal('run-t23-date') || ', ' || v_hash_lit || ')',
    'P0001', 'content_metadata_conflict', NULL,
    'T23-reference_date'
  );

  SELECT count(*) INTO v_att_after
    FROM public.pcp_ingestion_attempts WHERE ingestion_id = v_ing_id;
  IF v_att_after IS DISTINCT FROM v_att_before THEN
    RAISE EXCEPTION 'T23: divergências criaram tentativa (antes=% depois=%)',
      v_att_before, v_att_after;
  END IF;
END
$t23$;
ROLLBACK;

-- =====================================================================
-- T24: pcp_prepare — duplicate após succeeded (fluxo completo)
-- =====================================================================
-- Percorre reserved → uploaded → processing → succeeded via RPCs reais
-- e depois chama pcp_prepare com novo github_run_id sobre o mesmo SHA.
-- Espera resolution='duplicate' com o mesmo ingestion_id e o
-- succeeded_attempt_id preenchido. Contagens restringidas ao
-- ingestion_id da fixture.
-- =====================================================================
BEGIN;
DO $t24$
DECLARE
  v_sha        text  := pg_temp.pcp_fixture_sha('t24');
  v_tok_r      text  := pg_temp.pcp_fixture_token('t24-res');
  v_hash_r     bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_run1       text  := pg_temp.pcp_fixture_run_id('t24-1');
  v_run2       text  := pg_temp.pcp_fixture_run_id('t24-2');
  v_tok_p      text  := pg_temp.pcp_fixture_token('t24-proc');
  v_holder     text  := 'holder-t24';
  v_ttl        interval := interval '10 minutes';
  v_prep       jsonb;
  v_prep2      jsonb;
  v_cb         jsonb;
  v_fin        jsonb;
  v_ing_id     uuid;
  v_att_id     uuid;
  v_batch_id   uuid;
  r_ing        public.pcp_ingestions%ROWTYPE;
  v_count      integer;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 8192::bigint, 1, current_date, clock_timestamp(), v_run1, v_hash_r
         ) INTO v_prep;
  v_ing_id := (v_prep->>'ingestion_id')::uuid;
  v_att_id := (v_prep->>'attempt_id')::uuid;

  SELECT public.pcp_commit_begin(
           v_att_id, v_tok_r, (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, v_ttl
         ) INTO v_cb;

  v_batch_id := public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, (v_cb->>'lease_version')::int,
    v_holder, 'connect@v1', 'file-t24.xlsx', v_sha, 1);

  SELECT public.pcp_finalize(
           v_att_id, v_tok_p, (v_cb->>'lease_version')::int, v_holder,
           'succeeded', pg_temp.pcp_counters_ok_one(), NULL, NULL, NULL
         ) INTO v_fin;

  SELECT public.pcp_prepare(
           v_sha, 8192::bigint, 1, current_date, clock_timestamp(), v_run2,
           public.pcp_hash_token('reservation:v1', pg_temp.pcp_fixture_token('t24-dup'))
         ) INTO v_prep2;

  IF (v_prep2->>'resolution') IS DISTINCT FROM 'duplicate' THEN
    RAISE EXCEPTION 'T24: resolution esperada=duplicate recebida=%', v_prep2->>'resolution';
  END IF;
  IF (v_prep2->>'ingestion_id')::uuid IS DISTINCT FROM v_ing_id THEN
    RAISE EXCEPTION 'T24: ingestion_id divergiu no duplicate';
  END IF;

  SELECT * INTO r_ing FROM public.pcp_ingestions WHERE id = v_ing_id;
  IF r_ing.succeeded_attempt_id IS DISTINCT FROM v_att_id THEN
    RAISE EXCEPTION 'T24: succeeded_attempt_id divergente';
  END IF;
  IF r_ing.succeeded_at IS NULL THEN
    RAISE EXCEPTION 'T24: succeeded_at nulo';
  END IF;

  SELECT count(*) INTO v_count
    FROM public.pcp_ingestion_attempts WHERE ingestion_id = v_ing_id;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'T24: duplicate não deve criar nova tentativa (n=%)', v_count;
  END IF;
END
$t24$;
ROLLBACK;

-- =====================================================================
-- T25: pcp_prepare — previous_attempt_blocks_new (dois caminhos)
-- =====================================================================
-- A) mesmo github_run_id sobre attempt já uploaded.
-- B) novo github_run_id enquanto current_attempt permanece bloqueante
--    (uploaded/processing).
-- Ambos: P0001 / previous_attempt_blocks_new / DETAIL NULL.
-- =====================================================================
BEGIN;
DO $t25a$
DECLARE
  v_sha      text  := pg_temp.pcp_fixture_sha('t25a');
  v_tok_r    text  := pg_temp.pcp_fixture_token('t25a-res');
  v_hash_r   bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_run      text  := pg_temp.pcp_fixture_run_id('t25a');
  v_tok_p    text  := pg_temp.pcp_fixture_token('t25a-proc');
  v_prep     jsonb;
  v_cb       jsonb;
  v_sha_lit  text;
  v_hash_lit text;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 3000::bigint, 2, current_date, clock_timestamp(), v_run, v_hash_r
         ) INTO v_prep;
  SELECT public.pcp_commit_begin(
           (v_prep->>'attempt_id')::uuid, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, 'holder-t25a', interval '5 minutes'
         ) INTO v_cb;

  v_sha_lit  := quote_literal(v_sha);
  v_hash_lit := 'decode(''' || encode(v_hash_r, 'hex') || ''', ''hex'')';
  PERFORM pg_temp.assert_raises_exact(
    'SELECT public.pcp_prepare(' || v_sha_lit || ', 3000::bigint, 2, '
      || quote_literal(current_date::text) || '::date, '
      || quote_literal(clock_timestamp()::text) || '::timestamptz, '
      || quote_literal(v_run) || ', ' || v_hash_lit || ')',
    'P0001', 'previous_attempt_blocks_new', NULL,
    'T25A-same_github_run_id'
  );
END
$t25a$;

DO $t25b$
DECLARE
  v_sha      text  := pg_temp.pcp_fixture_sha('t25b');
  v_tok_r    text  := pg_temp.pcp_fixture_token('t25b-res');
  v_hash_r   bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_run      text  := pg_temp.pcp_fixture_run_id('t25b');
  v_tok_p    text  := pg_temp.pcp_fixture_token('t25b-proc');
  v_run2     text  := pg_temp.pcp_fixture_run_id('t25b-2');
  v_hash2    bytea := public.pcp_hash_token('reservation:v1', pg_temp.pcp_fixture_token('t25b-2'));
  v_prep     jsonb;
  v_cb       jsonb;
  v_hash_lit text;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 3000::bigint, 2, current_date, clock_timestamp(), v_run, v_hash_r
         ) INTO v_prep;
  SELECT public.pcp_commit_begin(
           (v_prep->>'attempt_id')::uuid, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, 'holder-t25b', interval '5 minutes'
         ) INTO v_cb;

  v_hash_lit := 'decode(''' || encode(v_hash2, 'hex') || ''', ''hex'')';
  PERFORM pg_temp.assert_raises_exact(
    'SELECT public.pcp_prepare(' || quote_literal(v_sha) || ', 3000::bigint, 2, '
      || quote_literal(current_date::text) || '::date, '
      || quote_literal(clock_timestamp()::text) || '::timestamptz, '
      || quote_literal(v_run2) || ', ' || v_hash_lit || ')',
    'P0001', 'previous_attempt_blocks_new', NULL,
    'T25B-new_github_run_id'
  );
END
$t25b$;
ROLLBACK;

-- =====================================================================
-- T26: pcp_prepare — janelas temporais reais (15 min / 2 h)
-- =====================================================================
-- Sub-turno C.1.c: usa transaction_timestamp()/now() como referência
-- normativa (mesma âncora da migration). Validações:
--   commit_deadline ≈ transaction_timestamp() + 15 minutos;
--   token_may_remain_valid_until ≈ transaction_timestamp() + 2 horas;
--   last_upload_token_issued_at ≈ transaction_timestamp();
--   commit_deadline < token_may_remain_valid_until.
-- Não exige que last_upload_token_issued_at caia entre dois
-- clock_timestamp() capturados após o BEGIN.
-- =====================================================================
BEGIN;
DO $t26$
DECLARE
  v_sha   text  := pg_temp.pcp_fixture_sha('t26');
  v_tok   text  := pg_temp.pcp_fixture_token('t26');
  v_hash  bytea := public.pcp_hash_token('reservation:v1', v_tok);
  v_run   text  := pg_temp.pcp_fixture_run_id('t26');
  v_prep  jsonb;
  r_att   public.pcp_ingestion_attempts%ROWTYPE;
  v_tol   interval := interval '5 seconds';
  v_txn   timestamptz := transaction_timestamp();
  v_commit    timestamptz;
  v_may_until timestamptz;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 1024::bigint, 1, current_date, clock_timestamp(), v_run, v_hash
         ) INTO v_prep;

  v_commit    := (v_prep->>'commit_deadline')::timestamptz;
  v_may_until := (v_prep->>'token_may_remain_valid_until')::timestamptz;

  IF NOT pg_temp.pcp_within(v_commit, v_txn + interval '15 minutes', v_tol) THEN
    RAISE EXCEPTION 'T26: commit_deadline=% fora de tx+15min (tx=%)', v_commit, v_txn;
  END IF;
  IF NOT pg_temp.pcp_within(v_may_until, v_txn + interval '2 hours', v_tol) THEN
    RAISE EXCEPTION 'T26: token_may_remain_valid_until=% fora de tx+2h (tx=%)', v_may_until, v_txn;
  END IF;
  IF v_commit >= v_may_until THEN
    RAISE EXCEPTION 'T26: commit_deadline (%) deve ser < token_may_remain_valid_until (%)',
      v_commit, v_may_until;
  END IF;

  SELECT * INTO r_att FROM public.pcp_ingestion_attempts
   WHERE id = (v_prep->>'attempt_id')::uuid;
  IF NOT pg_temp.pcp_within(r_att.last_upload_token_issued_at, v_txn, v_tol) THEN
    RAISE EXCEPTION 'T26: last_upload_token_issued_at=% fora de tx (tx=%)',
      r_att.last_upload_token_issued_at, v_txn;
  END IF;
END
$t26$;
ROLLBACK;

-- =====================================================================
-- T27: pcp_prepare NÃO cria import_batch
-- =====================================================================
-- Após pcp_prepare: state=reserved, attempt.import_batch_id IS NULL e
-- count(*) em import_batches por pcp_attempt_id = 0. Nenhuma linha
-- sistêmica criada. Contagem restrita ao attempt_id da fixture.
-- =====================================================================
BEGIN;
DO $t27$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t27');
  v_tok    text  := pg_temp.pcp_fixture_token('t27');
  v_hash   bytea := public.pcp_hash_token('reservation:v1', v_tok);
  v_run    text  := pg_temp.pcp_fixture_run_id('t27');
  v_prep   jsonb;
  v_att_id uuid;
  r_att    public.pcp_ingestion_attempts%ROWTYPE;
  v_cnt    integer;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 4096::bigint, 5, current_date, clock_timestamp(), v_run, v_hash
         ) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;

  SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  IF r_att.state IS DISTINCT FROM 'reserved'::public.pcp_attempt_state THEN
    RAISE EXCEPTION 'T27: state=% esperado=reserved', r_att.state;
  END IF;
  IF r_att.import_batch_id IS NOT NULL THEN
    RAISE EXCEPTION 'T27: attempt.import_batch_id deveria ser NULL';
  END IF;

  SELECT count(*) INTO v_cnt
    FROM public.import_batches
   WHERE pcp_attempt_id = v_att_id;
  IF v_cnt <> 0 THEN
    RAISE EXCEPTION 'T27: import_batches criados prematuramente (n=%)', v_cnt;
  END IF;
END
$t27$;
ROLLBACK;
-- T28: FIXTURE HUMANA NORMATIVA — baseline C.1.a.4 / preflight A.4.1

-- Sequência normativa executável (transação externa única, sem SAVEPOINT).
-- =====================================================================
BEGIN;
RESET ROLE;
SET LOCAL search_path = public, pg_catalog;

-- (a) Fail-fast de identidade do harness: exige postgres.
DO $t28_ident$
BEGIN
  IF current_user  IS DISTINCT FROM 'postgres'
     OR session_user IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION
      'fixture_setup_failed: T28 requires postgres harness, current_user=%, session_user=%',
      current_user, session_user;
  END IF;
END
$t28_ident$;

-- (b) Exatamente uma linha ativa em data_sources com code='connect'.
DO $t28_src$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n
    FROM public.data_sources
   WHERE code = 'connect' AND active = true;
  IF n <> 1 THEN
    RAISE EXCEPTION
      'fixture_setup_failed: expected exactly 1 active data_sources.code=connect, got %', n;
  END IF;
END
$t28_src$;

-- (c) Guardrail estrutural: as três colunas F1 existem em import_batches.
DO $t28_cols$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n
    FROM information_schema.columns
   WHERE table_schema = 'public'
     AND table_name   = 'import_batches'
     AND column_name IN ('actor_kind','origin','pcp_attempt_id');
  IF n <> 3 THEN
    RAISE EXCEPTION
      'fixture_setup_failed: T28 é pós-migration; esperava as 3 colunas F1 (actor_kind, origin, pcp_attempt_id) em public.import_batches, encontrou %', n;
  END IF;
END
$t28_cols$;

-- (d) Cria auth.users sintético (e-mail derivado do próprio UUID).
--     Trigger on_auth_user_created insere user_profiles automaticamente.
DO $t28_mkusr$
DECLARE
  v_uid   uuid := gen_random_uuid();
  v_email text := format('pcp-manual-t28-%s@example.invalid',
                         replace(v_uid::text, '-', ''));
BEGIN
  INSERT INTO auth.users (id, email, is_sso_user, is_anonymous,
                          aud, role, raw_app_meta_data,
                          raw_user_meta_data)
  VALUES (v_uid,
          v_email,
          false, false, 'authenticated', 'authenticated',
          '{}'::jsonb,
          jsonb_build_object('full_name','PCP T28 Fixture'));
  PERFORM set_config('pcp.t28.uid', v_uid::text, true);
END
$t28_mkusr$;

-- (e) Fail-fast: exatamente 1 user_profiles; guarda profile_id via FOUND.
DO $t28_chkprof$
DECLARE
  n     int;
  v_uid uuid := current_setting('pcp.t28.uid')::uuid;
  v_pid uuid;
BEGIN
  SELECT count(*) INTO n
    FROM public.user_profiles
   WHERE auth_user_id = v_uid;
  IF n <> 1 THEN
    RAISE EXCEPTION
      'fixture_setup_failed: expected exactly 1 user_profiles row for %, got %',
      v_uid, n;
  END IF;
  SELECT id INTO v_pid
    FROM public.user_profiles
   WHERE auth_user_id = v_uid;
  IF NOT FOUND OR v_pid IS NULL THEN
    RAISE EXCEPTION
      'fixture_setup_failed: profile_id ausente para v_uid=%', v_uid;
  END IF;
  PERFORM set_config('pcp.t28.profile_id', v_pid::text, true);
END
$t28_chkprof$;

-- (f) Configura request.jwt.claim.sub ANTES do UPDATE (autoria coerente).
SELECT set_config('request.jwt.claim.sub',
                  current_setting('pcp.t28.uid'), true);

-- (g) UPDATE como postgres: promove perfil para gerencia/active.
UPDATE public.user_profiles
   SET role   = 'gerencia',
       status = 'active'
 WHERE auth_user_id = current_setting('pcp.t28.uid')::uuid;

-- (h) Validação: auth.uid()=v_uid; dois eventos separados em
--     public.user_audit_log (coluna action): profile_role_changed
--     e profile_status_changed; ator, ator-profile e alvo iguais.
DO $t28_audit$
DECLARE
  v_uid uuid := current_setting('pcp.t28.uid')::uuid;
  v_pid uuid := current_setting('pcp.t28.profile_id')::uuid;
BEGIN
  IF (SELECT auth.uid()) IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'fixture_setup_failed: auth.uid() != v_uid';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_audit_log
     WHERE action                 = 'profile_role_changed'
       AND actor_user_id          = v_uid
       AND actor_profile_id       = v_pid
       AND target_user_profile_id = v_pid)
  THEN
    RAISE EXCEPTION
      'fixture_setup_failed: missing audit row profile_role_changed for v_uid=%, profile=%',
      v_uid, v_pid;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.user_audit_log
     WHERE action                 = 'profile_status_changed'
       AND actor_user_id          = v_uid
       AND actor_profile_id       = v_pid
       AND target_user_profile_id = v_pid)
  THEN
    RAISE EXCEPTION
      'fixture_setup_failed: missing audit row profile_status_changed for v_uid=%, profile=%',
      v_uid, v_pid;
  END IF;
END
$t28_audit$;

-- (i) Troca para authenticated e reconfirma auth.uid() sob authenticated.
SET LOCAL ROLE authenticated;
DO $t28_auth$
DECLARE v_uid uuid := current_setting('pcp.t28.uid')::uuid;
BEGIN
  IF (SELECT auth.uid()) IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION
      'fixture_setup_failed: auth.uid() diverged under authenticated';
  END IF;
END
$t28_auth$;

-- (j) Batches humanos A/B via RPCs legadas (assinaturas exatas).
--     Sem SAVEPOINT. Ambos permanecem até o ROLLBACK final.
--     Batch A: fechamento success. Batch B: fechamento error (3 args).
--     hex64 sintético é gerado inline via repeat (SEM pg_temp.hex64).
DO $t28_rpc$
DECLARE v_batch_a uuid; v_batch_b uuid;
BEGIN
  v_batch_a := public.fn_open_import_batch(
    'connect', 'r3.1', 'fixture-t28-a.xlsx',
    repeat('a', 64), 0);
  PERFORM set_config('pcp.t28.batch_a', v_batch_a::text, true);
  PERFORM public.fn_close_import_batch_success(
    v_batch_a, '{"imported":0,"totalRows":0}'::jsonb);

  v_batch_b := public.fn_open_import_batch(
    'connect', 'r3.1', 'fixture-t28-b.xlsx',
    repeat('b', 64), 0);
  PERFORM set_config('pcp.t28.batch_b', v_batch_b::text, true);
  PERFORM public.fn_close_import_batch_error(
    v_batch_b, 'erro-fixture', '{"imported":0}'::jsonb);
END
$t28_rpc$;

-- (k) Resolve qualquer CONSTRAINT TRIGGER DEFERRABLE pendente.
SET CONSTRAINTS ALL IMMEDIATE;

-- (l) Asserções finais fail-fast (ainda como authenticated). Cada batch:
--     count(*)=1; SELECT ... INTO; FOUND; comparações IS DISTINCT FROM.
DO $t28_final$
DECLARE
  v_uid          uuid := current_setting('pcp.t28.uid')::uuid;
  v_ba           uuid := current_setting('pcp.t28.batch_a')::uuid;
  v_bb           uuid := current_setting('pcp.t28.batch_b')::uuid;
  v_status       text;
  v_imported_by  uuid;
  v_actor_kind   text;
  v_origin       text;
  v_attempt_id   uuid;
  v_error        text;
  v_count        int;
BEGIN
  -- BATCH A
  SELECT count(*) INTO v_count
    FROM public.import_batches WHERE id = v_ba;
  IF v_count <> 1 THEN
    RAISE EXCEPTION
      't28_assert_failed: batch A count=% (expected 1)', v_count;
  END IF;

  SELECT status, imported_by, actor_kind, origin, pcp_attempt_id
    INTO v_status, v_imported_by, v_actor_kind, v_origin, v_attempt_id
    FROM public.import_batches
   WHERE id = v_ba;
  IF NOT FOUND THEN
    RAISE EXCEPTION 't28_assert_failed: batch A not found';
  END IF;
  IF v_status       IS DISTINCT FROM 'success'
     OR v_imported_by IS DISTINCT FROM v_uid
     OR v_actor_kind  IS DISTINCT FROM 'user'
     OR v_origin      IS NOT NULL
     OR v_attempt_id  IS NOT NULL
  THEN
    RAISE EXCEPTION
      't28_assert_failed: batch A wrong state (status=%, imported_by=%, actor_kind=%, origin=%, attempt=%)',
      v_status, v_imported_by, v_actor_kind, v_origin, v_attempt_id;
  END IF;

  -- BATCH B
  SELECT count(*) INTO v_count
    FROM public.import_batches WHERE id = v_bb;
  IF v_count <> 1 THEN
    RAISE EXCEPTION
      't28_assert_failed: batch B count=% (expected 1)', v_count;
  END IF;

  SELECT status, imported_by, actor_kind, origin, pcp_attempt_id,
         error_message
    INTO v_status, v_imported_by, v_actor_kind, v_origin,
         v_attempt_id, v_error
    FROM public.import_batches
   WHERE id = v_bb;
  IF NOT FOUND THEN
    RAISE EXCEPTION 't28_assert_failed: batch B not found';
  END IF;
  IF v_status       IS DISTINCT FROM 'error'
     OR v_imported_by IS DISTINCT FROM v_uid
     OR v_actor_kind  IS DISTINCT FROM 'user'
     OR v_origin      IS NOT NULL
     OR v_attempt_id  IS NOT NULL
     OR v_error       IS DISTINCT FROM 'erro-fixture'
  THEN
    RAISE EXCEPTION
      't28_assert_failed: batch B wrong state (status=%, imported_by=%, actor_kind=%, origin=%, attempt=%, error=%)',
      v_status, v_imported_by, v_actor_kind, v_origin, v_attempt_id, v_error;
  END IF;
END
$t28_final$;

RESET ROLE;
ROLLBACK;   -- único; descarta auth.users, user_profiles, audit rows, os dois import_batches e o GUC local.

-- =====================================================================
-- T30: pcp_commit_begin — transição reserved → uploaded
-- =====================================================================
-- Fluxo feliz: após prepare, commit_begin retorna mode='commit',
-- lease_version=1, lease_expires_at ≈ now()+ttl. Estado físico da
-- attempt vai para 'uploaded' com processing_lease_* preenchidos e
-- object_created_at definido.
-- =====================================================================
BEGIN;
DO $t30$
DECLARE
  v_sha       text  := pg_temp.pcp_fixture_sha('t30');
  v_tok_r     text  := pg_temp.pcp_fixture_token('t30-res');
  v_hash_r    bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p     text  := pg_temp.pcp_fixture_token('t30-proc');
  v_run       text  := pg_temp.pcp_fixture_run_id('t30');
  v_holder    text  := 'holder-t30';
  v_ttl       interval := interval '20 minutes';
  v_prep      jsonb;
  v_cb        jsonb;
  v_att_id    uuid;
  r_att       public.pcp_ingestion_attempts%ROWTYPE;
  v_txn       timestamptz := transaction_timestamp();
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 1024::bigint, 1, current_date, clock_timestamp(), v_run, v_hash_r
         ) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;

  SELECT public.pcp_commit_begin(
           v_att_id, v_tok_r, (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, v_ttl
         ) INTO v_cb;

  IF (v_cb->>'mode') IS DISTINCT FROM 'commit' THEN
    RAISE EXCEPTION 'T30: mode esperado=commit recebido=%', v_cb->>'mode';
  END IF;
  IF (v_cb->>'attempt_id')::uuid IS DISTINCT FROM v_att_id THEN
    RAISE EXCEPTION 'T30: attempt_id divergente no retorno';
  END IF;
  IF (v_cb->>'lease_version')::int IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'T30: lease_version esperado=1 recebido=%', v_cb->>'lease_version';
  END IF;
  IF (v_cb->>'lease_expires_at')::timestamptz IS DISTINCT FROM (v_txn + v_ttl) THEN
    RAISE EXCEPTION 'T30: lease_expires_at fora do esperado (tx+ttl)';
  END IF;

  SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  IF r_att.state IS DISTINCT FROM 'uploaded'::public.pcp_attempt_state THEN
    RAISE EXCEPTION 'T30: state=% esperado=uploaded', r_att.state;
  END IF;
  IF r_att.processing_lease_token_hash IS NULL
     OR r_att.processing_lease_version IS DISTINCT FROM 1
     OR r_att.processing_lease_holder  IS DISTINCT FROM v_holder
     OR r_att.processing_lease_expires_at IS DISTINCT FROM (v_txn + v_ttl)
     OR r_att.processing_lease_ttl_snapshot IS DISTINCT FROM v_ttl THEN
    RAISE EXCEPTION 'T30: campos processing_lease_* divergentes';
  END IF;
  IF r_att.object_created_at IS NULL THEN
    RAISE EXCEPTION 'T30: object_created_at não foi definido';
  END IF;
END
$t30$;
ROLLBACK;

-- =====================================================================
-- T31: pcp_commit_begin — reservation_token_invalid vs reservation_token_superseded
-- =====================================================================
-- Token válido mas versão desatualizada → reservation_token_superseded.
-- Versão correta mas token cru errado → reservation_token_invalid.
-- Ambos sem DETAIL.
-- =====================================================================
BEGIN;
DO $t31$
DECLARE
  v_sha     text  := pg_temp.pcp_fixture_sha('t31');
  v_tok_r   text  := pg_temp.pcp_fixture_token('t31-res');
  v_hash_r  bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_bad text  := pg_temp.pcp_fixture_token('t31-bad');
  v_tok_p   text  := pg_temp.pcp_fixture_token('t31-proc');
  v_run     text  := pg_temp.pcp_fixture_run_id('t31');
  v_prep    jsonb;
  v_att_id  uuid;
  v_ver     integer;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 1024::bigint, 1, current_date, clock_timestamp(), v_run, v_hash_r
         ) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  v_ver    := (v_prep->>'reservation_token_version')::int;

  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, %s, %L, %L, %L::interval)',
           v_att_id, v_tok_r, (v_ver + 5)::text, v_tok_p, 'holder-t31',
           interval '5 minutes'),
    'P0001', 'reservation_token_superseded', NULL,
    'T31-version_ahead'
  );

  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, %s, %L, %L, %L::interval)',
           v_att_id, v_tok_bad, v_ver::text, v_tok_p, 'holder-t31',
           interval '5 minutes'),
    'P0001', 'reservation_token_invalid', NULL,
    'T31-bad_token'
  );
END
$t31$;
ROLLBACK;

-- =====================================================================
-- T32: pcp_commit_begin — reservation_expired via commit_deadline retroativo
-- =====================================================================
-- Adultera commit_deadline para o passado dentro da tx (não expõe API
-- alternativa) e prova reservation_expired.
-- =====================================================================
BEGIN;
DO $t32$
DECLARE
  v_sha     text  := pg_temp.pcp_fixture_sha('t32');
  v_tok_r   text  := pg_temp.pcp_fixture_token('t32-res');
  v_hash_r  bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p   text  := pg_temp.pcp_fixture_token('t32-proc');
  v_run     text  := pg_temp.pcp_fixture_run_id('t32');
  v_prep    jsonb;
  v_att_id  uuid;
  v_ver     integer;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 1024::bigint, 1, current_date, clock_timestamp(), v_run, v_hash_r
         ) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  v_ver    := (v_prep->>'reservation_token_version')::int;

  UPDATE public.pcp_ingestion_attempts
     SET commit_deadline = timestamptz '2000-01-01 00:00:00+00'
   WHERE id = v_att_id;

  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, %s, %L, %L, %L::interval)',
           v_att_id, v_tok_r, v_ver::text, v_tok_p, 'holder-t32',
           interval '5 minutes'),
    'P0001', 'reservation_expired', NULL,
    'T32-past_deadline'
  );
END
$t32$;
ROLLBACK;

-- =====================================================================
-- T33: pcp_commit_begin — replay idempotente e conflitos com DETAIL
-- =====================================================================
-- Chamado duas vezes com mesmos argumentos retorna mode='replay' com o
-- mesmo lease_version. Variações posteriores produzem idempotent_conflict
-- com DETAIL específico (lease_token, holder_mismatch, lease_ttl_mismatch).
-- =====================================================================
BEGIN;
DO $t33$
DECLARE
  v_sha     text  := pg_temp.pcp_fixture_sha('t33');
  v_tok_r   text  := pg_temp.pcp_fixture_token('t33-res');
  v_hash_r  bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p   text  := pg_temp.pcp_fixture_token('t33-proc');
  v_tok_p2  text  := pg_temp.pcp_fixture_token('t33-proc-bad');
  v_run     text  := pg_temp.pcp_fixture_run_id('t33');
  v_holder  text  := 'holder-t33';
  v_ttl     interval := interval '10 minutes';
  v_prep    jsonb;
  v_cb1     jsonb;
  v_cb2     jsonb;
  v_att_id  uuid;
  v_ver     integer;
BEGIN
  SELECT public.pcp_prepare(
           v_sha, 1024::bigint, 1, current_date, clock_timestamp(), v_run, v_hash_r
         ) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  v_ver    := (v_prep->>'reservation_token_version')::int;

  SELECT public.pcp_commit_begin(v_att_id, v_tok_r, v_ver, v_tok_p, v_holder, v_ttl)
    INTO v_cb1;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r, v_ver, v_tok_p, v_holder, v_ttl)
    INTO v_cb2;

  IF (v_cb2->>'mode') IS DISTINCT FROM 'replay' THEN
    RAISE EXCEPTION 'T33: segunda chamada deveria retornar mode=replay';
  END IF;
  IF (v_cb2->>'lease_version') IS DISTINCT FROM (v_cb1->>'lease_version') THEN
    RAISE EXCEPTION 'T33: lease_version alterou no replay';
  END IF;

  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, %s, %L, %L, %L::interval)',
           v_att_id, v_tok_r, v_ver::text, v_tok_p2, v_holder, v_ttl),
    'P0001', 'idempotent_conflict', 'lease_token',
    'T33-lease_token_conflict'
  );
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, %s, %L, %L, %L::interval)',
           v_att_id, v_tok_r, v_ver::text, v_tok_p, 'other-holder', v_ttl),
    'P0001', 'idempotent_conflict', 'holder_mismatch',
    'T33-holder_conflict'
  );
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, %s, %L, %L, %L::interval)',
           v_att_id, v_tok_r, v_ver::text, v_tok_p, v_holder, interval '99 minutes'),
    'P0001', 'idempotent_conflict', 'lease_ttl_mismatch',
    'T33-ttl_conflict'
  );
END
$t33$;
ROLLBACK;

-- =====================================================================
-- T34: pcp_commit_begin — attempt_not_found para uuid inexistente
-- =====================================================================
BEGIN;
DO $t34$
DECLARE
  v_ghost uuid := gen_random_uuid();
BEGIN
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, 1, %L, %L, %L::interval)',
           v_ghost, pg_temp.pcp_fixture_token('t34-res'),
           pg_temp.pcp_fixture_token('t34-proc'), 'holder-t34',
           interval '5 minutes'),
    'P0001', 'attempt_not_found', NULL,
    'T34-attempt_missing'
  );
END
$t34$;
ROLLBACK;

-- =====================================================================
-- T35: pcp_commit_begin — commit_begin_arg_invalid (6 casos)
-- =====================================================================
-- Sub-turno C.1.c: cobre TODOS os args validados na guarda inicial
-- (attempt_id NULL, reservation_token vazio, versão < 1, holder vazio,
-- ttl <= 0, _new_processing_lease_token vazio). attempt_not_found é
-- validado separadamente em T34.
-- =====================================================================
BEGIN;
DO $t35$
DECLARE
  v_any_att uuid := gen_random_uuid();
BEGIN
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(NULL::uuid, %L, 1, %L, %L, %L::interval)',
           'tok', 'proc', 'holder', interval '5 minutes'),
    'P0001', 'commit_begin_arg_invalid', NULL,
    'T35-attempt_null'
  );
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, 1, %L, %L, %L::interval)',
           v_any_att, '   ', 'proc', 'holder', interval '5 minutes'),
    'P0001', 'commit_begin_arg_invalid', NULL,
    'T35-reservation_token_empty'
  );
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, 0, %L, %L, %L::interval)',
           v_any_att, 'tok', 'proc', 'holder', interval '5 minutes'),
    'P0001', 'commit_begin_arg_invalid', NULL,
    'T35-version_zero'
  );
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, 1, %L, %L, %L::interval)',
           v_any_att, 'tok', 'proc', '   ', interval '5 minutes'),
    'P0001', 'commit_begin_arg_invalid', NULL,
    'T35-holder_empty'
  );
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, 1, %L, %L, %L::interval)',
           v_any_att, 'tok', 'proc', 'holder', interval '0'),
    'P0001', 'commit_begin_arg_invalid', NULL,
    'T35-ttl_zero'
  );
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_commit_begin(%L::uuid, %L, 1, %L, %L, %L::interval)',
           v_any_att, 'tok', '   ', 'holder', interval '5 minutes'),
    'P0001', 'commit_begin_arg_invalid', NULL,
    'T35-new_processing_lease_token_empty'
  );
END
$t35$;
ROLLBACK;

-- =====================================================================
-- T36: pcp_lease_renew — sucesso preserva versão e estende expiração
-- =====================================================================
BEGIN;
DO $t36$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t36');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t36-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t36-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t36');
  v_holder text  := 'holder-t36';
  v_ttl    interval := interval '30 minutes';
  v_prep   jsonb;
  v_cb     jsonb;
  v_ren    jsonb;
  v_att_id uuid;
  r_att    public.pcp_ingestion_attempts%ROWTYPE;
  v_prev_exp timestamptz;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, v_ttl) INTO v_cb;
  v_prev_exp := (v_cb->>'lease_expires_at')::timestamptz;

  SELECT public.pcp_lease_renew(v_att_id, v_tok_p,
           (v_cb->>'lease_version')::int, v_holder, interval '10 minutes')
    INTO v_ren;

  IF (v_ren->>'mode') IS DISTINCT FROM 'renew' THEN
    RAISE EXCEPTION 'T36: mode=% esperado=renew', v_ren->>'mode';
  END IF;
  IF (v_ren->>'lease_version') IS DISTINCT FROM (v_cb->>'lease_version') THEN
    RAISE EXCEPTION 'T36: renew alterou lease_version';
  END IF;
  IF (v_ren->>'lease_expires_at')::timestamptz <= v_prev_exp THEN
    RAISE EXCEPTION 'T36: renew não estendeu expires_at';
  END IF;

  SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  IF r_att.processing_lease_expires_at IS DISTINCT FROM
     (v_ren->>'lease_expires_at')::timestamptz THEN
    RAISE EXCEPTION 'T36: expires_at físico não bate com retorno';
  END IF;
END
$t36$;
ROLLBACK;

-- =====================================================================
-- T37: pcp_lease_renew — nunca encurta o prazo (base = max(atual, now))
-- =====================================================================
-- Adultera a expiração para valor FUTURO grande e chama renew com TTL
-- pequeno; o novo prazo deve permanecer >= adulterado + TTL.
-- =====================================================================
BEGIN;
DO $t37$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t37');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t37-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t37-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t37');
  v_holder text  := 'holder-t37';
  v_prep   jsonb;
  v_cb     jsonb;
  v_ren    jsonb;
  v_att_id uuid;
  v_far    timestamptz := now() + interval '10 hours';
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '5 minutes') INTO v_cb;

  UPDATE public.pcp_ingestion_attempts
     SET processing_lease_expires_at = v_far
   WHERE id = v_att_id;

  SELECT public.pcp_lease_renew(v_att_id, v_tok_p,
           (v_cb->>'lease_version')::int, v_holder, interval '1 minute')
    INTO v_ren;

  IF (v_ren->>'lease_expires_at')::timestamptz < (v_far + interval '1 minute') THEN
    RAISE EXCEPTION 'T37: renew reduziu o prazo (recebido=% esperado>=%)',
      v_ren->>'lease_expires_at', v_far + interval '1 minute';
  END IF;
END
$t37$;
ROLLBACK;

-- =====================================================================
-- T38: pcp_lease_renew — erros específicos (cobertura completa)
-- =====================================================================
-- Cobre em cenários reais, com pg_temp.assert_raises_exact:
--   * lease_renew_arg_invalid;
--   * attempt_not_found;
--   * invalid_state (attempt reserved, argumentos formalmente válidos);
--   * lease_expired (lease válido com processing_lease_expires_at
--     adulterado para o passado);
--   * lease_superseded (version divergente);
--   * lease_invalid via token divergente;
--   * lease_invalid via holder divergente.
-- =====================================================================
BEGIN;
DO $t38$
DECLARE
  v_sha       text  := pg_temp.pcp_fixture_sha('t38');
  v_tok_r     text  := pg_temp.pcp_fixture_token('t38-res');
  v_hash_r    bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p     text  := pg_temp.pcp_fixture_token('t38-proc');
  v_tok_bad   text  := pg_temp.pcp_fixture_token('t38-bad');
  v_run       text  := pg_temp.pcp_fixture_run_id('t38');
  v_holder    text  := 'holder-t38';
  -- Cenário 'reserved' (invalid_state): attempt separada, SEM commit.
  v_sha_r     text  := pg_temp.pcp_fixture_sha('t38-reserved');
  v_tok_rr    text  := pg_temp.pcp_fixture_token('t38-reserved-res');
  v_hash_rr   bytea := public.pcp_hash_token('reservation:v1', v_tok_rr);
  v_run_r     text  := pg_temp.pcp_fixture_run_id('t38-reserved');
  v_tok_pr    text  := pg_temp.pcp_fixture_token('t38-reserved-proc');
  v_prep      jsonb;
  v_cb        jsonb;
  v_prep_r    jsonb;
  v_att_id    uuid;
  v_att_res   uuid;
  v_ver       integer;
BEGIN
  -- Attempt principal (uploaded, lease vigente).
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '10 minutes') INTO v_cb;
  v_ver := (v_cb->>'lease_version')::int;

  -- Attempt paralela em 'reserved' (sem commit) para invalid_state.
  SELECT public.pcp_prepare(v_sha_r, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run_r, v_hash_rr) INTO v_prep_r;
  v_att_res := (v_prep_r->>'attempt_id')::uuid;

  -- (1) arg_invalid: attempt NULL.
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_renew(NULL::uuid, %L, 1, %L, %L::interval)',
           v_tok_p, v_holder, interval '5 minutes'),
    'P0001', 'lease_renew_arg_invalid', NULL,
    'T38-arg_null_attempt'
  );
  -- (2) arg_invalid: holder vazio.
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_renew(%L::uuid, %L, 1, %L, %L::interval)',
           v_att_id, v_tok_p, '   ', interval '5 minutes'),
    'P0001', 'lease_renew_arg_invalid', NULL,
    'T38-arg_holder_empty'
  );

  -- (3) attempt_not_found: UUID inexistente com args formalmente válidos.
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_renew(%L::uuid, %L, 1, %L, %L::interval)',
           gen_random_uuid(), v_tok_p, v_holder, interval '5 minutes'),
    'P0001', 'attempt_not_found', NULL,
    'T38-attempt_not_found'
  );

  -- (4) invalid_state: attempt em 'reserved' com args formalmente válidos.
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_renew(%L::uuid, %L, 1, %L, %L::interval)',
           v_att_res, v_tok_pr, v_holder, interval '5 minutes'),
    'P0001', 'invalid_state', NULL,
    'T38-invalid_state_reserved'
  );

  -- (5) lease_expired: adultera expires_at para o passado no attempt principal.
  UPDATE public.pcp_ingestion_attempts
     SET processing_lease_expires_at = timestamptz '2000-01-01 00:00:00+00'
   WHERE id = v_att_id;
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_renew(%L::uuid, %L, %s, %L, %L::interval)',
           v_att_id, v_tok_p, v_ver::text, v_holder, interval '5 minutes'),
    'P0001', 'lease_expired', NULL,
    'T38-lease_expired'
  );
  -- Restaura para exercitar superseded/invalid a seguir.
  UPDATE public.pcp_ingestion_attempts
     SET processing_lease_expires_at = now() + interval '30 minutes'
   WHERE id = v_att_id;

  -- (6) lease_superseded: version divergente.
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_renew(%L::uuid, %L, %s, %L, %L::interval)',
           v_att_id, v_tok_p, (v_ver + 3)::text, v_holder, interval '5 minutes'),
    'P0001', 'lease_superseded', NULL,
    'T38-superseded'
  );

  -- (7) lease_invalid via token divergente.
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_renew(%L::uuid, %L, %s, %L, %L::interval)',
           v_att_id, v_tok_bad, v_ver::text, v_holder, interval '5 minutes'),
    'P0001', 'lease_invalid', NULL,
    'T38-invalid_token'
  );

  -- (8) lease_invalid via holder divergente.
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_renew(%L::uuid, %L, %s, %L, %L::interval)',
           v_att_id, v_tok_p, v_ver::text, 'holder-outro-t38', interval '5 minutes'),
    'P0001', 'lease_invalid', NULL,
    'T38-invalid_holder'
  );
END
$t38$;
ROLLBACK;

-- =====================================================================
-- T39: pcp_lease_takeover — sucesso após expiração do lease
-- =====================================================================
BEGIN;
DO $t39$
DECLARE
  v_sha     text  := pg_temp.pcp_fixture_sha('t39');
  v_tok_r   text  := pg_temp.pcp_fixture_token('t39-res');
  v_hash_r  bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p   text  := pg_temp.pcp_fixture_token('t39-proc');
  v_tok_new text  := pg_temp.pcp_fixture_token('t39-new');
  v_run     text  := pg_temp.pcp_fixture_run_id('t39');
  v_prep    jsonb;
  v_cb      jsonb;
  v_take    jsonb;
  v_att_id  uuid;
  r_att     public.pcp_ingestion_attempts%ROWTYPE;
  v_new_hash bytea := public.pcp_hash_token('processing-lease:v1', v_tok_new);
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, 'holder-t39-old', interval '5 minutes') INTO v_cb;

  UPDATE public.pcp_ingestion_attempts
     SET processing_lease_expires_at = timestamptz '2000-01-01 00:00:00+00'
   WHERE id = v_att_id;

  SELECT public.pcp_lease_takeover(
           v_att_id, v_tok_new, 'holder-t39-new', interval '20 minutes')
    INTO v_take;

  IF (v_take->>'mode') IS DISTINCT FROM 'takeover' THEN
    RAISE EXCEPTION 'T39: mode=% esperado=takeover', v_take->>'mode';
  END IF;
  IF (v_take->>'lease_version')::int IS DISTINCT FROM ((v_cb->>'lease_version')::int + 1) THEN
    RAISE EXCEPTION 'T39: lease_version não incrementou +1';
  END IF;

  SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  IF r_att.processing_lease_token_hash IS DISTINCT FROM v_new_hash THEN
    RAISE EXCEPTION 'T39: hash não foi substituído';
  END IF;
  IF r_att.processing_lease_holder IS DISTINCT FROM 'holder-t39-new' THEN
    RAISE EXCEPTION 'T39: holder não foi substituído';
  END IF;
  IF r_att.processing_lease_ttl_snapshot IS DISTINCT FROM interval '20 minutes' THEN
    RAISE EXCEPTION 'T39: ttl_snapshot não foi atualizado';
  END IF;

  -- A. Expiração retornada: chave presente, não nula e no futuro.
  IF (v_take->>'lease_expires_at') IS NULL THEN
    RAISE EXCEPTION 'T39: lease_expires_at ausente no retorno do takeover';
  END IF;
  IF (v_take->>'lease_expires_at')::timestamptz <= now() THEN
    RAISE EXCEPTION 'T39: lease_expires_at retornado (%) não é posterior a now()',
      v_take->>'lease_expires_at';
  END IF;

  -- B. Expiração física: valor gravado bate exatamente com o retornado.
  IF r_att.processing_lease_expires_at
       IS DISTINCT FROM (v_take->>'lease_expires_at')::timestamptz THEN
    RAISE EXCEPTION 'T39: processing_lease_expires_at físico (%) diverge do retornado (%)',
      r_att.processing_lease_expires_at, v_take->>'lease_expires_at';
  END IF;

  -- C. Estado preservado: takeover não muda o estado da attempt.
  IF r_att.state IS DISTINCT FROM 'uploaded'::public.pcp_attempt_state THEN
    RAISE EXCEPTION 'T39: state=% esperado=uploaded', r_att.state;
  END IF;
END
$t39$;
ROLLBACK;

-- =====================================================================
-- T40: pcp_lease_takeover — lease_not_expired e arg_invalid
-- =====================================================================
BEGIN;
DO $t40$
DECLARE
  v_sha     text  := pg_temp.pcp_fixture_sha('t40');
  v_tok_r   text  := pg_temp.pcp_fixture_token('t40-res');
  v_hash_r  bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p   text  := pg_temp.pcp_fixture_token('t40-proc');
  v_tok_new text  := pg_temp.pcp_fixture_token('t40-new');
  v_run     text  := pg_temp.pcp_fixture_run_id('t40');
  v_prep    jsonb;
  v_cb      jsonb;
  v_att_id  uuid;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, 'holder-t40', interval '60 minutes') INTO v_cb;

  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_takeover(%L::uuid, %L, %L, %L::interval)',
           v_att_id, v_tok_new, 'new-holder', interval '10 minutes'),
    'P0001', 'lease_not_expired', NULL,
    'T40-not_expired'
  );

  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_takeover(NULL::uuid, %L, %L, %L::interval)',
           v_tok_new, 'holder', interval '10 minutes'),
    'P0001', 'lease_takeover_arg_invalid', NULL,
    'T40-arg_null_attempt'
  );
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_takeover(%L::uuid, %L, %L, %L::interval)',
           v_att_id, '   ', 'holder', interval '10 minutes'),
    'P0001', 'lease_takeover_arg_invalid', NULL,
    'T40-arg_token_empty'
  );
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_takeover(%L::uuid, %L, %L, %L::interval)',
           v_att_id, v_tok_new, '   ', interval '10 minutes'),
    'P0001', 'lease_takeover_arg_invalid', NULL,
    'T40-arg_holder_empty'
  );
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_takeover(%L::uuid, %L, %L, %L::interval)',
           v_att_id, v_tok_new, 'holder', interval '0'),
    'P0001', 'lease_takeover_arg_invalid', NULL,
    'T40-arg_ttl_zero'
  );

  -- attempt_not_found: UUID inexistente com args formalmente válidos.
  PERFORM pg_temp.assert_raises_exact(
    format('SELECT public.pcp_lease_takeover(%L::uuid, %L, %L, %L::interval)',
           gen_random_uuid(), v_tok_new, 'holder', interval '10 minutes'),
    'P0001', 'attempt_not_found', NULL,
    'T40-attempt_not_found'
  );

  -- invalid_state: attempt em 'reserved' (sem commit) com args válidos.
  DECLARE
    v_sha_r  text  := pg_temp.pcp_fixture_sha('t40-reserved');
    v_tok_rr text  := pg_temp.pcp_fixture_token('t40-reserved-res');
    v_hash_rr bytea := public.pcp_hash_token('reservation:v1', v_tok_rr);
    v_run_r  text  := pg_temp.pcp_fixture_run_id('t40-reserved');
    v_prep_r jsonb;
    v_att_res uuid;
  BEGIN
    SELECT public.pcp_prepare(v_sha_r, 1024::bigint, 1, current_date,
             clock_timestamp(), v_run_r, v_hash_rr) INTO v_prep_r;
    v_att_res := (v_prep_r->>'attempt_id')::uuid;
    PERFORM pg_temp.assert_raises_exact(
      format('SELECT public.pcp_lease_takeover(%L::uuid, %L, %L, %L::interval)',
             v_att_res, v_tok_new, 'holder', interval '10 minutes'),
      'P0001', 'invalid_state', NULL,
      'T40-invalid_state_reserved'
    );
  END;

  -- Estado físico do attempt principal preservado (takeover não aconteceu).
  DECLARE
    r_att public.pcp_ingestion_attempts%ROWTYPE;
  BEGIN
    SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
    IF r_att.processing_lease_holder IS DISTINCT FROM 'holder-t40'
       OR r_att.processing_lease_version IS DISTINCT FROM (v_cb->>'lease_version')::int THEN
      RAISE EXCEPTION 'T40: estado físico do attempt principal foi alterado';
    END IF;
  END;
END
$t40$;
ROLLBACK;

-- =====================================================================
-- T41: pcp_open_import_batch_system — sucesso vincula batch a data_sources.connect
-- =====================================================================
-- Sub-turno C.1.c: usa exclusivamente a coluna canônica data_sources.active. Preserva
-- attempt_id/batch_id exatos entre dois blocos DO via GUC de transação
-- (set_config/current_setting com is_local=true). Após open, valida em
-- import_batches somente colunas físicas reais: data_source_id,
-- layout_version, file_name, file_hash, imported_by, status, total_rows,
-- actor_kind, origin, pcp_attempt_id. Colunas open_* são inspecionadas
-- exclusivamente em pcp_ingestion_attempts.
-- =====================================================================
BEGIN;
DO $t41a$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t41');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t41-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t41-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t41');
  v_holder text  := 'holder-t41';
  v_prep   jsonb;
  v_cb     jsonb;
  v_att_id uuid;
  v_batch_id uuid;
  v_source_id_expected uuid;
BEGIN
  SELECT id INTO v_source_id_expected FROM public.data_sources
   WHERE code = 'connect' AND active = true;
  IF v_source_id_expected IS NULL THEN
    RAISE EXCEPTION 'T41: data_sources.connect ativo é pré-requisito';
  END IF;

  SELECT public.pcp_prepare(v_sha, 4096::bigint, 3, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '20 minutes') INTO v_cb;

  v_batch_id := public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, (v_cb->>'lease_version')::int, v_holder,
    'connect@v1', 'file-t41.xlsx', v_sha, 3);

  PERFORM set_config('pcp.t41.aid', v_att_id::text, true);
  PERFORM set_config('pcp.t41.bid', v_batch_id::text, true);
  PERFORM set_config('pcp.t41.sid', v_source_id_expected::text, true);
END
$t41a$;

-- Força a checagem imediata das constraints diferidas (mirror bidirecional
-- attempt<->batch e vínculos de ingestion) antes das asserções físicas.
SET CONSTRAINTS ALL IMMEDIATE;

DO $t41b$
DECLARE
  v_att_id   uuid := current_setting('pcp.t41.aid')::uuid;
  v_batch_id uuid := current_setting('pcp.t41.bid')::uuid;
  v_source_id uuid := current_setting('pcp.t41.sid')::uuid;
  r_att      public.pcp_ingestion_attempts%ROWTYPE;
  r_batch    public.import_batches%ROWTYPE;
BEGIN
  SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  IF r_att.state IS DISTINCT FROM 'processing'::public.pcp_attempt_state THEN
    RAISE EXCEPTION 'T41: attempt.state=% esperado=processing', r_att.state;
  END IF;
  IF r_att.import_batch_id IS DISTINCT FROM v_batch_id THEN
    RAISE EXCEPTION 'T41: attempt.import_batch_id não vinculado ao batch';
  END IF;
  IF r_att.open_layout_version IS DISTINCT FROM 'connect@v1'
     OR r_att.open_file_name IS DISTINCT FROM 'file-t41.xlsx'
     OR r_att.open_total_rows IS DISTINCT FROM 3
     OR r_att.open_lease_holder IS DISTINCT FROM 'holder-t41'
     OR r_att.open_lease_version IS DISTINCT FROM r_att.processing_lease_version THEN
    RAISE EXCEPTION 'T41: snapshot open_* na attempt divergente';
  END IF;
  -- open_file_hash é hex64 minúsculo do SHA da fixture; validação de
  -- identidade com o batch é feita ao final (batch.file_hash = attempt.open_file_hash).
  IF r_att.open_file_hash IS NULL OR r_att.open_file_hash !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'T41: open_file_hash inválido (=%)', r_att.open_file_hash;
  END IF;
  IF r_att.started_at IS NULL THEN
    RAISE EXCEPTION 'T41: started_at nulo';
  END IF;

  SELECT * INTO r_batch FROM public.import_batches WHERE id = v_batch_id;
  IF r_batch.pcp_attempt_id IS DISTINCT FROM v_att_id THEN
    RAISE EXCEPTION 'T41: batch.pcp_attempt_id divergente';
  END IF;
  IF r_batch.actor_kind IS DISTINCT FROM 'system'
     OR r_batch.origin IS DISTINCT FROM 'pcp-connect'
     OR r_batch.imported_by IS NOT NULL
     OR r_batch.status IS DISTINCT FROM 'running' THEN
    RAISE EXCEPTION 'T41: batch shape sistêmico divergente';
  END IF;
  IF r_batch.data_source_id IS DISTINCT FROM v_source_id THEN
    RAISE EXCEPTION 'T41: batch.data_source_id divergente';
  END IF;
  IF r_batch.layout_version IS DISTINCT FROM 'connect@v1'
     OR r_batch.file_name IS DISTINCT FROM 'file-t41.xlsx'
     OR r_batch.total_rows IS DISTINCT FROM 3 THEN
    RAISE EXCEPTION 'T41: batch snapshot básico divergente';
  END IF;
  IF r_batch.file_hash IS DISTINCT FROM r_att.open_file_hash THEN
    RAISE EXCEPTION 'T41: batch.file_hash divergente do open_file_hash';
  END IF;

  -- Unicidade comportamental: exatamente UMA linha em import_batches
  -- para o attempt_id da fixture.
  DECLARE
    v_cnt bigint;
  BEGIN
    SELECT count(*) INTO v_cnt FROM public.import_batches
     WHERE pcp_attempt_id = v_att_id;
    IF v_cnt IS DISTINCT FROM 1 THEN
      RAISE EXCEPTION 'T41: count(import_batches) por attempt_id=% esperado=1', v_cnt;
    END IF;
  END;
END
$t41b$;
ROLLBACK;

-- =====================================================================
-- T42: pcp_open_import_batch_system — replay válido + file_name adulterado
-- =====================================================================
-- Fase 1: chama pcp_open_import_batch_system uma segunda vez com os
--         MESMOS argumentos e comprova replay idempotente (mesmo
--         batch_id retornado, count(*)=1 em import_batches por
--         attempt_id, attempt.import_batch_id inalterado, nenhum
--         segundo batch criado).
-- Fase 2: adultera fisicamente import_batches.file_name e reexecuta
--         com os args originais, esperando batch_replay_incompatible /
--         DETAIL='batch_snapshot'. NUNCA usa colunas open_* em
--         import_batches (essas colunas vivem em pcp_ingestion_attempts).
-- =====================================================================
BEGIN;
DO $t42$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t42');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t42-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t42-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t42');
  v_holder text  := 'holder-t42';
  v_prep   jsonb;
  v_cb     jsonb;
  v_att_id uuid;
  v_batch_id uuid;
  v_batch_id_replay uuid;
  v_ver    integer;
  v_cnt    bigint;
  r_att    public.pcp_ingestion_attempts%ROWTYPE;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;
  v_ver := (v_cb->>'lease_version')::int;
  v_batch_id := public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, v_ver, v_holder,
    'connect@v1', 'file-t42.xlsx', v_sha, 1);

  -- Fase 1: replay válido com os MESMOS argumentos.
  v_batch_id_replay := public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, v_ver, v_holder,
    'connect@v1', 'file-t42.xlsx', v_sha, 1);

  IF v_batch_id_replay IS DISTINCT FROM v_batch_id THEN
    RAISE EXCEPTION 'T42: replay retornou batch_id divergente (=% esperado=%)',
      v_batch_id_replay, v_batch_id;
  END IF;
  SELECT count(*) INTO v_cnt FROM public.import_batches
   WHERE pcp_attempt_id = v_att_id;
  IF v_cnt IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'T42: count(import_batches) por attempt_id=% esperado=1', v_cnt;
  END IF;
  SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  IF r_att.import_batch_id IS DISTINCT FROM v_batch_id THEN
    RAISE EXCEPTION 'T42: attempt.import_batch_id foi alterado no replay';
  END IF;

  -- Fase 2: adultera coluna física real e prova batch_snapshot.
  -- Fase 2a: adultera open_layout_version na attempt e prova
  -- idempotent_conflict / DETAIL='open_snapshot'.
  UPDATE public.pcp_ingestion_attempts
     SET open_layout_version = 'connect@v-mutated'
   WHERE id = v_att_id;
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, %s)$q$,
           v_att_id, v_tok_p, v_ver::text, v_holder,
           'connect@v1', 'file-t42.xlsx', v_sha, 1::text),
    'P0001', 'idempotent_conflict', 'open_snapshot',
    'T42-open_snapshot_conflict'
  );
  -- Restaura o snapshot para exercitar batch_snapshot a seguir.
  UPDATE public.pcp_ingestion_attempts
     SET open_layout_version = 'connect@v1'
   WHERE id = v_att_id;

  -- Fase 2b: adultera coluna física real de import_batches (file_name)
  -- e prova batch_replay_incompatible / DETAIL='batch_snapshot'.
  UPDATE public.import_batches SET file_name = 'file-t42-adulterado.xlsx'
   WHERE id = v_batch_id;
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, %s)$q$,
           v_att_id, v_tok_p, v_ver::text, v_holder,
           'connect@v1', 'file-t42.xlsx', v_sha, 1::text),
    'P0001', 'batch_replay_incompatible', 'batch_snapshot',
    'T42-file_name_adulterated'
  );
END
$t42$;
ROLLBACK;

-- =====================================================================
-- T43: pcp_open_import_batch_system — lease_expired no replay
-- =====================================================================
-- Executa prepare + commit_begin + open, adultera
-- processing_lease_expires_at para o passado e chama novamente
-- pcp_open_import_batch_system esperando P0001 / lease_expired / DETAIL NULL.
-- O cenário open_snapshot passa a ser coberto em T42.
-- =====================================================================
BEGIN;
DO $t43$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t43');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t43-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t43-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t43');
  v_holder text  := 'holder-t43';
  v_prep   jsonb;
  v_cb     jsonb;
  v_att_id uuid;
  v_ver    integer;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;
  v_ver := (v_cb->>'lease_version')::int;
  PERFORM public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, v_ver, v_holder,
    'connect@v1', 'file-t43.xlsx', v_sha, 1);

  UPDATE public.pcp_ingestion_attempts
     SET processing_lease_expires_at = timestamptz '2000-01-01 00:00:00+00'
   WHERE id = v_att_id;

  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, %s)$q$,
           v_att_id, v_tok_p, v_ver::text, v_holder,
           'connect@v1', 'file-t43.xlsx', v_sha, 1::text),
    'P0001', 'lease_expired', NULL,
    'T43-lease_expired'
  );
END
$t43$;
ROLLBACK;

-- =====================================================================
-- T44: pcp_open_import_batch_system — estados inválidos de attempt/ingestion
-- =====================================================================
-- A) ingestion_current_attempt_moved: prepare + commit_begin, então
--    substituir current_attempt_id da ingestion para uma OUTRA attempt
--    (fisicamente válida) antes de chamar open → invalid_state /
--    DETAIL='ingestion_current_attempt_moved'.
-- B) ingestion.status='orphaned' → invalid_state /
--    DETAIL='ingestion_status=orphaned'.
-- C) attempt em 'reserved' (sem commit) → invalid_state /
--    DETAIL='expected=uploaded actual=reserved'.
-- Todos os subcasos vivem sob o único BEGIN/ROLLBACK externo de T44.
-- =====================================================================
BEGIN;
DO $t44a$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t44a');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t44a-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t44a-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t44a');
  v_prep   jsonb;
  v_att_id uuid;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;

  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, 1, %L, %L, %L, %L, 1)$q$,
           v_att_id, v_tok_p, 'holder-t44a',
           'connect@v1', 'file-t44a.xlsx', v_sha),
    'P0001', 'invalid_state', 'expected=uploaded actual=reserved',
    'T44A-reserved'
  );
END
$t44a$;

DO $t44b$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t44b');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t44b-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t44b-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t44b');
  v_holder text  := 'holder-t44b';
  v_prep   jsonb;
  v_cb     jsonb;
  v_att_id uuid;
  v_ing_id uuid;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  v_ing_id := (v_prep->>'ingestion_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;

  UPDATE public.pcp_ingestions
     SET status = 'orphaned'::public.pcp_ingestion_status
   WHERE id = v_ing_id;

  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, 1)$q$,
           v_att_id, v_tok_p, (v_cb->>'lease_version'),
           v_holder, 'connect@v1', 'file-t44b.xlsx', v_sha),
    'P0001', 'invalid_state', 'ingestion_status=orphaned',
    'T44B-ingestion_orphaned'
  );
END
$t44b$;

DO $t44c$
DECLARE
  -- Ingestion X: prepare + commit_begin. Ingestion Y: apenas prepare
  -- para obter uma attempt fisicamente válida (referenciada por FK).
  v_sha_x   text  := pg_temp.pcp_fixture_sha('t44c-x');
  v_tok_rx  text  := pg_temp.pcp_fixture_token('t44c-x-res');
  v_hash_rx bytea := public.pcp_hash_token('reservation:v1', v_tok_rx);
  v_tok_px  text  := pg_temp.pcp_fixture_token('t44c-x-proc');
  v_run_x   text  := pg_temp.pcp_fixture_run_id('t44c-x');
  v_holder  text  := 'holder-t44c';
  v_sha_y   text  := pg_temp.pcp_fixture_sha('t44c-y');
  v_tok_ry  text  := pg_temp.pcp_fixture_token('t44c-y-res');
  v_hash_ry bytea := public.pcp_hash_token('reservation:v1', v_tok_ry);
  v_run_y   text  := pg_temp.pcp_fixture_run_id('t44c-y');
  v_prep_x  jsonb;
  v_cb_x    jsonb;
  v_prep_y  jsonb;
  v_att_x   uuid;
  v_ing_x   uuid;
  v_att_y   uuid;
BEGIN
  SELECT public.pcp_prepare(v_sha_x, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run_x, v_hash_rx) INTO v_prep_x;
  v_att_x := (v_prep_x->>'attempt_id')::uuid;
  v_ing_x := (v_prep_x->>'ingestion_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_x, v_tok_rx,
           (v_prep_x->>'reservation_token_version')::int,
           v_tok_px, v_holder, interval '15 minutes') INTO v_cb_x;

  SELECT public.pcp_prepare(v_sha_y, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run_y, v_hash_ry) INTO v_prep_y;
  v_att_y := (v_prep_y->>'attempt_id')::uuid;

  -- Move current_attempt_id da ingestion X para a attempt Y (fisicamente
  -- válida — respeita a FK — mas semanticamente "movida").
  UPDATE public.pcp_ingestions
     SET current_attempt_id = v_att_y
   WHERE id = v_ing_x;

  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, 1)$q$,
           v_att_x, v_tok_px, (v_cb_x->>'lease_version'),
           v_holder, 'connect@v1', 'file-t44c.xlsx', v_sha_x),
    'P0001', 'invalid_state', 'ingestion_current_attempt_moved',
    'T44C-ingestion_current_attempt_moved'
  );
END
$t44c$;
ROLLBACK;

-- =====================================================================
-- T45: pcp_open_import_batch_system — open_batch_content_mismatch
-- =====================================================================
-- file_hash divergente do sha256 da ingestion → DETAIL='file_hash';
-- total_rows divergente do row_count → DETAIL='total_rows'.
-- =====================================================================
BEGIN;
DO $t45$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t45');
  v_alt    text  := pg_temp.pcp_fixture_sha('t45-other');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t45-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t45-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t45');
  v_holder text  := 'holder-t45';
  v_prep   jsonb;
  v_cb     jsonb;
  v_att_id uuid;
  v_ver    integer;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 2, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '10 minutes') INTO v_cb;
  v_ver := (v_cb->>'lease_version')::int;

  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, 2)$q$,
           v_att_id, v_tok_p, v_ver::text, v_holder,
           'connect@v1', 'file-t45.xlsx', v_alt),
    'P0001', 'open_batch_content_mismatch', 'file_hash',
    'T45-file_hash_mismatch'
  );

  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, 99)$q$,
           v_att_id, v_tok_p, v_ver::text, v_holder,
           'connect@v1', 'file-t45.xlsx', v_sha),
    'P0001', 'open_batch_content_mismatch', 'total_rows',
    'T45-total_rows_mismatch'
  );
END
$t45$;
ROLLBACK;

-- =====================================================================
-- T46: pcp_open_import_batch_system — source_not_found
-- =====================================================================
-- Sub-turno C.1.c: desativa via coluna canônica data_sources.active e
-- prova source_not_found dentro da própria transação. ROLLBACK
-- externo restaura o estado.
-- =====================================================================
BEGIN;
DO $t46$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t46');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t46-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t46-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t46');
  v_holder text  := 'holder-t46';
  v_prep   jsonb;
  v_cb     jsonb;
  v_att_id uuid;
  v_ver    integer;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;
  v_ver := (v_cb->>'lease_version')::int;

  UPDATE public.data_sources SET active = false WHERE code = 'connect';

  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, 1)$q$,
           v_att_id, v_tok_p, v_ver::text, v_holder,
           'connect@v1', 'file-t46.xlsx', v_sha),
    'P0001', 'source_not_found', NULL,
    'T46-source_inactive'
  );
END
$t46$;
ROLLBACK;

-- =====================================================================
-- T47: pcp_open_import_batch_system — unicidade comportamental
-- =====================================================================
-- Prova, por COMPORTAMENTO REAL (nunca somente por existência de
-- índices/constraints), que:
--   * há exatamente UMA linha em import_batches por pcp_attempt_id;
--   * há exatamente UMA vinculação attempt.import_batch_id;
--   * o replay com os MESMOS argumentos retorna o MESMO UUID de batch;
--   * count(*) = 1 tanto pelo lado pcp_attempt_id quanto pelo vínculo
--     reverso (attempt.import_batch_id).
-- Os cenários de argumentos inválidos ficam em T48.
-- =====================================================================
BEGIN;
DO $t47$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t47');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t47-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t47-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t47');
  v_holder text  := 'holder-t47';
  v_prep   jsonb;
  v_cb     jsonb;
  v_att_id uuid;
  v_ver    integer;
  v_batch_id  uuid;
  v_replay_1  uuid;
  v_replay_2  uuid;
  v_cnt_by_attempt bigint;
  v_cnt_by_batch   bigint;
  r_att    public.pcp_ingestion_attempts%ROWTYPE;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;
  v_ver := (v_cb->>'lease_version')::int;

  v_batch_id := public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, v_ver, v_holder,
    'connect@v1', 'file-t47.xlsx', v_sha, 1);
  v_replay_1 := public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, v_ver, v_holder,
    'connect@v1', 'file-t47.xlsx', v_sha, 1);
  v_replay_2 := public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, v_ver, v_holder,
    'connect@v1', 'file-t47.xlsx', v_sha, 1);

  IF v_replay_1 IS DISTINCT FROM v_batch_id
     OR v_replay_2 IS DISTINCT FROM v_batch_id THEN
    RAISE EXCEPTION 'T47: replay retornou UUIDs divergentes (b=% r1=% r2=%)',
      v_batch_id, v_replay_1, v_replay_2;
  END IF;

  SELECT count(*) INTO v_cnt_by_attempt FROM public.import_batches
   WHERE pcp_attempt_id = v_att_id;
  IF v_cnt_by_attempt IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'T47: count(import_batches) por pcp_attempt_id=% esperado=1',
      v_cnt_by_attempt;
  END IF;

  SELECT count(*) INTO v_cnt_by_batch
    FROM public.pcp_ingestion_attempts
   WHERE import_batch_id = v_batch_id;
  IF v_cnt_by_batch IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'T47: count(pcp_ingestion_attempts) por import_batch_id=% esperado=1',
      v_cnt_by_batch;
  END IF;

  SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  IF r_att.import_batch_id IS DISTINCT FROM v_batch_id THEN
    RAISE EXCEPTION 'T47: attempt.import_batch_id divergente após replay';
  END IF;
END
$t47$;
ROLLBACK;

-- =====================================================================
-- T48: pcp_open_import_batch_system — argumentos, attempt e lease
-- =====================================================================
-- Cobre:
--   * open_batch_arg_invalid sem DETAIL (attempt_id NULL, token vazio,
--     versão < 1, holder vazio, layout vazio, file_name vazio,
--     total_rows negativo, file_hash NULL);
--   * open_batch_arg_invalid / file_hash_shape;
--   * attempt_not_found (UUID inexistente com args formalmente válidos);
--   * lease_superseded (version divergente após prepare+commit_begin);
--   * lease_invalid / token (token bruto divergente);
--   * lease_invalid / holder (holder divergente).
-- =====================================================================
BEGIN;
DO $t48$
DECLARE
  v_att uuid := gen_random_uuid();
  -- Fixture real para os cenários de lease_*: prepare + commit_begin
  -- deixam a attempt em 'uploaded' com lease vigente. Todos os args
  -- não-teste ficam válidos para alcançar exatamente o ramo esperado.
  v_sha    text  := pg_temp.pcp_fixture_sha('t48-lease');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t48-lease-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t48-lease-proc');
  v_tok_bad text := pg_temp.pcp_fixture_token('t48-lease-bad');
  v_run    text  := pg_temp.pcp_fixture_run_id('t48-lease');
  v_holder text  := 'holder-t48';
  v_prep   jsonb;
  v_cb     jsonb;
  v_att_id uuid;
  v_ver    integer;
BEGIN
  -- (1) open_batch_arg_invalid — attempt_id NULL.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             NULL::uuid, %L, 1, %L, %L, %L, %L, 1)$q$,
           'tok', 'holder', 'connect@v1', 'file.xlsx',
           pg_temp.pcp_fixture_sha('t48a')),
    'P0001', 'open_batch_arg_invalid', NULL,
    'T48-attempt_null'
  );
  -- (2) token vazio.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, 1, %L, %L, %L, %L, 1)$q$,
           v_att, '   ', 'holder', 'connect@v1', 'file.xlsx',
           pg_temp.pcp_fixture_sha('t48b')),
    'P0001', 'open_batch_arg_invalid', NULL,
    'T48-token_empty'
  );
  -- (3) versão < 1.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, 0, %L, %L, %L, %L, 1)$q$,
           v_att, 'tok', 'holder', 'connect@v1', 'file.xlsx',
           pg_temp.pcp_fixture_sha('t48c')),
    'P0001', 'open_batch_arg_invalid', NULL,
    'T48-version_zero'
  );
  -- (4) holder vazio.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, 1, %L, %L, %L, %L, 1)$q$,
           v_att, 'tok', '   ', 'connect@v1', 'file.xlsx',
           pg_temp.pcp_fixture_sha('t48d')),
    'P0001', 'open_batch_arg_invalid', NULL,
    'T48-holder_empty'
  );
  -- (5) layout vazio.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, 1, %L, %L, %L, %L, 1)$q$,
           v_att, 'tok', 'holder', '   ', 'file.xlsx',
           pg_temp.pcp_fixture_sha('t48e')),
    'P0001', 'open_batch_arg_invalid', NULL,
    'T48-layout_empty'
  );
  -- (6) file_name vazio.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, 1, %L, %L, %L, %L, 1)$q$,
           v_att, 'tok', 'holder', 'connect@v1', '   ',
           pg_temp.pcp_fixture_sha('t48f')),
    'P0001', 'open_batch_arg_invalid', NULL,
    'T48-file_name_empty'
  );
  -- (7) total_rows negativo.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, 1, %L, %L, %L, %L, -1)$q$,
           v_att, 'tok', 'holder', 'connect@v1', 'file.xlsx',
           pg_temp.pcp_fixture_sha('t48g')),
    'P0001', 'open_batch_arg_invalid', NULL,
    'T48-total_rows_negative'
  );
  -- (8) file_hash NULL.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, 1, %L, %L, %L, NULL::text, 1)$q$,
           v_att, 'tok', 'holder', 'connect@v1', 'file.xlsx'),
    'P0001', 'open_batch_arg_invalid', NULL,
    'T48-file_hash_null'
  );
  -- (9) file_hash com shape inválido.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, 1, %L, %L, %L, %L, 1)$q$,
           v_att, 'tok', 'holder', 'connect@v1', 'file.xlsx', 'nao-hex'),
    'P0001', 'open_batch_arg_invalid', 'file_hash_shape',
    'T48-file_hash_shape'
  );

  -- (10) attempt_not_found: UUID inexistente com args formalmente válidos.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, 1, %L, %L, %L, %L, 1)$q$,
           gen_random_uuid(), pg_temp.pcp_fixture_token('t48-nf'),
           'holder-t48', 'connect@v1', 'file-t48.xlsx',
           pg_temp.pcp_fixture_sha('t48-nf')),
    'P0001', 'attempt_not_found', NULL,
    'T48-attempt_missing'
  );

  -- Fixture real para lease_*: attempt em 'uploaded'.
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;
  v_ver := (v_cb->>'lease_version')::int;

  -- (11) lease_superseded: version divergente, demais args válidos.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, 1)$q$,
           v_att_id, v_tok_p, (v_ver + 5)::text, v_holder,
           'connect@v1', 'file-t48.xlsx', v_sha),
    'P0001', 'lease_superseded', NULL,
    'T48-lease_superseded'
  );

  -- (12) lease_invalid / token: token bruto divergente.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, 1)$q$,
           v_att_id, v_tok_bad, v_ver::text, v_holder,
           'connect@v1', 'file-t48.xlsx', v_sha),
    'P0001', 'lease_invalid', 'token',
    'T48-lease_invalid_token'
  );

  -- (13) lease_invalid / holder: holder divergente.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_open_import_batch_system(
             %L::uuid, %L, %s, %L, %L, %L, %L, 1)$q$,
           v_att_id, v_tok_p, v_ver::text, 'holder-outro-t48',
           'connect@v1', 'file-t48.xlsx', v_sha),
    'P0001', 'lease_invalid', 'holder',
    'T48-lease_invalid_holder'
  );
END
$t48$;
ROLLBACK;

-- =====================================================================
-- T49: pcp_finalize — sucesso atômico atualiza attempt, ingestion e batch
-- =====================================================================
-- Percorre reserved→uploaded→processing→succeeded e valida em batch
-- import status='success', imported_rows=1, finished_at NOT NULL, e em
-- pcp_ingestions status='succeeded', succeeded_attempt_id=attempt.
-- IDs recuperados via GUC transacional (sem ORDER BY DESC LIMIT 1).
-- =====================================================================
BEGIN;
DO $t49a$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t49');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t49-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t49-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t49');
  v_holder text  := 'holder-t49';
  v_prep   jsonb;
  v_cb     jsonb;
  v_fin    jsonb;
  v_att_id uuid;
  v_batch_id uuid;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;
  v_batch_id := public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, (v_cb->>'lease_version')::int, v_holder,
    'connect@v1', 'file-t49.xlsx', v_sha, 1);
  SELECT public.pcp_finalize(
           v_att_id, v_tok_p, (v_cb->>'lease_version')::int, v_holder,
           'succeeded', pg_temp.pcp_counters_ok_one(), NULL, NULL, NULL
         ) INTO v_fin;

  IF (v_fin->>'mode') IS DISTINCT FROM 'first_finalization' THEN
    RAISE EXCEPTION 'T49: mode=% esperado=first_finalization', v_fin->>'mode';
  END IF;
  IF (v_fin->>'result') IS DISTINCT FROM 'succeeded' THEN
    RAISE EXCEPTION 'T49: result=% esperado=succeeded', v_fin->>'result';
  END IF;

  PERFORM set_config('pcp.t49.aid', v_att_id::text, true);
  PERFORM set_config('pcp.t49.bid', v_batch_id::text, true);
  PERFORM set_config('pcp.t49.iid', (v_prep->>'ingestion_id'), true);
END
$t49a$;

-- Força a checagem imediata das constraints diferidas (mirror bidirecional
-- attempt<->batch, vínculo succeeded_attempt_id) antes das asserções físicas.
SET CONSTRAINTS ALL IMMEDIATE;

DO $t49b$
DECLARE
  v_att_id uuid := current_setting('pcp.t49.aid')::uuid;
  v_batch_id uuid := current_setting('pcp.t49.bid')::uuid;
  v_ing_id uuid := current_setting('pcp.t49.iid')::uuid;
  r_att    public.pcp_ingestion_attempts%ROWTYPE;
  r_batch  public.import_batches%ROWTYPE;
  r_ing    public.pcp_ingestions%ROWTYPE;
BEGIN
  SELECT * INTO r_att   FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  SELECT * INTO r_batch FROM public.import_batches         WHERE id = v_batch_id;
  SELECT * INTO r_ing   FROM public.pcp_ingestions         WHERE id = v_ing_id;

  IF r_att.state IS DISTINCT FROM 'succeeded'::public.pcp_attempt_state THEN
    RAISE EXCEPTION 'T49: attempt.state=% esperado=succeeded', r_att.state;
  END IF;
  IF r_att.finalization_result IS DISTINCT FROM 'succeeded'
     OR r_att.finalization_completed_at IS NULL
     OR r_att.finalization_lease_token_hash IS NULL
     OR r_att.finalization_payload_digest IS NULL THEN
    RAISE EXCEPTION 'T49: campos de finalização não populados';
  END IF;
  IF r_batch.status IS DISTINCT FROM 'success'
     OR r_batch.imported_rows IS DISTINCT FROM 1
     OR r_batch.finished_at IS NULL THEN
    RAISE EXCEPTION 'T49: batch não fechado como success';
  END IF;
  IF r_ing.status IS DISTINCT FROM 'succeeded'::public.pcp_ingestion_status
     OR r_ing.succeeded_attempt_id IS DISTINCT FROM v_att_id
     OR r_ing.succeeded_at IS NULL THEN
    RAISE EXCEPTION 'T49: ingestion não marcada como succeeded';
  END IF;
END
$t49b$;
ROLLBACK;

-- =====================================================================
-- T50: pcp_finalize — invalid_result e finalize_arg_invalid
-- =====================================================================
BEGIN;
DO $t50$
DECLARE
  v_any uuid := gen_random_uuid();
BEGIN
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             NULL::text, '{}'::jsonb, NULL, NULL, NULL)$q$,
           v_any, 'tok', 'holder'),
    'P0001', 'invalid_result', NULL,
    'T50-result_null'
  );
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, NULL, NULL, NULL)$q$,
           v_any, 'tok', 'holder', 'weird_result'),
    'P0001', 'invalid_result', NULL,
    'T50-result_invalid'
  );
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(NULL::uuid, %L, 1, %L,
             %L, '{}'::jsonb, NULL, NULL, NULL)$q$,
           'tok', 'holder', 'succeeded'),
    'P0001', 'finalize_arg_invalid', NULL,
    'T50-attempt_null'
  );
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, NULL, NULL, NULL)$q$,
           v_any, '   ', 'holder', 'succeeded'),
    'P0001', 'finalize_arg_invalid', NULL,
    'T50-token_empty'
  );
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 0, %L,
             %L, '{}'::jsonb, NULL, NULL, NULL)$q$,
           v_any, 'tok', 'holder', 'succeeded'),
    'P0001', 'finalize_arg_invalid', NULL,
    'T50-version_zero'
  );
END
$t50$;
ROLLBACK;

-- =====================================================================
-- T51: pcp_finalize — error_code_required e error_code_not_allowed
-- =====================================================================
BEGIN;
DO $t51$
DECLARE
  v_any uuid := gen_random_uuid();
BEGIN
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, NULL, NULL,
             'transient_worker_error'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'succeeded'),
    'P0001', 'error_code_not_allowed', NULL,
    'T51-succeeded_with_error_code'
  );
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, NULL, NULL, NULL)$q$,
           v_any, 'tok', 'holder', 'failed_terminal'),
    'P0001', 'error_code_required', NULL,
    'T51-terminal_without_error_code'
  );
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, NULL, NULL,
             'schema_validation_failed'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'failed_retryable'),
    'P0001', 'error_code_not_allowed', 'retryable',
    'T51-retryable_with_terminal_code'
  );
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, NULL, NULL,
             'transient_worker_error'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'failed_terminal'),
    'P0001', 'error_code_not_allowed', 'terminal',
    'T51-terminal_with_retryable_code'
  );
END
$t51$;
ROLLBACK;

-- =====================================================================
-- T52: pcp_finalize — integrity_cause_invalid (empty / unknown)
-- =====================================================================
BEGIN;
DO $t52$
DECLARE
  v_any uuid := gen_random_uuid();
BEGIN
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, %L, '{}'::jsonb,
             'content_integrity_conflict'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'failed_terminal', '   '),
    'P0001', 'integrity_cause_invalid', 'empty',
    'T52-cause_empty'
  );
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, %L, '{}'::jsonb,
             'content_integrity_conflict'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'failed_terminal', 'martian_cause'),
    'P0001', 'integrity_cause_invalid', 'unknown',
    'T52-cause_unknown'
  );
END
$t52$;
ROLLBACK;

-- =====================================================================
-- T53: pcp_finalize — invariantes cause/facts/result/error_code (4 casos)
-- =====================================================================
-- Sub-turno C.1.c: cobre exclusivamente ENUMs congelados. NUNCA usa
-- literais fora do ENUM pcp_integrity_cause nem 'succeeded' com error_code.
-- =====================================================================
BEGIN;
DO $t53$
DECLARE
  v_any uuid := gen_random_uuid();
  v_facts_ok jsonb := jsonb_build_object('object_exists', true);
BEGIN
  -- A1: causa presente + facts NULL → integrity_pair_invalid.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, %L, NULL::jsonb,
             'content_integrity_conflict'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'failed_terminal', 'sha_mismatch'),
    'P0001', 'integrity_pair_invalid', NULL,
    'T53-A1-cause_without_facts'
  );

  -- A2: causa NULL + facts presente → integrity_pair_invalid.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, NULL, %L::jsonb,
             'content_integrity_conflict'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'failed_terminal', v_facts_ok::text),
    'P0001', 'integrity_pair_invalid', NULL,
    'T53-A2-facts_without_cause'
  );

  -- B: par válido + result não-terminal → integrity_requires_terminal.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, %L, %L::jsonb,
             'transient_worker_error'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'failed_retryable',
           'sha_mismatch', v_facts_ok::text),
    'P0001', 'integrity_requires_terminal', NULL,
    'T53-B-retryable_with_cause'
  );

  -- C: par válido + terminal com error_code != content_integrity_conflict
  --    → integrity_requires_content_conflict.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, %L, %L::jsonb,
             'schema_validation_failed'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'failed_terminal',
           'sha_mismatch', v_facts_ok::text),
    'P0001', 'integrity_requires_content_conflict', NULL,
    'T53-C-terminal_wrong_code'
  );

  -- D: content_integrity_conflict sem cause/facts → content_conflict_requires_cause.
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, '{}'::jsonb, NULL, NULL,
             'content_integrity_conflict'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'failed_terminal'),
    'P0001', 'content_conflict_requires_cause', NULL,
    'T53-D-conflict_without_cause'
  );
END
$t53$;
ROLLBACK;

-- =====================================================================
-- T54: pcp_normalize_integrity_facts — unknown_key / non_boolean / negative
-- =====================================================================
-- Exercita public.pcp_normalize_integrity_facts DIRETAMENTE (não via
-- pcp_finalize) para isolar o normalizador de facts. Mantém as chaves
-- reais do whitelist:
--   * booleanas: object_exists (usada em non_boolean);
--   * inteiras: processing_lease_version (usada em negative).
-- =====================================================================
BEGIN;
DO $t54$
BEGIN
  PERFORM pg_temp.assert_raises_exact(
    $q$SELECT public.pcp_normalize_integrity_facts('{"martian_key":true}'::jsonb)$q$,
    'P0001', 'integrity_facts_rejected', 'unknown_key',
    'T54-unknown_key'
  );
  PERFORM pg_temp.assert_raises_exact(
    $q$SELECT public.pcp_normalize_integrity_facts('{"object_exists":42}'::jsonb)$q$,
    'P0001', 'integrity_facts_rejected', 'non_boolean',
    'T54-non_boolean'
  );
  -- processing_lease_version é uint32 → valor negativo é rejeitado.
  -- A migration congelada produz deterministicamente:
  --   pcp_normalize_integrity_facts:
  --     MESSAGE_TEXT = integrity_facts_rejected
  --     DETAIL       = negative
  PERFORM pg_temp.assert_raises_exact(
    $q$SELECT public.pcp_normalize_integrity_facts('{"processing_lease_version":-1}'::jsonb)$q$,
    'P0001', 'integrity_facts_rejected', 'negative',
    'T54-negative'
  );
END
$t54$;
ROLLBACK;


-- =====================================================================
-- T55: pcp_finalize — replay terminal idêntico após expiração do lease
-- =====================================================================
-- 1) Executa fluxo completo até succeeded;
-- 2) Captura, antes do replay, os campos terminais da finalização
--    (finalization_payload_digest, finalization_completed_at,
--    finalization_result, finalization_lease_token_hash);
-- 3) Adultera processing_lease_expires_at para o passado;
-- 4) Chama pcp_finalize novamente com payload IDÊNTICO;
-- 5) Confirma mode='replay', result='succeeded', que nenhum dos 4
--    campos terminais foi reescrito e que attempt.state permanece
--    'succeeded'. A expiração do processing lease NÃO impede o replay
--    terminal idêntico.
-- =====================================================================
BEGIN;
DO $t55$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t55');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t55-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t55-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t55');
  v_holder text  := 'holder-t55';
  v_prep   jsonb;
  v_cb     jsonb;
  v_fin1   jsonb;
  v_fin2   jsonb;
  v_att_id uuid;
  v_ver    integer;
  r_before public.pcp_ingestion_attempts%ROWTYPE;
  r_after  public.pcp_ingestion_attempts%ROWTYPE;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;
  v_ver := (v_cb->>'lease_version')::int;
  PERFORM public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, v_ver, v_holder,
    'connect@v1', 'file-t55.xlsx', v_sha, 1);
  SELECT public.pcp_finalize(v_att_id, v_tok_p, v_ver, v_holder,
           'succeeded', pg_temp.pcp_counters_ok_one(), NULL, NULL, NULL
         ) INTO v_fin1;
  IF (v_fin1->>'mode') IS DISTINCT FROM 'first_finalization' THEN
    RAISE EXCEPTION 'T55: primeira finalização deveria ser first_finalization';
  END IF;

  SELECT * INTO r_before FROM public.pcp_ingestion_attempts WHERE id = v_att_id;

  -- Adultera fisicamente o prazo do processing lease para o passado.
  UPDATE public.pcp_ingestion_attempts
     SET processing_lease_expires_at = now() - interval '1 hour'
   WHERE id = v_att_id;

  -- Replay terminal com payload IDÊNTICO. Não pode ser bloqueado por
  -- lease_expired em cenário terminal succeeded.
  SELECT public.pcp_finalize(v_att_id, v_tok_p, v_ver, v_holder,
           'succeeded', pg_temp.pcp_counters_ok_one(), NULL, NULL, NULL
         ) INTO v_fin2;

  IF (v_fin2->>'mode') IS DISTINCT FROM 'replay' THEN
    RAISE EXCEPTION 'T55: replay deveria retornar mode=replay (=%)',
      v_fin2->>'mode';
  END IF;
  IF (v_fin2->>'result') IS DISTINCT FROM 'succeeded' THEN
    RAISE EXCEPTION 'T55: replay result=% esperado=succeeded', v_fin2->>'result';
  END IF;

  SELECT * INTO r_after FROM public.pcp_ingestion_attempts WHERE id = v_att_id;

  IF r_after.state IS DISTINCT FROM 'succeeded'::public.pcp_attempt_state THEN
    RAISE EXCEPTION 'T55: attempt.state=% esperado=succeeded após replay',
      r_after.state;
  END IF;
  IF r_after.finalization_payload_digest IS DISTINCT FROM r_before.finalization_payload_digest THEN
    RAISE EXCEPTION 'T55: finalization_payload_digest foi reescrito no replay';
  END IF;
  IF r_after.finalization_completed_at IS DISTINCT FROM r_before.finalization_completed_at THEN
    RAISE EXCEPTION 'T55: finalization_completed_at foi reescrito no replay';
  END IF;
  IF r_after.finalization_result IS DISTINCT FROM r_before.finalization_result THEN
    RAISE EXCEPTION 'T55: finalization_result foi reescrito no replay';
  END IF;
  IF r_after.finalization_lease_token_hash IS DISTINCT FROM r_before.finalization_lease_token_hash THEN
    RAISE EXCEPTION 'T55: finalization_lease_token_hash foi reescrito no replay';
  END IF;
END
$t55$;
ROLLBACK;

-- =====================================================================
-- T56: pcp_finalize — idempotent_conflict e no_prior_finalization
-- =====================================================================
-- (A) Replay divergente: após succeeded, chamar novamente com payload
--     válido porém diferente (failed_retryable + transient_worker_error,
--     counters vazios, sem cause/facts) → idempotent_conflict / DETAIL NULL.
-- (B) no_prior_finalization: coloca attempt em estado terminal ('succeeded')
--     e limpa TODOS os campos finalization_*/integrity_*, respeitando as
--     constraints pcp_attempts_final_pair_consistency,
--     pcp_attempts_integrity_pair_chk,
--     pcp_attempts_finalization_fields_gated_chk e
--     pcp_attempts_content_conflict_needs_cause_chk. Em seguida chama
--     finalize com payload válido → idempotent_conflict / DETAIL='no_prior_finalization'.
-- =====================================================================
BEGIN;
DO $t56a$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t56a');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t56a-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t56a-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t56a');
  v_holder text  := 'holder-t56a';
  v_prep   jsonb;
  v_cb     jsonb;
  v_fin    jsonb;
  v_att_id uuid;
  v_ver    integer;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;
  v_ver := (v_cb->>'lease_version')::int;
  PERFORM public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, v_ver, v_holder,
    'connect@v1', 'file-t56a.xlsx', v_sha, 1);
  SELECT public.pcp_finalize(v_att_id, v_tok_p, v_ver, v_holder,
           'succeeded', pg_temp.pcp_counters_ok_one(), NULL, NULL, NULL
         ) INTO v_fin;

  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, %s, %L,
             %L, '{}'::jsonb, NULL, NULL,
             'transient_worker_error'::public.pcp_error_code)$q$,
           v_att_id, v_tok_p, v_ver::text, v_holder, 'failed_retryable'),
    'P0001', 'idempotent_conflict', NULL,
    'T56A-replay_divergent'
  );
END
$t56a$;

DO $t56b$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t56b');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t56b-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t56b-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t56b');
  v_holder text  := 'holder-t56b';
  v_prep   jsonb;
  v_cb     jsonb;
  v_fin    jsonb;
  v_att_id uuid;
  v_ver    integer;
BEGIN
  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;
  v_ver := (v_cb->>'lease_version')::int;
  PERFORM public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, v_ver, v_holder,
    'connect@v1', 'file-t56b.xlsx', v_sha, 1);
  SELECT public.pcp_finalize(v_att_id, v_tok_p, v_ver, v_holder,
           'succeeded', pg_temp.pcp_counters_ok_one(), NULL, NULL, NULL
         ) INTO v_fin;

  -- Limpeza consistente: todos os finalization_* e integrity_* para NULL.
  -- Isso satisfaz as três constraints "final_pair_consistency",
  -- "integrity_pair_chk" e "finalization_fields_gated_chk"
  -- (todas as colunas do par ficam NULL simultaneamente).
  UPDATE public.pcp_ingestion_attempts
     SET finalization_lease_token_hash = NULL,
         finalization_lease_version    = NULL,
         finalization_lease_holder     = NULL,
         finalization_payload_digest   = NULL,
         finalization_result           = NULL,
         finalization_counters         = NULL,
         finalization_error_code       = NULL,
         finalization_completed_at     = NULL,
         integrity_cause               = NULL,
         integrity_facts               = NULL,
         integrity_detected_at         = NULL
   WHERE id = v_att_id;

  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, %s, %L,
             %L, %L::jsonb, NULL, NULL, NULL)$q$,
           v_att_id, v_tok_p, v_ver::text, v_holder,
           'succeeded', pg_temp.pcp_counters_ok_one()::text),
    'P0001', 'idempotent_conflict', 'no_prior_finalization',
    'T56B-no_prior_finalization'
  );
END
$t56b$;
ROLLBACK;

-- =====================================================================
-- T57: pcp_finalize — separação de domínios de hash (processing vs finalization)
-- =====================================================================
-- Após succeeded, o hash armazenado em finalization_lease_token_hash
-- deve ser o do domínio 'finalization-lease:v1', DIFERENTE do
-- processing_lease_token_hash (mesmo token bruto).
-- =====================================================================
BEGIN;
DO $t57$
DECLARE
  v_sha    text  := pg_temp.pcp_fixture_sha('t57');
  v_tok_r  text  := pg_temp.pcp_fixture_token('t57-res');
  v_hash_r bytea := public.pcp_hash_token('reservation:v1', v_tok_r);
  v_tok_p  text  := pg_temp.pcp_fixture_token('t57-proc');
  v_run    text  := pg_temp.pcp_fixture_run_id('t57');
  v_holder text  := 'holder-t57';
  v_prep   jsonb;
  v_cb     jsonb;
  v_fin    jsonb;
  v_att_id uuid;
  r_att    public.pcp_ingestion_attempts%ROWTYPE;
  v_h_proc bytea := public.pcp_hash_token('processing-lease:v1', v_tok_p);
  v_h_fin  bytea := public.pcp_hash_token('finalization-lease:v1', v_tok_p);
BEGIN
  IF v_h_proc = v_h_fin THEN
    RAISE EXCEPTION 'T57: pcp_hash_token não separa domínios (mesmo hash)';
  END IF;

  SELECT public.pcp_prepare(v_sha, 1024::bigint, 1, current_date,
           clock_timestamp(), v_run, v_hash_r) INTO v_prep;
  v_att_id := (v_prep->>'attempt_id')::uuid;
  SELECT public.pcp_commit_begin(v_att_id, v_tok_r,
           (v_prep->>'reservation_token_version')::int,
           v_tok_p, v_holder, interval '15 minutes') INTO v_cb;
  PERFORM public.pcp_open_import_batch_system(
    v_att_id, v_tok_p, (v_cb->>'lease_version')::int, v_holder,
    'connect@v1', 'file-t57.xlsx', v_sha, 1);
  SELECT public.pcp_finalize(v_att_id, v_tok_p,
           (v_cb->>'lease_version')::int, v_holder,
           'succeeded', pg_temp.pcp_counters_ok_one(), NULL, NULL, NULL
         ) INTO v_fin;

  SELECT * INTO r_att FROM public.pcp_ingestion_attempts WHERE id = v_att_id;
  IF r_att.processing_lease_token_hash IS DISTINCT FROM v_h_proc THEN
    RAISE EXCEPTION 'T57: processing_lease_token_hash divergente';
  END IF;
  IF r_att.finalization_lease_token_hash IS DISTINCT FROM v_h_fin THEN
    RAISE EXCEPTION 'T57: finalization_lease_token_hash divergente';
  END IF;
  IF r_att.processing_lease_token_hash = r_att.finalization_lease_token_hash THEN
    RAISE EXCEPTION 'T57: hashes de domínios distintos ficaram iguais';
  END IF;
END
$t57$;
ROLLBACK;

-- =====================================================================
-- T58: pcp_finalize — counters_invalid (missing/unknown/fractional/negative/overflow/sum_mismatch/sum_exceeds)
-- =====================================================================
-- Sub-turno C.1.c: sum_exceeds_total usa valores permitidos do
-- parametro textual _result (failed_retryable) combinados com
-- transient_worker_error. Encerra com caso VALIDO chamando
-- pcp_normalize_counters diretamente para succeeded.
-- =====================================================================
BEGIN;
DO $t58$
DECLARE
  v_any uuid := gen_random_uuid();
BEGIN
  -- missing_imported
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, %L::jsonb, NULL, NULL, NULL)$q$,
           v_any, 'tok', 'holder', 'succeeded',
           '{"duplicatesIgnored":0,"invalidCodDiscarded":0,"invalidRowsDiscarded":0,"totalRows":5}'),
    'P0001', 'counters_invalid', 'missing_imported',
    'T58-missing_imported'
  );

  -- unknown_key
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, %L::jsonb, NULL, NULL, NULL)$q$,
           v_any, 'tok', 'holder', 'succeeded',
           '{"marte":9}'),
    'P0001', 'counters_invalid', 'unknown_key',
    'T58-unknown_key'
  );

  -- fractional (via SQLERRM do pcp_json_to_uint32)
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, %L::jsonb, NULL, NULL, NULL)$q$,
           v_any, 'tok', 'holder', 'succeeded',
           '{"imported":0.5}'),
    'P0001', 'counters_invalid', 'fractional',
    'T58-fractional'
  );

  -- negative
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, %L::jsonb, NULL, NULL, NULL)$q$,
           v_any, 'tok', 'holder', 'succeeded',
           '{"imported":-1}'),
    'P0001', 'counters_invalid', 'negative',
    'T58-negative'
  );

  -- overflow (exceeds_int32)
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, %L::jsonb, NULL, NULL, NULL)$q$,
           v_any, 'tok', 'holder', 'succeeded',
           '{"imported":2147483648}'),
    'P0001', 'counters_invalid', 'exceeds_int32',
    'T58-exceeds_int32'
  );

  -- sum_mismatch_total (succeeded exige sum = totalRows)
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, %L::jsonb, NULL, NULL, NULL)$q$,
           v_any, 'tok', 'holder', 'succeeded',
           '{"imported":1,"duplicatesIgnored":0,"invalidCodDiscarded":0,"invalidRowsDiscarded":0,"totalRows":5}'),
    'P0001', 'counters_invalid', 'sum_mismatch_total',
    'T58-sum_mismatch_total'
  );

  -- sum_exceeds_total (não-succeeded)
  PERFORM pg_temp.assert_raises_exact(
    format($q$SELECT public.pcp_finalize(%L::uuid, %L, 1, %L,
             %L, %L::jsonb, NULL, NULL,
             'transient_worker_error'::public.pcp_error_code)$q$,
           v_any, 'tok', 'holder', 'failed_retryable',
           '{"imported":5,"duplicatesIgnored":0,"invalidCodDiscarded":0,"invalidRowsDiscarded":0,"totalRows":1}'),
    'P0001', 'counters_invalid', 'sum_exceeds_total',
    'T58-sum_exceeds_total'
  );

  -- Caso VALIDO terminal: chama public.pcp_normalize_counters diretamente
  -- para 'succeeded' com contadores íntegros. Confirma retorno jsonb não
  -- nulo, chaves oficiais, totalRows=1, imported=1, valores normalizados
  -- numericamente e ausência de chaves desconhecidas.
  DECLARE
    v_norm jsonb;
    v_key  text;
    v_allowed text[] := ARRAY['imported','duplicatesIgnored',
      'invalidCodDiscarded','invalidRowsDiscarded',
      'techniciansCreated','durationMs','totalRows'];
  BEGIN
    v_norm := public.pcp_normalize_counters(
      '{"imported":1,"duplicatesIgnored":0,"invalidCodDiscarded":0,"invalidRowsDiscarded":0,"totalRows":1}'::jsonb,
      'succeeded');
    IF v_norm IS NULL OR jsonb_typeof(v_norm) <> 'object' THEN
      RAISE EXCEPTION 'T58-valid: retorno de pcp_normalize_counters inválido';
    END IF;
    IF (v_norm->>'totalRows')::int IS DISTINCT FROM 1
       OR (v_norm->>'imported')::int IS DISTINCT FROM 1 THEN
      RAISE EXCEPTION 'T58-valid: totalRows/imported divergentes (=%)', v_norm;
    END IF;
    IF jsonb_typeof(v_norm->'imported') <> 'number'
       OR jsonb_typeof(v_norm->'totalRows') <> 'number' THEN
      RAISE EXCEPTION 'T58-valid: valores não normalizados numericamente (=%)', v_norm;
    END IF;
    FOR v_key IN SELECT jsonb_object_keys(v_norm) LOOP
      IF NOT (v_key = ANY(v_allowed)) THEN
        RAISE EXCEPTION 'T58-valid: chave desconhecida no retorno (=%)', v_key;
      END IF;
    END LOOP;
  END;
END
$t58$;
ROLLBACK;
-- =====================================================================
-- T59: public.pcp_hash_token — verificação comportamental real da primitiva
-- de hash usada pela F1 (fórmula exata, tamanho de 32 bytes, separação
-- de domínios, determinismo e comportamento STRICT). Reescrito em C.1.d.
-- Substitui a versão anterior (no-op) por auditoria dinâmica com asserts
-- reais sobre o catálogo executivo. A auditoria estática (zero CREATE
-- EXTENSION, zero digest(...), três pg_catalog.sha256 na migration
-- congelada) é registrada externamente no F1-sql-review-manifest-r3.1.md.
-- =====================================================================
BEGIN;
DO $t59$
DECLARE
  v_dom_r  text  := 'reservation:v1';
  v_dom_p  text  := 'processing-lease:v1';
  v_dom_f  text  := 'finalization-lease:v1';
  v_tok    text  := 't59-token-fixed-2026';
  v_h_r    bytea := public.pcp_hash_token(v_dom_r, v_tok);
  v_h_p    bytea := public.pcp_hash_token(v_dom_p, v_tok);
  v_h_f    bytea := public.pcp_hash_token(v_dom_f, v_tok);
  v_expect bytea := pg_catalog.sha256(pg_catalog.convert_to(v_dom_r || '|' || v_tok, 'UTF8'));
  v_again  bytea := public.pcp_hash_token(v_dom_r, v_tok);
  v_null1  bytea;
  v_null2  bytea;
BEGIN
  -- A. Fórmula exata: hash(reservation) == sha256(UTF8(dom || '|' || tok)).
  PERFORM pg_temp.assert_true(v_h_r = v_expect, 't59_formula_mismatch');

  -- B. Tamanho: retorno tem exatamente 32 bytes (sha256).
  PERFORM pg_temp.assert_true(octet_length(v_h_r) = 32, 't59_length_reservation');
  PERFORM pg_temp.assert_true(octet_length(v_h_p) = 32, 't59_length_processing');
  PERFORM pg_temp.assert_true(octet_length(v_h_f) = 32, 't59_length_finalization');

  -- C. Separação de domínios: mesmo token bruto gera hashes distintos
  --    para os três domínios F1.
  PERFORM pg_temp.assert_true(v_h_r <> v_h_p, 't59_domain_reservation_vs_processing');
  PERFORM pg_temp.assert_true(v_h_r <> v_h_f, 't59_domain_reservation_vs_finalization');
  PERFORM pg_temp.assert_true(v_h_p <> v_h_f, 't59_domain_processing_vs_finalization');

  -- D. Determinismo: chamadas idênticas produzem o mesmo bytea.
  PERFORM pg_temp.assert_true(v_h_r = v_again, 't59_determinism');

  -- E. STRICT: NULL em qualquer argumento produz NULL.
  v_null1 := public.pcp_hash_token(NULL::text, v_tok);
  v_null2 := public.pcp_hash_token(v_dom_r, NULL::text);
  PERFORM pg_temp.assert_true(v_null1 IS NULL, 't59_strict_null_domain');
  PERFORM pg_temp.assert_true(v_null2 IS NULL, 't59_strict_null_token');
END
$t59$;
ROLLBACK;

-- =====================================================================
-- T60: gate final real pré-rollback T29. Reescrito em C.1.d.
-- Confirma existência das seis assinaturas F1 exatas, presença única de
-- data_sources.code='connect' com active=true, estrutura mínima antes do
-- rollback (tabelas, ENUMs, triggers, colunas F1 de import_batches) e
-- segurança mínima (SECURITY DEFINER, owner=postgres, EXECUTE apenas a
-- service_role). Falha explícita com mensagem clara caso qualquer
-- elemento esteja ausente ou divergente.
-- =====================================================================
BEGIN;
DO $t60$
DECLARE
  v_sigs text[] := ARRAY[
    'public.pcp_prepare(text,bigint,integer,date,timestamptz,text,bytea)',
    'public.pcp_commit_begin(uuid,text,integer,text,text,interval)',
    'public.pcp_lease_renew(uuid,text,integer,text,interval)',
    'public.pcp_lease_takeover(uuid,text,text,interval)',
    'public.pcp_open_import_batch_system(uuid,text,integer,text,text,text,text,integer)',
    'public.pcp_finalize(uuid,text,integer,text,text,jsonb,text,jsonb,public.pcp_error_code)'
  ];
  v_sig       text;
  v_oid       oid;
  v_owner     text;
  v_secdef    boolean;
  v_has_anon  boolean;
  v_has_auth  boolean;
  v_has_srv   boolean;
  v_conn_cnt  integer;
  v_enums     text[] := ARRAY['pcp_ingestion_status','pcp_attempt_state',
                              'pcp_integrity_cause','pcp_error_code'];
  v_enum      text;
  v_trigs     text[] := ARRAY['pcp_batch_attempt_mirror_chk',
                              'pcp_attempt_batch_mirror_chk',
                              'pcp_ingestions_current_attempt_chk',
                              'pcp_ingestions_succeeded_attempt_chk'];
  v_trig      text;
  v_col       text;
BEGIN
  -- A. Seis RPCs F1: existência, owner=postgres, SECURITY DEFINER,
  --    EXECUTE somente a service_role.
  FOREACH v_sig IN ARRAY v_sigs LOOP
    v_oid := to_regprocedure(v_sig);
    IF v_oid IS NULL THEN
      RAISE EXCEPTION 't60_rpc_missing:%', v_sig USING ERRCODE='P0001';
    END IF;
    SELECT pg_get_userbyid(p.proowner), p.prosecdef
      INTO v_owner, v_secdef
      FROM pg_proc p
     WHERE p.oid = v_oid;
    IF v_owner IS DISTINCT FROM 'postgres' THEN
      RAISE EXCEPTION 't60_rpc_owner_mismatch:% owner=%', v_sig, v_owner
        USING ERRCODE='P0001';
    END IF;
    IF NOT v_secdef THEN
      RAISE EXCEPTION 't60_rpc_not_security_definer:%', v_sig
        USING ERRCODE='P0001';
    END IF;
    v_has_anon := has_function_privilege('anon',          v_oid, 'EXECUTE');
    v_has_auth := has_function_privilege('authenticated', v_oid, 'EXECUTE');
    v_has_srv  := has_function_privilege('service_role',  v_oid, 'EXECUTE');
    IF v_has_anon THEN
      RAISE EXCEPTION 't60_rpc_anon_has_execute:%', v_sig USING ERRCODE='P0001';
    END IF;
    IF v_has_auth THEN
      RAISE EXCEPTION 't60_rpc_authenticated_has_execute:%', v_sig
        USING ERRCODE='P0001';
    END IF;
    IF NOT v_has_srv THEN
      RAISE EXCEPTION 't60_rpc_service_role_missing_execute:%', v_sig
        USING ERRCODE='P0001';
    END IF;
  END LOOP;

  -- B. Fonte Connect: exatamente uma linha data_sources.code='connect' AND active=true.
  SELECT count(*) INTO v_conn_cnt
    FROM public.data_sources
   WHERE code = 'connect' AND active = true;
  IF v_conn_cnt <> 1 THEN
    RAISE EXCEPTION 't60_data_sources_connect_expected_1_got_%', v_conn_cnt
      USING ERRCODE='P0001';
  END IF;

  -- C. Estrutura mínima antes do rollback.
  IF to_regclass('public.pcp_ingestions') IS NULL THEN
    RAISE EXCEPTION 't60_table_missing:pcp_ingestions' USING ERRCODE='P0001';
  END IF;
  IF to_regclass('public.pcp_ingestion_attempts') IS NULL THEN
    RAISE EXCEPTION 't60_table_missing:pcp_ingestion_attempts' USING ERRCODE='P0001';
  END IF;

  FOREACH v_enum IN ARRAY v_enums LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
       WHERE n.nspname = 'public' AND t.typname = v_enum AND t.typtype = 'e'
    ) THEN
      RAISE EXCEPTION 't60_enum_missing:%', v_enum USING ERRCODE='P0001';
    END IF;
  END LOOP;

  FOREACH v_trig IN ARRAY v_trigs LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_trigger tg
        JOIN pg_class c ON c.oid = tg.tgrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
       WHERE n.nspname = 'public'
         AND tg.tgname = v_trig
         AND NOT tg.tgisinternal
    ) THEN
      RAISE EXCEPTION 't60_trigger_missing:%', v_trig USING ERRCODE='P0001';
    END IF;
  END LOOP;

  FOREACH v_col IN ARRAY ARRAY['actor_kind','origin','pcp_attempt_id'] LOOP
    IF NOT EXISTS (
      SELECT 1 FROM information_schema.columns
       WHERE table_schema = 'public'
         AND table_name = 'import_batches'
         AND column_name = v_col
    ) THEN
      RAISE EXCEPTION 't60_import_batches_column_missing:%', v_col
        USING ERRCODE='P0001';
    END IF;
  END LOOP;

  -- D. CHECK constraint import_batches_actor_shape_chk deve estar presente
  --    (essencial F1 antes do rollback).
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint c
      JOIN pg_class t ON t.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = t.relnamespace
     WHERE n.nspname = 'public'
       AND t.relname = 'import_batches'
       AND c.conname = 'import_batches_actor_shape_chk'
       AND c.contype = 'c'
  ) THEN
    RAISE EXCEPTION 't60_check_missing:import_batches_actor_shape_chk'
      USING ERRCODE='P0001';
  END IF;
END
$t60$;
ROLLBACK;

-- =====================================================================
-- T29: ROLLBACK EXECUTÁVEL — CORPO EXTRAÍDO MECANICAMENTE
-- Fonte: docs/implementation-reports/pcp-ingest-v1/F1-migration-draft-r3.1.sql
--   SHA-256 do arquivo fonte: 6796e0ff9649646b27303d768d5ee39385d6658e4db64143d62772ca58ee7419
--   Marcadores literais:
--     BEGIN — linha 1721: -- >>> BEGIN F1 ROLLBACK EXECUTABLE <<<
--     END   — linha 1832: -- >>> END F1 ROLLBACK EXECUTABLE <<<
--   Método de extração: leitura textual das linhas (1722..1831)
--     do migration draft; nenhuma linha adicionada, removida ou alterada;
--     somente as DUAS linhas dos marcadores são omitidas.
--   Byte a byte igual ao trecho extraído (verificação estática no §
--   "Verificação estática final" desta suíte).
-- =====================================================================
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

-- Verificações pós-rollback (executadas no ambiente F1-EXEC futuro):
DO $t29_post$
BEGIN
  PERFORM pg_temp.assert_true(to_regclass('public.pcp_ingestions') IS NULL, 't29_pcp_ingestions_still_exists');
  PERFORM pg_temp.assert_true(to_regclass('public.pcp_ingestion_attempts') IS NULL, 't29_pcp_ingestion_attempts_still_exists');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace
      WHERE n.nspname='public'
        AND t.typname IN ('pcp_ingestion_status','pcp_attempt_state','pcp_integrity_cause','pcp_error_code')) = 0,
    't29_pcp_enums_remain');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname='public' AND p.proname LIKE 'pcp\_%') = 0,
    't29_pcp_functions_remain');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM pg_trigger
      WHERE tgname IN ('pcp_batch_attempt_mirror_chk','pcp_attempt_batch_mirror_chk',
                       'pcp_ingestions_current_attempt_chk','pcp_ingestions_succeeded_attempt_chk')) = 0,
    't29_pcp_triggers_remain');
  PERFORM pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM information_schema.columns
                 WHERE table_schema='public' AND table_name='import_batches'
                   AND column_name IN ('actor_kind','origin','pcp_attempt_id')),
    't29_import_batches_still_has_f1_columns');
  PERFORM pg_temp.assert_true(
    (SELECT is_nullable='NO' FROM information_schema.columns
      WHERE table_schema='public' AND table_name='import_batches' AND column_name='imported_by'),
    't29_imported_by_must_return_NOT_NULL');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM public.import_batches
      WHERE imported_by IS NULL) = 0,
    't29_no_system_batches_left');
  PERFORM pg_temp.assert_true(
    EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public' AND tablename='import_batches'
             AND policyname='import_batches_select_own_or_mgmt'),
    't29_policy_restored');
  PERFORM pg_temp.assert_true(
    (SELECT count(*) FROM pg_proc WHERE proname IN
       ('fn_open_import_batch','fn_close_import_batch_success','fn_close_import_batch_error')) = 3,
    't29_legacy_rpcs_intact');
END
$t29_post$;

-- =====================================================================
-- FIM DA SUÍTE F1 TEST PLAN r3.1
-- Ordem física: T1..T28 → T30..T60 → T29 → este rodapé.
-- T29 é o último teste físico da suíte (rollback executável congelado).
-- =====================================================================
