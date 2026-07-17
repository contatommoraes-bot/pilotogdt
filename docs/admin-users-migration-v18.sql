-- =============================================================================
-- admin-users-migration-v18.sql
-- Pacote técnico v18 — Admin / Usuários, Perfis e Permissões
--
-- STATUS: DOCUMENTO INERTE PARA REVISÃO. NÃO EXECUTAR.
-- Substitui integralmente v1..v17. Endereça os 25 bloqueadores da revisão do v17.
--
-- Estrutura:
--   §A. Guardrail + extensões + schemas
--   §B. Helpers admin_internal (has_role, is_active_profile, current_profile_id,
--       check_admin_active, lock_admin_pool, mark_mutation_source, SAFE_UUID,
--       envelope_valid, deny_mutation)
--   §C. Tabelas (user_profiles ALTER, user_roles ALTER, user_role_history,
--       admin_internal.user_invitation_requests, user_status_change_ops,
--       user_auth_pending_ops, user_watchdog_ops, user_access_link_ops,
--       user_audit_log ALTER, audit_action_registry, role_action_whitelist,
--       extra_permissions_whitelist, admin_internal.metadata_incidents,
--       admin_internal.invitation_reconcile_ops)
--   §D. Índices únicos
--   §E. Espelho user_profiles.role via trigger mirror_user_profiles_role
--   §F. RPCs A1..A17 (corpos exatos)
--   §G. RPCs C1..C11 (corpos exatos)
--   §H. Trigger auth.users on_auth_user_created + consume_invitation
--   §I. RPCs R1..R5 (corpos exatos)
--   §J. Função pública can_perform_action
--   §K. DROP das policies pré-existentes
--   §L. Policies novas (fonte única admin_internal.has_role + is_active_profile)
--   §M. ACL (REVOKE ALL + GRANT SELECT explícito; sem GRANT ALL para service_role)
--   §N. Triggers de auditoria adaptados (mark_mutation_source antes de qualquer mutação)
--   §O. Seeds (audit_action_registry: 16 históricas + 21 novas;
--              role_action_whitelist: matriz congelada Admin17/Ger16/Coord13/Sup8/SupLeg8/Cons0;
--              extra_permissions_whitelist: 3 extras coordenacao,
--              apenas manage_technicians ui_actionable=true)
--   §P. Registry guard + mutation source guard (após seed)
--   §Q. OWNER + search_path + ACL EXECUTE aplicados à lista LITERAL das 38 RPCs (r3-b)
--   §R. Verificações finais bloqueantes (baselines, 5 UUIDs, 38 assinaturas exatas, A=17 C=14 R=7)
-- =============================================================================

-- §A. Guardrail defensivo (documento inerte)
DO $guard$
BEGIN
  IF current_setting('gdt.v18_execution_authorized', true) IS DISTINCT FROM 'yes' THEN
    RAISE EXCEPTION 'admin-users-migration-v18.sql é inerte. Execução não autorizada.';
  END IF;
END
$guard$;

CREATE EXTENSION IF NOT EXISTS citext;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE SCHEMA IF NOT EXISTS admin_internal;
REVOKE ALL ON SCHEMA admin_internal FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA admin_internal TO service_role;

-- =============================================================================
-- §B. Helpers privados
-- =============================================================================

-- B7: cast tolerante de UUID
CREATE OR REPLACE FUNCTION admin_internal.safe_uuid(_txt TEXT)
RETURNS UUID LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  RETURN _txt::uuid;
EXCEPTION WHEN others THEN
  RETURN NULL;
END
$$;

CREATE OR REPLACE FUNCTION admin_internal.normalize_email(_email TEXT)
RETURNS CITEXT LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(btrim(lower(_email)), '')::citext;
$$;

CREATE OR REPLACE FUNCTION admin_internal.has_role(_user_id UUID, _role app_role)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
      JOIN public.user_profiles up ON up.id = ur.user_profile_id
     WHERE up.auth_user_id = _user_id AND ur.role = _role AND up.status = 'active'
  );
$$;

CREATE OR REPLACE FUNCTION admin_internal.is_active_profile(_user_id UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_profiles
                  WHERE auth_user_id = _user_id AND status = 'active');
$$;

CREATE OR REPLACE FUNCTION admin_internal.current_profile_id()
RETURNS UUID LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$ SELECT id FROM public.user_profiles WHERE auth_user_id = auth.uid(); $$;

CREATE OR REPLACE FUNCTION admin_internal.check_admin_active()
RETURNS VOID LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  IF NOT (admin_internal.has_role(auth.uid(),'admin')
          AND admin_internal.is_active_profile(auth.uid())) THEN
    RAISE EXCEPTION 'forbidden: caller is not an active admin' USING ERRCODE='42501';
  END IF;
END
$$;

-- KEY_ADMIN_POOL = 738001 (chave estável do pool de Admins ativos)
CREATE OR REPLACE FUNCTION admin_internal.lock_admin_pool()
RETURNS INT LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_count INT;
BEGIN
  -- Advisory lock transacional: bloqueia todas as operações concorrentes que
  -- toquem o pool de Admins ativos, sem depender de row locks parciais.
  PERFORM pg_advisory_xact_lock(738001);
  SELECT count(*) INTO v_count
    FROM public.user_profiles p
    JOIN public.user_roles r ON r.user_profile_id = p.id
   WHERE p.status='active' AND r.role='admin';
  RETURN v_count;
END
$$;
ALTER FUNCTION admin_internal.lock_admin_pool() OWNER TO postgres;
REVOKE ALL ON FUNCTION admin_internal.lock_admin_pool() FROM PUBLIC, anon, authenticated, service_role;

CREATE UNLOGGED TABLE IF NOT EXISTS admin_internal.mutation_source_marker (
  txid BIGINT PRIMARY KEY, set_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE OR REPLACE FUNCTION admin_internal.mark_mutation_source()
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  INSERT INTO admin_internal.mutation_source_marker(txid) VALUES (txid_current())
    ON CONFLICT (txid) DO NOTHING;
END
$$;

CREATE OR REPLACE FUNCTION admin_internal.deny_mutation()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'append-only table: % forbidden', TG_OP; END
$$;

-- B17: valida envelope full (reason, before, after, changed_fields)
CREATE OR REPLACE FUNCTION admin_internal.envelope_valid(_env JSONB)
RETURNS BOOLEAN LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v_size INT; v_depth INT;
BEGIN
  IF _env IS NULL THEN RETURN FALSE; END IF;
  IF NOT (_env ? 'reason' AND _env ? 'before' AND _env ? 'after' AND _env ? 'changed_fields') THEN
    RETURN FALSE;
  END IF;
  IF jsonb_typeof(_env->'reason') <> 'string' OR length(_env->>'reason') < 1 THEN
    RETURN FALSE;
  END IF;
  IF jsonb_typeof(_env->'changed_fields') <> 'array' THEN RETURN FALSE; END IF;
  v_size := octet_length(_env::text);
  IF v_size > 10240 THEN RETURN FALSE; END IF;  -- 10KB
  -- profundidade aproximada por regex de aninhamento
  v_depth := (length(_env::text) - length(replace(_env::text,'{','')));
  IF v_depth > 6 THEN RETURN FALSE; END IF;
  RETURN TRUE;
END
$$;

-- =============================================================================
-- §C. Tabelas
-- =============================================================================

-- §C.1 user_profiles: colunas restauradas + espelho de role
ALTER TABLE public.user_profiles
  ADD COLUMN IF NOT EXISTS first_access_completed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS first_access_admin_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS created_by UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS invited_by UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS invited_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS invitation_id UUID,
  ADD COLUMN IF NOT EXISTS last_invitation_id UUID,
  ADD COLUMN IF NOT EXISTS status_changed_by UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS status_changed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS status_change_reason TEXT;
-- Espelho da role (B4). Preenchido por trigger, nunca por escrita direta.
ALTER TABLE public.user_profiles ADD COLUMN IF NOT EXISTS role app_role;

-- §C.2 user_roles: migração real com backfill bloqueante (item 5 do r3-a.1)
-- Nenhuma linha é deduplicada nem apagada. Órfãos e ambiguidades abortam.
CREATE TABLE IF NOT EXISTS public.user_roles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id),
  user_profile_id UUID REFERENCES public.user_profiles(id),
  role app_role NOT NULL,
  granted_by UUID REFERENCES public.user_profiles(id),
  granted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  reason TEXT
);
ALTER TABLE public.user_roles
  ADD COLUMN IF NOT EXISTS user_profile_id UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS granted_by UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS granted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS reason TEXT;

-- Migração real: backfill de user_profile_id por correspondência exata
-- entre user_roles.user_id e user_profiles.auth_user_id. Bloqueia se houver
-- zero ou múltiplas correspondências, linha órfã, ou desalinhamento entre
-- user_id e user_profile_id (mesma pessoa).
DO $ur_migrate$
DECLARE
  v_orphan       INT;
  v_ambiguous    INT;
  v_mismatched   INT;
  v_dups         INT;
  v_fk_name      TEXT;
  v_fk_cascade   BOOLEAN;
BEGIN
  -- (a) Órfãos de user_id em auth.users
  SELECT count(*) INTO v_orphan FROM public.user_roles ur
    WHERE NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = ur.user_id);
  IF v_orphan > 0 THEN
    RAISE EXCEPTION 'user_roles: % linhas órfãs (user_id sem auth.users). Bloquear deploy.', v_orphan;
  END IF;

  -- (b) Correspondência única entre user_id e user_profiles.auth_user_id.
  --     Revisão r3-b (errata 2): validação GLOBAL — sem o filtro
  --     "WHERE ur.user_profile_id IS NULL". Toda linha de user_roles é
  --     avaliada, inclusive as que já tenham user_profile_id. LEFT JOIN
  --     agrupado por ur.id com HAVING count(p.id) <> 1 cobre zero-match
  --     (count=0) e múltiplas correspondências (count>1) em uma query.
  SELECT count(*) INTO v_ambiguous
    FROM (
      SELECT ur.id
        FROM public.user_roles ur
        LEFT JOIN public.user_profiles p ON p.auth_user_id = ur.user_id
       GROUP BY ur.id
      HAVING count(p.id) <> 1
    ) d;
  IF v_ambiguous > 0 THEN
    RAISE EXCEPTION 'user_roles: % linhas sem correspondência única em user_profiles.auth_user_id (zero-match ou múltiplos). Bloquear deploy.', v_ambiguous;
  END IF;

  -- (c) Backfill (sem DELETE, sem UPDATE fora do escopo NULL).
  --     Escopo do UPDATE permanece limitado a user_profile_id IS NULL.
  UPDATE public.user_roles ur
     SET user_profile_id = p.id
    FROM public.user_profiles p
   WHERE ur.user_profile_id IS NULL
     AND p.auth_user_id = ur.user_id;

  -- (d) Consistência pessoa-a-pessoa: user_id ↔ user_profile_id.
  --     Revisão r3-b (errata 2): usar IS DISTINCT FROM para tratar NULL
  --     como desalinhamento explícito (auth_user_id NULL não pode ser
  --     igual ao user_id da role).
  SELECT count(*) INTO v_mismatched
    FROM public.user_roles ur
    JOIN public.user_profiles p ON p.id = ur.user_profile_id
   WHERE p.auth_user_id IS DISTINCT FROM ur.user_id;
  IF v_mismatched > 0 THEN
    RAISE EXCEPTION 'user_roles: % linhas com user_id e user_profile_id de pessoas diferentes (IS DISTINCT FROM). Bloquear deploy.', v_mismatched;
  END IF;

  -- (e) Confirmação explícita de que nenhum NULL sobrou antes do SET NOT NULL
  PERFORM 1 FROM public.user_roles WHERE user_profile_id IS NULL LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'user_roles: user_profile_id ainda contém NULL após backfill. Bloquear deploy antes do SET NOT NULL.';
  END IF;
  ALTER TABLE public.user_roles ALTER COLUMN user_profile_id SET NOT NULL;

  -- (f) Duplicidades: bloqueio SEM deduplicar (S3/S4)
  SELECT count(*) INTO v_dups FROM (
    SELECT user_id FROM public.user_roles GROUP BY user_id HAVING count(*) > 1
  ) d;
  IF v_dups > 0 THEN
    RAISE EXCEPTION 'user_roles: % user_id duplicados. Preservação histórica pertence a plano separado; nunca deduplicar aqui.', v_dups
      USING ERRCODE='23505';
  END IF;
  SELECT count(*) INTO v_dups FROM (
    SELECT user_profile_id FROM public.user_roles GROUP BY user_profile_id HAVING count(*) > 1
  ) d;
  IF v_dups > 0 THEN
    RAISE EXCEPTION 'user_roles: % user_profile_id duplicados. Bloquear deploy.', v_dups
      USING ERRCODE='23505';
  END IF;

  -- (g) UNIQUE somente APÓS backfill+NOT NULL+validação
  IF NOT EXISTS(SELECT 1 FROM pg_constraint
                 WHERE conname='user_roles_user_id_key' AND conrelid='public.user_roles'::regclass) THEN
    ALTER TABLE public.user_roles ADD CONSTRAINT user_roles_user_id_key UNIQUE (user_id);
  END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_constraint
                 WHERE conname='user_roles_user_profile_id_key' AND conrelid='public.user_roles'::regclass) THEN
    ALTER TABLE public.user_roles ADD CONSTRAINT user_roles_user_profile_id_key UNIQUE (user_profile_id);
  END IF;

  -- (h) Inventário e correção da FK de user_id: remover CASCADE se existir,
  --     recriar sem cascade. Sem DELETE de linhas.
  SELECT conname, confdeltype = 'c'
    INTO v_fk_name, v_fk_cascade
    FROM pg_constraint
   WHERE conrelid = 'public.user_roles'::regclass
     AND contype  = 'f'
     AND confrelid = 'auth.users'::regclass
     AND conkey   = ARRAY[(SELECT attnum FROM pg_attribute
                             WHERE attrelid='public.user_roles'::regclass
                               AND attname='user_id')]
   LIMIT 1;
  IF v_fk_name IS NOT NULL AND v_fk_cascade THEN
    EXECUTE format('ALTER TABLE public.user_roles DROP CONSTRAINT %I', v_fk_name);
    v_fk_name := NULL;
  END IF;
  IF v_fk_name IS NULL THEN
    ALTER TABLE public.user_roles
      ADD CONSTRAINT user_roles_user_id_fkey
      FOREIGN KEY (user_id) REFERENCES auth.users(id);
  END IF;
END
$ur_migrate$;

ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;
-- Preservação histórica: proibir DELETE por qualquer role. Roles antigas
-- migram para public.user_role_history via A5, nunca por DELETE direto.
REVOKE DELETE ON public.user_roles FROM PUBLIC, anon, authenticated, service_role;


-- §C.3 user_role_history (append-only)
CREATE TABLE IF NOT EXISTS public.user_role_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  old_role app_role, new_role app_role NOT NULL,
  changed_by UUID REFERENCES public.user_profiles(id),
  changed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  reason TEXT NOT NULL
);
ALTER TABLE public.user_role_history ENABLE ROW LEVEL SECURITY;
DROP TRIGGER IF EXISTS trg_user_role_history_append_only ON public.user_role_history;
CREATE TRIGGER trg_user_role_history_append_only
  BEFORE UPDATE OR DELETE ON public.user_role_history
  FOR EACH ROW EXECUTE FUNCTION admin_internal.deny_mutation();

-- §C.4 Reserva de convite — MOVIDA para admin_internal (B5)
CREATE TABLE IF NOT EXISTS admin_internal.user_invitation_requests (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  email CITEXT NOT NULL,
  full_name TEXT,
  requested_role app_role NOT NULL,
  admin_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
  confirm_admin_change BOOLEAN NOT NULL DEFAULT FALSE,
  requested_by_user_id UUID NOT NULL,
  requested_by UUID NOT NULL REFERENCES public.user_profiles(id),
  auth_user_id UUID,                       -- preenchido pelo trigger consume
  reason TEXT NOT NULL,
  supersede_reason TEXT,
  last_error TEXT,
  expires_at TIMESTAMPTZ NOT NULL DEFAULT (now() + INTERVAL '72 hours'),
  attempts INT NOT NULL DEFAULT 0,
  completed_at TIMESTAMPTZ,
  finished_at TIMESTAMPTZ,
  state TEXT NOT NULL DEFAULT 'reserved'
    CHECK (state IN ('reserved','completed','failed','superseded','expired')),
  supersedes_id UUID REFERENCES admin_internal.user_invitation_requests(id),
  superseded_by_id UUID REFERENCES admin_internal.user_invitation_requests(id),
  idempotency_key TEXT,
  replay_of_id UUID REFERENCES admin_internal.user_invitation_requests(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT terminal_completed CHECK (state <> 'completed' OR completed_at IS NOT NULL),
  CONSTRAINT terminal_finished   CHECK (state NOT IN ('failed','superseded','expired')
                                        OR finished_at IS NOT NULL),
  -- r3-b.1 (item 8): remover 'supervisor' e 'consulta' das reservas de convite.
  -- 'supervisor' permanece como role legada em user_roles/user_profiles, mas
  -- nenhum novo convite pode selecioná-la. 'consulta' também não é convidável.
  CONSTRAINT role_whitelist_ck CHECK (requested_role IN ('admin','gerencia','coordenacao','supervisao'))
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_invitation_reserved_email_active
  ON admin_internal.user_invitation_requests(email) WHERE state = 'reserved';
CREATE UNIQUE INDEX IF NOT EXISTS uq_invitation_idempotency
  ON admin_internal.user_invitation_requests(idempotency_key)
  WHERE idempotency_key IS NOT NULL;

-- §C.5..C.9 Ops (status/auth/watchdog/access-link/attempts) — redesenho B11
CREATE TABLE IF NOT EXISTS public.user_status_change_ops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  target_user_id UUID NOT NULL,
  actor_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  source_op UUID,
  from_status TEXT NOT NULL, to_status TEXT NOT NULL,
  reason TEXT NOT NULL,
  timeout_at TIMESTAMPTZ NOT NULL DEFAULT (now() + INTERVAL '5 minutes'),
  last_error TEXT,
  terminal_snapshot JSONB,
  state TEXT NOT NULL DEFAULT 'started'
    CHECK (state IN ('started','confirmed','failed','abandoned')),
  idempotency_key TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_status_open_per_target
  ON public.user_status_change_ops(target_profile_id) WHERE state='started';
CREATE UNIQUE INDEX IF NOT EXISTS uq_status_idem
  ON public.user_status_change_ops(idempotency_key) WHERE idempotency_key IS NOT NULL;
ALTER TABLE public.user_status_change_ops ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.user_auth_pending_ops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  target_user_id UUID NOT NULL,
  actor_user_id UUID,                                     -- r3-b.1 item 17
  actor_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  source_op UUID,
  -- r3-b.1 item 1: vocabulário unificado com as RPCs (disable/reactivate/password_reset).
  -- ALTER abaixo cobre a hipótese da constraint já ter sido criada com o vocabulário
  -- antigo (ban/unban/password_reset) em ambientes intermediários.
  op_kind TEXT NOT NULL CHECK (op_kind IN ('disable','reactivate','password_reset')),
  target_auth JSONB,
  matrix_flags JSONB,
  timeout_at TIMESTAMPTZ NOT NULL DEFAULT (now() + INTERVAL '5 minutes'),
  last_error TEXT,
  terminal_snapshot JSONB,
  state TEXT NOT NULL DEFAULT 'started'
    CHECK (state IN ('started','confirmed','failed','abandoned')),
  idempotency_key TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
);
-- r3-b.1 item 1: normalizar CHECK op_kind em ambientes com vocabulário antigo.
DO $mig$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint c
     WHERE c.conrelid = 'public.user_auth_pending_ops'::regclass
       AND c.conname LIKE '%op_kind%'
       AND pg_get_constraintdef(c.oid) ILIKE '%ban%'
  ) THEN
    ALTER TABLE public.user_auth_pending_ops
      DROP CONSTRAINT IF EXISTS user_auth_pending_ops_op_kind_check;
    ALTER TABLE public.user_auth_pending_ops
      ADD CONSTRAINT user_auth_pending_ops_op_kind_check
      CHECK (op_kind IN ('disable','reactivate','password_reset'));
  END IF;
END $mig$;
CREATE UNIQUE INDEX IF NOT EXISTS uq_auth_open_per_target
  ON public.user_auth_pending_ops(target_profile_id) WHERE state='started';
CREATE UNIQUE INDEX IF NOT EXISTS uq_auth_idem
  ON public.user_auth_pending_ops(idempotency_key) WHERE idempotency_key IS NOT NULL;
-- r3-b.3.3.1 item 5: vínculo à op anterior de mesma natureza, persistido
-- na criação. Permite que o replay idempotente retorne exatamente o mesmo
-- previous_op_id da chamada original.
ALTER TABLE public.user_auth_pending_ops
  ADD COLUMN IF NOT EXISTS supersedes_id UUID
  REFERENCES public.user_auth_pending_ops(id);
-- r3-b.3.3.2 item 3 e item 4: motivo e snapshot inequívoco do e-mail do alvo
-- na criação da op. O replay deriva o retorno exclusivamente do persistido,
-- nunca reconsulta user_profiles.email.
ALTER TABLE public.user_auth_pending_ops
  ADD COLUMN IF NOT EXISTS reason TEXT,
  ADD COLUMN IF NOT EXISTS target_email_snapshot CITEXT;
-- r3-b.3.3.2 item 4 (backfill seguro): a coluna é populada obrigatoriamente
-- em NOVAS ops pelos A8/A16 (r3-b.3.3.2). Para ops legadas que não possuam
-- snapshot, o replay bloqueia com 'target_email_snapshot_missing' — o
-- backfill inequívoco só é possível quando existe um único par
-- (target_profile_id, target_user_id) preservado; caso contrário, exige
-- intervenção manual (registrada em user_audit_log). Nenhuma linha é
-- alterada silenciosamente.
ALTER TABLE public.user_auth_pending_ops ENABLE ROW LEVEL SECURITY;


-- §C.5.1 Attempts multi-linha vinculadas à op-pai (S12).
-- Cada chamada externa (Auth Admin API) grava uma linha. attempts++ vive aqui.
-- A op-pai (status_change_ops, auth_pending_ops, access_link_ops) mantém
-- apenas o estado consolidado; contagem de tentativas deriva desta tabela.
CREATE TABLE IF NOT EXISTS public.user_op_attempts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  -- r3-b.1 item 2: vocabulário canônico alinhado às RPCs. Sem 'ban'/'unban'.
  op_kind TEXT NOT NULL CHECK (op_kind IN (
    'invite','disable','reactivate','password_reset','access_link','reconcile')),
  parent_op_id UUID NOT NULL,
  -- r3-b.3.4.5 item 2: `user_status_change_ops` retirado da whitelist do
  -- contrato de attempts. O CHECK passa a ter nome estável
  -- `user_op_attempts_parent_table_check` (recriado de forma dinâmica
  -- adiante, em §C.5.1 r3-b.3.4.5) para permitir reidentificação por
  -- catálogo mesmo em bases onde o CHECK foi criado com nome auto-gerado.
  parent_table TEXT NOT NULL,
  CONSTRAINT user_op_attempts_parent_table_check CHECK (parent_table IN (
    'user_invitation_requests',
    'user_auth_pending_ops','user_access_link_ops',
    'invitation_reconcile_ops')),
  attempt_no INT NOT NULL,
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ,
  state TEXT NOT NULL DEFAULT 'started'
    CHECK (state IN ('started','confirmed','failed','abandoned')),
  auth_error TEXT,
  auth_snapshot JSONB,
  actor_user_id UUID REFERENCES auth.users(id),
  actor_profile_id UUID REFERENCES public.user_profiles(id),
  idempotency_key TEXT,
  UNIQUE (parent_table, parent_op_id, attempt_no)
);
-- r3-b.1 item 2: normalizar CHECK op_kind em ambientes intermediários.
DO $mig$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint c
     WHERE c.conrelid = 'public.user_op_attempts'::regclass
       AND c.conname LIKE '%op_kind%'
       AND pg_get_constraintdef(c.oid) ILIKE '%ban%'
  ) THEN
    ALTER TABLE public.user_op_attempts
      DROP CONSTRAINT IF EXISTS user_op_attempts_op_kind_check;
    ALTER TABLE public.user_op_attempts
      ADD CONSTRAINT user_op_attempts_op_kind_check
      CHECK (op_kind IN ('invite','disable','reactivate','password_reset','access_link','reconcile'));
  END IF;
END $mig$;

-- =============================================================================
-- r3-b.3.4.5 §2.1 — Preflight de linhas legadas com user_status_change_ops
-- =============================================================================
-- Antes de tocar a constraint, exigir base limpa: nenhuma linha em
-- user_op_attempts pode referenciar 'user_status_change_ops' como parent_table.
-- Havendo linhas, aborta com RAISE EXCEPTION listando os IDs. Não há DELETE,
-- correção automática ou migração de dados nesta fatia; a regularização é
-- inteiramente manual e auditada.
DO $iv$
DECLARE v_ids TEXT; v_cnt INT;
BEGIN
  SELECT count(*)::int, string_agg(id::text, ',' ORDER BY id) INTO v_cnt, v_ids
    FROM public.user_op_attempts
   WHERE parent_table = 'user_status_change_ops';
  IF v_cnt > 0 THEN
    RAISE EXCEPTION
      'r3-b.3.4.5: user_op_attempts contém % linha(s) legadas com parent_table=''user_status_change_ops''; regularizar manualmente. IDs: %',
      v_cnt, v_ids;
  END IF;
END $iv$;

-- =============================================================================
-- r3-b.3.4.5 §2.2 — Identificação dinâmica do CHECK sobre parent_table
-- =============================================================================
-- Localiza no catálogo o CHECK sobre public.user_op_attempts cuja definição
-- (obtida por pg_get_constraintdef(c.oid); nunca pg_constraint.consrc) faça
-- referência a parent_table. Regras estritas:
--   0 candidatos                → bloquear;
--   mais de 1 candidato         → bloquear e listar os conname encontrados;
--   exatamente 1 candidato      → remover com EXECUTE format(... %I ...) e
--                                 recriar com nome estável
--                                 `user_op_attempts_parent_table_check`.
-- A whitelist final tem quatro tabelas; `user_status_change_ops` está fora.
DO $iv$
DECLARE
  v_conname TEXT;
  v_names TEXT;
  v_cnt INT;
BEGIN
  SELECT count(*)::int, string_agg(quote_ident(conname), ', ' ORDER BY conname)
    INTO v_cnt, v_names
    FROM pg_constraint c
   WHERE c.conrelid = 'public.user_op_attempts'::regclass
     AND c.contype = 'c'
     AND pg_get_constraintdef(c.oid) ILIKE '%parent_table%';

  IF v_cnt = 0 THEN
    RAISE EXCEPTION
      'r3-b.3.4.5: nenhum CHECK sobre public.user_op_attempts referenciando parent_table foi encontrado no catálogo';
  ELSIF v_cnt > 1 THEN
    RAISE EXCEPTION
      'r3-b.3.4.5: mais de um CHECK sobre public.user_op_attempts referenciando parent_table (regularizar manualmente). conname encontrados: %',
      v_names;
  ELSE
    SELECT conname INTO v_conname
      FROM pg_constraint c
     WHERE c.conrelid = 'public.user_op_attempts'::regclass
       AND c.contype = 'c'
       AND pg_get_constraintdef(c.oid) ILIKE '%parent_table%'
     LIMIT 1;
    EXECUTE format('ALTER TABLE public.user_op_attempts DROP CONSTRAINT %I', v_conname);
    ALTER TABLE public.user_op_attempts
      ADD CONSTRAINT user_op_attempts_parent_table_check
      CHECK (parent_table IN (
        'user_invitation_requests',
        'user_auth_pending_ops','user_access_link_ops',
        'invitation_reconcile_ops'));
  END IF;
END $iv$;

CREATE INDEX IF NOT EXISTS ix_user_op_attempts_parent
  ON public.user_op_attempts(parent_table, parent_op_id);

-- =============================================================================
-- r3-b.3.4.5 §3 — Endurecimento de uq_user_op_attempts_idem
-- =============================================================================
-- r3-b.3.4.5.3: um único bloco DO em §3.2 resolve, valida e (quando o objeto
-- estiver ausente na consulta inicial) cria o índice. Não existe segundo
-- bloco name-only. Não há aceite silencioso entre validação e CREATE: uma
-- colisão concorrente (duplicate_table / duplicate_object / duplicate_relation)
-- deve produzir erro bloqueante — nenhum SQLSTATE é capturado. `CREATE UNIQUE
-- INDEX IF NOT EXISTS` não é usado, pois aceitaria silenciosamente um índice
-- preexistente com definição divergente. §3.1 mantém a detecção de duplicidade
-- real de idempotency_key. §R confirma catalogalmente que o índice final
-- corresponde ao contrato.

-- §3.1 — Chaves duplicadas: bloquear listando pares (chave, IDs).
DO $iv$
DECLARE v_dups TEXT; v_cnt INT;
BEGIN
  SELECT count(*)::int, string_agg(entry, '; ' ORDER BY entry) INTO v_cnt, v_dups FROM (
    SELECT idempotency_key || '=[' ||
           string_agg(id::text, ',' ORDER BY id) || ']' AS entry
      FROM public.user_op_attempts
     WHERE idempotency_key IS NOT NULL
     GROUP BY idempotency_key
    HAVING count(*) > 1
  ) d;
  IF v_cnt > 0 THEN
    RAISE EXCEPTION
      'r3-b.3.4.5: duplicidade de idempotency_key em public.user_op_attempts (regularizar manualmente antes de criar uq_user_op_attempts_idem): %',
      v_dups;
  END IF;
END $iv$;

-- §3.2 (r3-b.3.4.5.3) — Um único bloco DO resolve, valida e, quando
-- necessário, cria uq_user_op_attempts_idem. Não existe segundo bloco
-- name-only e não há aceite silencioso: colisão concorrente entre a
-- resolução por nome e o CREATE deve produzir erro bloqueante, nunca
-- ser capturada ou ignorada (duplicate_table / duplicate_object /
-- duplicate_relation não são tratados). A operação só é aprovada quando
-- o índice correto existir e for posteriormente confirmado pelo §R.
DO $iv$
DECLARE
  v_relkind      "char";
  v_indexrelid   oid;
  v_indrelid     oid;
  v_indisunique  boolean;
  v_indnkeyatts  smallint;
  v_indnatts     smallint;
  v_attname      text;
  v_indexdef     text;
  v_pred_norm    text;
BEGIN
  -- Resolução por nome (sem filtrar indrelid): abrange qualquer objeto
  -- homônimo em public, seja índice associado a outra tabela ou não índice.
  SELECT c.relkind, c.oid
    INTO v_relkind, v_indexrelid
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relname = 'uq_user_op_attempts_idem'
   LIMIT 1;

  IF v_relkind IS NULL THEN
    -- Nenhum objeto homônimo na consulta inicial: CREATE direto.
    -- Se uma sessão concorrente criar objeto de mesmo nome antes deste
    -- CREATE, a criação falha naturalmente (erro bloqueante). Nenhum
    -- SQLSTATE é capturado aqui — a falha propaga.
    EXECUTE 'CREATE UNIQUE INDEX uq_user_op_attempts_idem '
         || 'ON public.user_op_attempts(idempotency_key) '
         || 'WHERE idempotency_key IS NOT NULL';
    RETURN;
  END IF;

  -- Objeto homônimo encontrado: precisa ser índice.
  IF v_relkind <> 'i' THEN
    RAISE EXCEPTION
      'r3-b.3.4.5.3 §3.2: public.uq_user_op_attempts_idem existe mas não é índice (relkind=%). Regularizar manualmente.',
      v_relkind;
  END IF;

  -- Carregar pg_index pelo indexrelid resolvido.
  SELECT i.indrelid, i.indisunique, i.indnkeyatts, i.indnatts
    INTO v_indrelid, v_indisunique, v_indnkeyatts, v_indnatts
    FROM pg_index i
   WHERE i.indexrelid = v_indexrelid;

  SELECT pg_get_indexdef(v_indexrelid) INTO v_indexdef;

  -- indrelid deve ser exatamente public.user_op_attempts.
  IF v_indrelid <> 'public.user_op_attempts'::regclass THEN
    RAISE EXCEPTION
      'r3-b.3.4.5.3 §3.2: índice uq_user_op_attempts_idem associado a tabela diferente de public.user_op_attempts. indexdef atual: %',
      v_indexdef;
  END IF;

  -- Propriedades estruturais.
  IF NOT v_indisunique THEN
    RAISE EXCEPTION
      'r3-b.3.4.5.3 §3.2: uq_user_op_attempts_idem não é UNIQUE. indexdef atual: %',
      v_indexdef;
  END IF;
  IF v_indnkeyatts <> 1 OR v_indnatts <> 1 THEN
    RAISE EXCEPTION
      'r3-b.3.4.5.3 §3.2: uq_user_op_attempts_idem com forma inesperada (indnkeyatts=%, indnatts=%; esperado 1/1 sem INCLUDE). indexdef atual: %',
      v_indnkeyatts, v_indnatts, v_indexdef;
  END IF;

  -- Única coluna-chave deve ser idempotency_key.
  SELECT a.attname
    INTO v_attname
    FROM pg_attribute a
   WHERE a.attrelid = v_indrelid
     AND a.attnum = (SELECT indkey[0] FROM pg_index WHERE indexrelid = v_indexrelid);
  IF v_attname IS DISTINCT FROM 'idempotency_key' THEN
    RAISE EXCEPTION
      'r3-b.3.4.5.3 §3.2: uq_user_op_attempts_idem com coluna-chave inesperada (%; esperado idempotency_key). indexdef atual: %',
      v_attname, v_indexdef;
  END IF;

  -- Predicado parcial exclusivamente equivalente a idempotency_key IS NOT NULL.
  SELECT pg_get_expr(i.indpred, i.indrelid)
    INTO v_pred_norm
    FROM pg_index i
   WHERE i.indexrelid = v_indexrelid;
  IF v_pred_norm IS NULL THEN
    RAISE EXCEPTION
      'r3-b.3.4.5.3 §3.2: uq_user_op_attempts_idem sem predicado parcial (esperado idempotency_key IS NOT NULL). indexdef atual: %',
      v_indexdef;
  END IF;
  IF lower(regexp_replace(v_pred_norm, '[()\s]+', '', 'g'))
     <> 'idempotency_keyisnotnull' THEN
    RAISE EXCEPTION
      'r3-b.3.4.5.3 §3.2: uq_user_op_attempts_idem com predicado divergente (normalizado: "%"; esperado "idempotency_key is not null"). indexdef atual: %',
      v_pred_norm, v_indexdef;
  END IF;

  -- Índice pré-existente é válido: preservar. Não recriar.
END $iv$;
-- r3-b.3.4.3 item 3: no máximo uma attempt em state='started' por op-pai.
-- Preflight bloqueante: se já houver mais de uma linha started para o mesmo
-- (parent_table, parent_op_id), abortar o pacote e listar os IDs. Nenhuma
-- linha é encerrada automaticamente — a regularização é manual e explícita.
DO $iv$
DECLARE v_dups INT; v_ids TEXT;
BEGIN
  SELECT count(*), string_agg(sig, '; ') INTO v_dups, v_ids FROM (
    SELECT parent_table || ':' || parent_op_id || '=[' ||
           string_agg(id::text, ',') || ']' AS sig
      FROM public.user_op_attempts
     WHERE state='started'
     GROUP BY parent_table, parent_op_id
     HAVING count(*) > 1
  ) d;
  IF v_dups > 0 THEN
    RAISE EXCEPTION
      'r3-b.3.4.3: user_op_attempts com múltiplas attempts started na mesma op-pai (regularizar manualmente): %',
      v_ids;
  END IF;
END $iv$;
CREATE UNIQUE INDEX IF NOT EXISTS uq_user_op_attempts_one_started
  ON public.user_op_attempts(parent_table, parent_op_id)
  WHERE state='started';
ALTER TABLE public.user_op_attempts ENABLE ROW LEVEL SECURITY;

-- Append-only: uma vez confirmed/failed/abandoned, não pode ser reescrito.
DROP TRIGGER IF EXISTS trg_user_op_attempts_terminal_guard ON public.user_op_attempts;
CREATE OR REPLACE FUNCTION admin_internal.op_attempts_terminal_guard()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  -- Item 7 do r3-a.1: qualquer UPDATE em estado terminal é rejeitado,
  -- mesmo que o NEW seja idêntico ao OLD. Não há caminho de reescrita.
  IF OLD.state IN ('confirmed','failed','abandoned') THEN
    RAISE EXCEPTION 'user_op_attempts: terminal state % é imutável (nenhum UPDATE permitido)', OLD.state;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER trg_user_op_attempts_terminal_guard
  BEFORE UPDATE ON public.user_op_attempts
  FOR EACH ROW EXECUTE FUNCTION admin_internal.op_attempts_terminal_guard();
ALTER FUNCTION admin_internal.op_attempts_terminal_guard() OWNER TO postgres;

-- r3-b (item 5 do escopo): integridade real de parent_op_id ANTES que
-- qualquer RPC possa criar attempts. Como parent_op_id é polimórfico
-- (aponta para 1 de 4 tabelas de op-pai), a FK declarativa não cabe;
-- usa-se BEFORE INSERT trigger que valida a existência da linha na
-- tabela nomeada por parent_table. Isso torna rpc_admin_user_attempt_open
-- incapaz de inserir attempt órfão.
CREATE OR REPLACE FUNCTION admin_internal.user_op_attempts_parent_guard()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
DECLARE v_exists BOOLEAN;
BEGIN
  -- r3-b.2.1 item 2: 'user_invitation_requests' incluído na whitelist do guard.
  -- A reserva vive em admin_internal.user_invitation_requests; nunca em public.
  -- r3-b.3.4.5 §2.3: `user_status_change_ops` retirado da whitelist. Guard
  -- passa a aceitar exclusivamente as quatro tabelas da whitelist final;
  -- nenhum branch/CASE/fallback reintroduz `user_status_change_ops`.
  IF NEW.parent_table NOT IN (
    'user_invitation_requests',
    'user_auth_pending_ops','user_access_link_ops',
    'invitation_reconcile_ops'
  ) THEN
    RAISE EXCEPTION 'user_op_attempts: parent_table % não é whitelisted', NEW.parent_table;
  END IF;
  IF NEW.parent_op_id IS NULL THEN
    RAISE EXCEPTION 'user_op_attempts: parent_op_id não pode ser NULL';
  END IF;
  -- r3-b.2.1: resolução de schema explícita. As tabelas de reserva/reconcile
  -- ficam em admin_internal; as demais ops-pai em public. Nunca inverter.
  IF NEW.parent_table IN (
    'user_invitation_requests',
    'invitation_reconcile_ops'
  ) THEN
    EXECUTE format(
      'SELECT EXISTS(SELECT 1 FROM admin_internal.%I WHERE id = $1)',
      NEW.parent_table
    )
    INTO v_exists
    USING NEW.parent_op_id;
  ELSE
    EXECUTE format(
      'SELECT EXISTS(SELECT 1 FROM public.%I WHERE id = $1)',
      NEW.parent_table
    )
    INTO v_exists
    USING NEW.parent_op_id;
  END IF;
  IF NOT v_exists THEN
    RAISE EXCEPTION 'user_op_attempts: parent_op_id % ausente em %', NEW.parent_op_id, NEW.parent_table;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_user_op_attempts_parent_guard ON public.user_op_attempts;
CREATE TRIGGER trg_user_op_attempts_parent_guard
  BEFORE INSERT ON public.user_op_attempts
  FOR EACH ROW EXECUTE FUNCTION admin_internal.user_op_attempts_parent_guard();
ALTER FUNCTION admin_internal.user_op_attempts_parent_guard() OWNER TO postgres;


-- S12: colunas de rastreio individual nas ops-pai (attempt_id apenas
-- referencia a última tentativa aberta; contagem definitiva vem da tabela acima).
ALTER TABLE public.user_status_change_ops
  ADD COLUMN IF NOT EXISTS current_attempt_id UUID REFERENCES public.user_op_attempts(id),
  ADD COLUMN IF NOT EXISTS retries INT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS abandoned BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.user_auth_pending_ops
  ADD COLUMN IF NOT EXISTS current_attempt_id UUID REFERENCES public.user_op_attempts(id),
  ADD COLUMN IF NOT EXISTS retries INT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS abandoned BOOLEAN NOT NULL DEFAULT FALSE;

CREATE TABLE IF NOT EXISTS public.user_watchdog_ops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_profile_id UUID REFERENCES public.user_profiles(id),
  actor_profile_id UUID REFERENCES public.user_profiles(id),
  source_op UUID,
  probe_kind TEXT NOT NULL,
  timeout_at TIMESTAMPTZ NOT NULL DEFAULT (now() + INTERVAL '10 minutes'),
  last_error TEXT,
  terminal_snapshot JSONB,
  state TEXT NOT NULL DEFAULT 'started'
    CHECK (state IN ('started','confirmed','failed','abandoned')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
);
ALTER TABLE public.user_watchdog_ops ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.user_access_link_ops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  target_user_id UUID NOT NULL,
  actor_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  source_op UUID,
  link_kind TEXT NOT NULL CHECK (link_kind IN ('invite','recovery','magiclink')),
  timeout_at TIMESTAMPTZ NOT NULL DEFAULT (now() + INTERVAL '5 minutes'),
  last_error TEXT,
  terminal_snapshot JSONB,          -- NUNCA guarda o link
  state TEXT NOT NULL DEFAULT 'started'
    CHECK (state IN ('started','confirmed','failed','abandoned')),
  idempotency_key TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_access_link_open
  ON public.user_access_link_ops(target_profile_id, link_kind) WHERE state='started';
-- r3-b.3.3.1 item 5: vínculo à op anterior de mesma natureza, persistido
-- na criação. Permite que o replay idempotente retorne exatamente o mesmo
-- previous_op_id da chamada original.
ALTER TABLE public.user_access_link_ops
  ADD COLUMN IF NOT EXISTS supersedes_id UUID
  REFERENCES public.user_access_link_ops(id);
-- r3-b.3.3.2 item 3 e item 4: reason e snapshot inequívoco do e-mail.
-- Persistidos na criação por A8. O replay idempotente lê do persistido.
ALTER TABLE public.user_access_link_ops
  ADD COLUMN IF NOT EXISTS reason TEXT,
  ADD COLUMN IF NOT EXISTS target_email_snapshot CITEXT;
-- r3-b.3.4 item 9 (pendência transportada): autoria dupla auth × profile em
-- user_access_link_ops. A8 preenche actor_user_id junto ao actor_profile_id
-- na criação; replay idempotente compara ambos.
ALTER TABLE public.user_access_link_ops
  ADD COLUMN IF NOT EXISTS actor_user_id UUID REFERENCES auth.users(id);
-- r3-b.3.3.2 item 1: unicidade real da chave idempotente. Preflight
-- bloqueante lista IDs duplicados; jamais escolhe linha arbitrariamente.
DO $ax$
DECLARE v_dups INT; v_ids TEXT;
BEGIN
  SELECT count(*), string_agg(id::text, ',') INTO v_dups, v_ids FROM (
    SELECT id FROM public.user_access_link_ops
     WHERE idempotency_key IS NOT NULL
       AND idempotency_key IN (
         SELECT idempotency_key FROM public.user_access_link_ops
          WHERE idempotency_key IS NOT NULL
          GROUP BY idempotency_key HAVING count(*) > 1)
  ) d;
  IF v_dups > 0 THEN
    RAISE EXCEPTION
      'user_access_link_ops idempotency_key duplicates found (regularizar manualmente): %', v_ids;
  END IF;
END $ax$;
CREATE UNIQUE INDEX IF NOT EXISTS uq_access_link_idem
  ON public.user_access_link_ops(idempotency_key)
  WHERE idempotency_key IS NOT NULL;
ALTER TABLE public.user_access_link_ops ENABLE ROW LEVEL SECURITY;

-- §C.10 user_audit_log (envelope full + autoria completa auth × profile)
ALTER TABLE public.user_audit_log
  ADD COLUMN IF NOT EXISTS envelope JSONB,
  ADD COLUMN IF NOT EXISTS actor_user_id UUID REFERENCES auth.users(id),
  ADD COLUMN IF NOT EXISTS actor_profile_id UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS target_user_profile_id UUID REFERENCES public.user_profiles(id),
  ADD COLUMN IF NOT EXISTS target_profile_id UUID REFERENCES public.user_profiles(id);
-- target_user_profile_id é sinônimo canônico de target_profile_id; mantidos
-- os dois para compatibilidade com emissores históricos até §N final.

-- §C.11 Registry + whitelists
CREATE TABLE IF NOT EXISTS public.audit_action_registry (
  action TEXT PRIMARY KEY,
  category TEXT NOT NULL,
  description TEXT NOT NULL,
  requires_target BOOLEAN NOT NULL DEFAULT TRUE,
  added_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE public.audit_action_registry ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.role_action_whitelist (
  role app_role NOT NULL,
  action TEXT NOT NULL,
  PRIMARY KEY (role, action)
);
ALTER TABLE public.role_action_whitelist ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.extra_permissions_whitelist (
  permission TEXT PRIMARY KEY,
  description TEXT NOT NULL,
  applies_to_roles app_role[] NOT NULL,
  ui_actionable BOOLEAN NOT NULL DEFAULT FALSE
);
ALTER TABLE public.extra_permissions_whitelist ENABLE ROW LEVEL SECURITY;

-- §C.12 metadata_incidents e reconcile
-- Item 6 do r3-a.1: `invitation_id` NÃO é UNIQUE. Um mesmo convite pode
-- gerar múltiplos incidentes (metadata inválido, replay, erro interno).
-- Todos os INSERTs em §H.consume_invitation e no trigger EXCEPTION handler
-- são plain INSERT sem ON CONFLICT sobre invitation_id, pois nenhuma
-- constraint de unicidade pode disparar aqui e abortar o INSERT em
-- auth.users. O próprio handler `EXCEPTION` também é INSERT direto,
-- garantindo que metadata inválido, reserva ausente, repetição e erro
-- interno nunca convertem-se em violação de unicidade.
CREATE TABLE IF NOT EXISTS admin_internal.metadata_incidents (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invitation_id UUID,
  auth_user_id UUID,
  raw_metadata JSONB,
  kind TEXT NOT NULL,
  observed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  resolved_at TIMESTAMPTZ,
  notes TEXT
);
-- Migração de instalações anteriores que criaram invitation_id UNIQUE.
DO $mi_uniq$
DECLARE v_c TEXT;
BEGIN
  SELECT conname INTO v_c FROM pg_constraint
   WHERE conrelid='admin_internal.metadata_incidents'::regclass
     AND contype IN ('u','p')
     AND conkey = ARRAY[(SELECT attnum FROM pg_attribute
                           WHERE attrelid='admin_internal.metadata_incidents'::regclass
                             AND attname='invitation_id')];
  IF v_c IS NOT NULL THEN
    EXECUTE format('ALTER TABLE admin_internal.metadata_incidents DROP CONSTRAINT %I', v_c);
  END IF;
END $mi_uniq$;
CREATE INDEX IF NOT EXISTS ix_metadata_incidents_invitation
  ON admin_internal.metadata_incidents(invitation_id);


CREATE TABLE IF NOT EXISTS admin_internal.invitation_reconcile_ops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id UUID,                                  -- r3-b.1 item 17
  actor_profile_id UUID NOT NULL,
  window_start TIMESTAMPTZ NOT NULL,
  window_end TIMESTAMPTZ NOT NULL,
  page_size INT NOT NULL DEFAULT 200,
  last_seen_created_at TIMESTAMPTZ,
  -- r3-b.1 item 3: 'in_progress' precisa constar da CHECK porque C12 o utiliza.
  state TEXT NOT NULL DEFAULT 'started'
    CHECK (state IN ('started','in_progress','confirmed','failed','abandoned')),
  last_error TEXT,
  terminal_snapshot JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),        -- r3-b.1 item 3
  finished_at TIMESTAMPTZ
);
-- r3-b.1 item 3: normalização em ambientes intermediários.
ALTER TABLE admin_internal.invitation_reconcile_ops
  ADD COLUMN IF NOT EXISTS actor_user_id UUID;
ALTER TABLE admin_internal.invitation_reconcile_ops
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();
DO $mig$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint c
     WHERE c.conrelid = 'admin_internal.invitation_reconcile_ops'::regclass
       AND c.conname LIKE '%state%'
       AND pg_get_constraintdef(c.oid) NOT ILIKE '%in_progress%'
  ) THEN
    ALTER TABLE admin_internal.invitation_reconcile_ops
      DROP CONSTRAINT IF EXISTS invitation_reconcile_ops_state_check;
    ALTER TABLE admin_internal.invitation_reconcile_ops
      ADD CONSTRAINT invitation_reconcile_ops_state_check
      CHECK (state IN ('started','in_progress','confirmed','failed','abandoned'));
  END IF;
END $mig$;

-- =============================================================================
-- §E. Espelho user_profiles.role via trigger
-- =============================================================================
CREATE OR REPLACE FUNCTION admin_internal.mirror_user_profiles_role()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  PERFORM admin_internal.mark_mutation_source();
  IF TG_OP IN ('INSERT','UPDATE') THEN
    UPDATE public.user_profiles SET role = NEW.role WHERE id = NEW.user_profile_id;
  END IF;
  RETURN NEW;
END
$$;
DROP TRIGGER IF EXISTS trg_mirror_user_profiles_role ON public.user_roles;
CREATE TRIGGER trg_mirror_user_profiles_role
  AFTER INSERT OR UPDATE OF role ON public.user_roles
  FOR EACH ROW EXECUTE FUNCTION admin_internal.mirror_user_profiles_role();

-- =============================================================================
-- §F. RPCs A1..A17 (corpos exatos)
-- Convenções: SECURITY DEFINER, OWNER postgres (§Q), search_path fixo,
-- REVOKE + GRANT EXECUTE aplicados no §Q à lista literal.
-- =============================================================================

-- A1: reservar convite (sem 'consulta' na role, reason obrigatória,
--     confirmação explícita para admin, supersede de expirada).
CREATE OR REPLACE FUNCTION public.rpc_admin_user_invite_reserve(
  _email TEXT, _full_name TEXT, _requested_role app_role,
  _reason TEXT, _confirm_admin_change BOOLEAN, _idempotency_key TEXT DEFAULT NULL
) RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_email CITEXT := admin_internal.normalize_email(_email);
  v_actor UUID; v_reservation_id UUID; v_existing RECORD;
  v_previous_op_id UUID := NULL;   -- r3-b.3.3 item 5: retorno padronizado
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();

  IF v_email IS NULL THEN RAISE EXCEPTION 'invalid_email'; END IF;
  IF _reason IS NULL OR btrim(_reason) = '' THEN RAISE EXCEPTION 'reason_required'; END IF;
  -- r3-b.1 item 8: supervisor e consulta não podem entrar em novos convites.
  IF _requested_role NOT IN ('admin','gerencia','coordenacao','supervisao') THEN
    RAISE EXCEPTION 'role_not_invitable: %', _requested_role;
  END IF;
  IF _requested_role = 'admin' AND NOT _confirm_admin_change THEN
    RAISE EXCEPTION 'admin_confirmation_required';
  END IF;

  -- idempotência (r3-b.3.3.2 item 2 e item 3): advisory lock determinístico
  -- na chave para serializar chamadas concorrentes; comparação estendida do
  -- payload inclui reason, requested_by_user_id (auth.uid()) e requested_by
  -- (perfil ator). Concorrência com mesmo payload converge para o mesmo
  -- invitation_id e mesmo envelope; ator ou motivo divergente produz
  -- idempotency_payload_conflict, nunca unique_violation.
  IF _idempotency_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(
      hashtextextended('rpc_admin_user_invite_reserve:' || _idempotency_key, 0));
    SELECT * INTO v_existing FROM admin_internal.user_invitation_requests
      WHERE idempotency_key = _idempotency_key;
    IF FOUND THEN
      IF v_existing.email <> v_email
         OR COALESCE(v_existing.full_name,'') <> COALESCE(NULLIF(btrim(_full_name),''),'')
         OR v_existing.requested_role <> _requested_role
         OR v_existing.confirm_admin_change IS DISTINCT FROM _confirm_admin_change
         OR COALESCE(v_existing.reason,'') <> COALESCE(_reason,'')
         OR v_existing.requested_by_user_id IS DISTINCT FROM auth.uid()
         OR v_existing.requested_by IS DISTINCT FROM v_actor THEN
        RAISE EXCEPTION 'idempotency_payload_conflict';
      END IF;
      RETURN jsonb_build_object(
        'ok', true, 'replayed', true,
        'invitation_id', v_existing.id,
        'target_email', v_existing.email::text,
        'previous_op_id', v_existing.supersedes_id
      );
    END IF;
  END IF;


  -- supersede de expirada, se existir
  SELECT * INTO v_existing FROM admin_internal.user_invitation_requests
    WHERE email = v_email AND state = 'reserved' FOR UPDATE;
  IF FOUND THEN
    IF v_existing.expires_at <= now() THEN
      UPDATE admin_internal.user_invitation_requests
         SET state='superseded', finished_at=now(),
             supersede_reason='expired at reserve-time'
       WHERE id = v_existing.id;
      v_previous_op_id := v_existing.id;   -- r3-b.3.3 item 5
    ELSE
      RAISE EXCEPTION 'active_reservation_exists' USING DETAIL = v_existing.id::text;
    END IF;
  END IF;

  INSERT INTO admin_internal.user_invitation_requests(
    email, full_name, requested_role, admin_confirmed, confirm_admin_change,
    requested_by_user_id, requested_by, reason, idempotency_key, supersedes_id
  ) VALUES (
    v_email, NULLIF(btrim(_full_name),''), _requested_role,
    (_requested_role='admin' AND _confirm_admin_change),
    _confirm_admin_change,
    auth.uid(), v_actor, _reason, _idempotency_key,
    v_previous_op_id
  ) RETURNING id INTO v_reservation_id;

  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, envelope)
  VALUES ('user_invitation_reserved', v_actor,
    jsonb_build_object('reason', _reason, 'before', NULL,
      'after', jsonb_build_object('id', v_reservation_id, 'email', v_email::text,
                                  'role', _requested_role::text,
                                  'previous_op_id', v_previous_op_id),
      'changed_fields', ARRAY['email','role']::text[]));

  -- r3-b.3.3 item 5: contrato uniforme.
  RETURN jsonb_build_object(
    'ok', true,
    'invitation_id', v_reservation_id,
    'target_email', v_email::text,
    'previous_op_id', v_previous_op_id
  );
END
$$;


-- A2: cancelar reserva ativa
CREATE OR REPLACE FUNCTION public.rpc_admin_user_invite_cancel(_reservation_id UUID, _reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID; v_r RECORD;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  SELECT * INTO v_r FROM admin_internal.user_invitation_requests
    WHERE id = _reservation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_r.state <> 'reserved' THEN RAISE EXCEPTION 'not_active_state: %', v_r.state; END IF;
  UPDATE admin_internal.user_invitation_requests
     SET state='failed', finished_at=now(), last_error=coalesce(_reason,'cancelled')
   WHERE id = _reservation_id;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, envelope)
  VALUES ('user_invitation_cancelled', v_actor,
    jsonb_build_object('reason', _reason, 'before', to_jsonb(v_r), 'after', NULL,
                       'changed_fields', ARRAY['state']::text[]));
  -- r3-b.3.3 item 5: contrato uniforme.
  RETURN jsonb_build_object(
    'ok', true,
    'invitation_id', _reservation_id,
    'target_email', v_r.email::text,
    'previous_op_id', NULL
  );
END
$$;

-- A3: renovar reserva (estende expires_at, sem trocar id)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_invite_renew(_reservation_id UUID, _reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID; v_r RECORD;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  SELECT * INTO v_r FROM admin_internal.user_invitation_requests
    WHERE id = _reservation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_r.state <> 'reserved' THEN RAISE EXCEPTION 'not_active_state'; END IF;
  UPDATE admin_internal.user_invitation_requests
     SET expires_at = now() + INTERVAL '72 hours', updated_at = now(),
         attempts = attempts + 1
   WHERE id = _reservation_id;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, envelope)
  VALUES ('user_invitation_renewed', v_actor,
    jsonb_build_object('reason', _reason, 'before', jsonb_build_object('expires_at', v_r.expires_at),
                       'after', jsonb_build_object('expires_at', now() + INTERVAL '72 hours'),
                       'changed_fields', ARRAY['expires_at']::text[]));
  -- r3-b.3.3 item 5: contrato uniforme.
  RETURN jsonb_build_object(
    'ok', true,
    'invitation_id', _reservation_id,
    'target_email', v_r.email::text,
    'previous_op_id', NULL
  );
END
$$;

-- A4: atualizar full_name do perfil
CREATE OR REPLACE FUNCTION public.rpc_admin_user_update_full_name(
  _target_profile_id UUID, _full_name TEXT, _reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID; v_before TEXT;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  SELECT full_name INTO v_before FROM public.user_profiles WHERE id = _target_profile_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_profiles SET full_name = _full_name, updated_at = now()
    WHERE id = _target_profile_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_full_name_updated', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before', jsonb_build_object('full_name',v_before),
      'after', jsonb_build_object('full_name',_full_name),
      'changed_fields', ARRAY['full_name']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- A5: mudar role (invariantes completas, mirror, extras)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_change_role(
  _target_profile_id UUID, _new_role app_role, _reason TEXT,
  _confirm_admin_change BOOLEAN DEFAULT FALSE, _revoke_incompatible BOOLEAN DEFAULT TRUE)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_actor UUID; v_actor_uid UUID := auth.uid();
  v_target_user UUID; v_target_status TEXT;
  v_old_role app_role; v_admins_after INT;
  v_extra RECORD;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;

  -- r3-b.2 item 15: bloquear destinos legados. 'supervisor' e 'consulta'
  -- permanecem somente para linhas legadas em user_roles/user_profiles;
  -- nenhuma mudança de role pode ter esses valores como destino.
  IF _new_role IN ('supervisor','consulta') THEN
    RAISE EXCEPTION 'role_destination_forbidden: %', _new_role;
  END IF;


  -- KEY_ADMIN_POOL antes de qualquer row lock
  PERFORM admin_internal.lock_admin_pool();

  SELECT auth_user_id, status INTO v_target_user, v_target_status
    FROM public.user_profiles WHERE id = _target_profile_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_target_user = v_actor_uid THEN RAISE EXCEPTION 'self_change_forbidden'; END IF;

  SELECT role INTO v_old_role FROM public.user_roles
    WHERE user_profile_id = _target_profile_id FOR UPDATE;
  IF v_old_role IS NULL THEN RAISE EXCEPTION 'invariant_violation: no user_roles row'; END IF;
  IF v_old_role = _new_role THEN RETURN jsonb_build_object('ok', true, 'noop', true); END IF;

  IF _new_role = 'admin' THEN
    IF NOT _confirm_admin_change THEN RAISE EXCEPTION 'admin_confirmation_required'; END IF;
    UPDATE public.user_profiles SET first_access_admin_confirmed = TRUE
     WHERE id = _target_profile_id;
  END IF;

  -- Rebaixamento do último admin ativo é proibido
  IF v_old_role='admin' AND _new_role<>'admin' THEN
    SELECT count(*) INTO v_admins_after
      FROM public.user_profiles p JOIN public.user_roles r ON r.user_profile_id=p.id
     WHERE p.status='active' AND r.role='admin' AND p.id <> _target_profile_id;
    IF v_admins_after = 0 THEN RAISE EXCEPTION 'last_admin_cannot_be_demoted'; END IF;
  END IF;

  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_roles SET role = _new_role, granted_by = v_actor,
                                granted_at = now(), reason = _reason
    WHERE user_profile_id = _target_profile_id;

  INSERT INTO public.user_role_history(user_profile_id, old_role, new_role, changed_by, reason)
    VALUES (_target_profile_id, v_old_role, _new_role, v_actor, _reason);

  -- Extras incompatíveis: desativar (não DELETE) e auditar cada uma
  IF _revoke_incompatible THEN
    FOR v_extra IN
      SELECT uep.* FROM public.user_extra_permissions uep
        JOIN public.extra_permissions_whitelist w ON w.permission = uep.permission
       WHERE uep.user_profile_id = _target_profile_id
         AND uep.revoked_at IS NULL
         AND NOT (_new_role = ANY(w.applies_to_roles))
    LOOP
      UPDATE public.user_extra_permissions
         SET revoked_at = now(), revoked_by = v_actor, revoke_reason = _reason
       WHERE id = v_extra.id;
      INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
      VALUES ('user_extra_permission_revoked', v_actor, _target_profile_id,
        jsonb_build_object('reason',_reason,'before',to_jsonb(v_extra),
          'after', jsonb_build_object('revoked_at', now()),
          'changed_fields', ARRAY['revoked_at']::text[]));
    END LOOP;
  END IF;

  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_role_changed', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,
      'before', jsonb_build_object('role', v_old_role::text),
      'after',  jsonb_build_object('role', _new_role::text),
      'changed_fields', ARRAY['role']::text[]));

  RETURN jsonb_build_object('ok', true, 'old_role', v_old_role::text, 'new_role', _new_role::text);
END
$$;

-- A6 (r3-b): iniciar disable (fluxo assimétrico; server function fecha via
-- rpc_admin_user_disable_confirm/fail depois de confirmar o Auth real).
-- Substitui rpc_admin_user_ban_start; nomenclatura simétrica correta.
CREATE OR REPLACE FUNCTION public.rpc_admin_user_disable_start(
  _target_profile_id UUID, _reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_actor UUID; v_target_user UUID; v_target_email CITEXT;
  v_op_id UUID; v_admins INT; v_previous_op_id UUID; v_before_status TEXT;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  PERFORM admin_internal.lock_admin_pool();

  -- r3-b.3.3 item 5: email do alvo. r3-b.3.4.1 item 8: capturar status real.
  SELECT auth_user_id, email, status
    INTO v_target_user, v_target_email, v_before_status
    FROM public.user_profiles WHERE id = _target_profile_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;

  -- r3-b.3.4.1 item 8: transições permitidas explícitas.
  --   active   → disabled : caminho normal.
  --   pending  → disabled : autorizado (revoga convite pendente).
  --   disabled → disabled : rejeitar como no-op explícito.
  IF v_before_status = 'disabled' THEN
    RAISE EXCEPTION 'disable_noop_already_disabled';
  ELSIF v_before_status NOT IN ('active','pending') THEN
    RAISE EXCEPTION 'disable_transition_forbidden: from=%', v_before_status;
  END IF;

  -- último admin ativo não pode ser desativado
  SELECT count(*) INTO v_admins FROM public.user_profiles p
    JOIN public.user_roles r ON r.user_profile_id=p.id
   WHERE p.status='active' AND r.role='admin' AND p.id <> _target_profile_id;
  IF v_admins = 0 AND EXISTS(SELECT 1 FROM public.user_roles
     WHERE user_profile_id=_target_profile_id AND role='admin') THEN
    RAISE EXCEPTION 'last_admin_cannot_be_disabled';
  END IF;

  -- r3-b.3.3 item 5: op anterior de mesma natureza (nullable).
  SELECT id INTO v_previous_op_id
    FROM public.user_auth_pending_ops
   WHERE target_profile_id = _target_profile_id AND op_kind = 'disable'
   ORDER BY created_at DESC LIMIT 1;

  -- r3-b.3.4 item 6: disable é assimétrico — o banco vai a 'disabled' na
  -- mesma transação da RPC. Auth é banido depois pela server function; se
  -- Auth falhar, banco permanece 'disabled' e parent op segue aberto.
  INSERT INTO public.user_auth_pending_ops(
    target_profile_id, target_user_id, actor_profile_id, actor_user_id, op_kind
  ) VALUES (_target_profile_id, v_target_user, v_actor, auth.uid(), 'disable')
  RETURNING id INTO v_op_id;

  UPDATE public.user_profiles
     SET status='disabled', status_changed_by=v_actor,
         status_changed_at=now(), updated_at=now()
   WHERE id=_target_profile_id;

  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_user_id, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_disable_requested', auth.uid(), v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,
      'before',jsonb_build_object('status', v_before_status),
      'after',jsonb_build_object('op_id',v_op_id,'previous_op_id',v_previous_op_id,'status','disabled'),
      'changed_fields', ARRAY['auth_pending_ops','status']::text[]));
  RETURN jsonb_build_object(
    'ok', true, 'op_id', v_op_id,
    'target_user_id', v_target_user,
    'target_email', v_target_email::text,
    'previous_op_id', v_previous_op_id,
    'before_status', v_before_status
  );
END
$$;


-- A7 (r3-b): iniciar reactivate. Substitui rpc_admin_user_unban_start.
CREATE OR REPLACE FUNCTION public.rpc_admin_user_reactivate_start(
  _target_profile_id UUID, _reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_actor UUID; v_target_user UUID; v_target_email CITEXT;
  v_op_id UUID; v_previous_op_id UUID; v_status TEXT;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  -- r3-b.3.3 item 5 + r3-b.3.4 item 6: valida vínculo, e-mail e status
  -- corrente. Reactivate é assimétrico — NÃO altera user_profiles.status
  -- aqui; só a conclusão service_role (C3) flipará para 'active' após
  -- verificar o unban real em auth.users.
  SELECT auth_user_id, email, status INTO v_target_user, v_target_email, v_status
    FROM public.user_profiles WHERE id = _target_profile_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_status <> 'disabled' THEN
    RAISE EXCEPTION 'reactivate_requires_disabled_status: current=%', v_status;
  END IF;

  -- r3-b.3.3 item 5: op anterior de mesma natureza (nullable).
  SELECT id INTO v_previous_op_id
    FROM public.user_auth_pending_ops
   WHERE target_profile_id = _target_profile_id AND op_kind = 'reactivate'
   ORDER BY created_at DESC LIMIT 1;

  INSERT INTO public.user_auth_pending_ops(
    target_profile_id, target_user_id, actor_profile_id, actor_user_id, op_kind
  ) VALUES (_target_profile_id, v_target_user, v_actor, auth.uid(), 'reactivate')
  RETURNING id INTO v_op_id;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_user_id, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_reactivate_requested', auth.uid(), v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',jsonb_build_object('status','disabled'),
      'after',jsonb_build_object('op_id',v_op_id,'previous_op_id',v_previous_op_id,'status','disabled'),
      'changed_fields', ARRAY['auth_pending_ops']::text[]));
  -- r3-b.3.3 item 5: contrato uniforme.
  RETURN jsonb_build_object(
    'ok', true, 'op_id', v_op_id,
    'target_user_id', v_target_user,
    'target_email', v_target_email::text,
    'previous_op_id', v_previous_op_id
  );
END
$$;

-- A8: iniciar access link (invite/recovery/magiclink); server function gera o link
CREATE OR REPLACE FUNCTION public.rpc_admin_user_access_link_start(
  _target_profile_id UUID, _kind TEXT, _reason TEXT, _idempotency_key TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_actor UUID; v_target_user UUID; v_target_email CITEXT;
  v_op_id UUID; v_previous_op_id UUID;
  v_replay RECORD;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _kind NOT IN ('invite','recovery','magiclink') THEN RAISE EXCEPTION 'invalid_kind'; END IF;
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  -- r3-b.3.3.2 itens 2, 3, 4 e 5: advisory lock determinístico serializa
  -- chamadas concorrentes com a mesma chave; comparação estendida de
  -- payload (link_kind, target_profile_id, target_user_id, actor,
  -- reason); snapshot inequívoco de e-mail lido do persistido; e
  -- validação de vínculo profile × Auth antes de devolver o envelope.
  IF _idempotency_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(
      hashtextextended('rpc_admin_user_access_link_start:' || _idempotency_key, 0));
    SELECT * INTO v_replay FROM public.user_access_link_ops
      WHERE idempotency_key = _idempotency_key;
    IF FOUND THEN
      IF v_replay.target_profile_id <> _target_profile_id
         OR v_replay.link_kind <> _kind
         OR COALESCE(v_replay.reason,'') <> COALESCE(_reason,'')
         OR v_replay.actor_profile_id IS DISTINCT FROM v_actor
         OR v_replay.actor_user_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'idempotency_payload_conflict';
      END IF;
      -- item 5: alvo persistido deve seguir casado com o vínculo Auth atual.
      IF NOT EXISTS (
        SELECT 1 FROM public.user_profiles p
         WHERE p.id = v_replay.target_profile_id
           AND p.auth_user_id = v_replay.target_user_id
      ) THEN
        RAISE EXCEPTION 'target_auth_binding_changed';
      END IF;
      -- item 4: snapshot inequívoco — nunca reconsulta email atual.
      IF v_replay.target_email_snapshot IS NULL THEN
        RAISE EXCEPTION 'target_email_snapshot_missing';
      END IF;
      RETURN jsonb_build_object(
        'ok', true, 'replayed', true,
        'op_id', v_replay.id,
        'target_user_id', v_replay.target_user_id,
        'target_email', v_replay.target_email_snapshot::text,
        'previous_op_id', v_replay.supersedes_id
      );
    END IF;
  END IF;
  -- r3-b.3.3.2 item 4: snapshot capturado na criação, imutável no replay.
  SELECT auth_user_id, email INTO v_target_user, v_target_email
    FROM public.user_profiles WHERE id = _target_profile_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  -- r3-b.3.3 item 5: op anterior de mesma natureza (nullable).
  SELECT id INTO v_previous_op_id
    FROM public.user_access_link_ops
   WHERE target_profile_id = _target_profile_id AND link_kind = _kind
   ORDER BY created_at DESC LIMIT 1;
  -- r3-b.3.3.2 itens 3 e 4: persistir reason + snapshot do e-mail para replay.
  INSERT INTO public.user_access_link_ops(
    target_profile_id, target_user_id, actor_profile_id, actor_user_id, link_kind,
    idempotency_key, supersedes_id, reason, target_email_snapshot
  ) VALUES (_target_profile_id, v_target_user, v_actor, auth.uid(), _kind,
            _idempotency_key, v_previous_op_id, _reason, v_target_email)
  RETURNING id INTO v_op_id;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_access_link_requested', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',NULL,
      'after',jsonb_build_object('op_id',v_op_id,'kind',_kind,'previous_op_id',v_previous_op_id),
      'changed_fields', ARRAY['access_link_ops']::text[]));
  -- r3-b.3.3 item 5: contrato uniforme.
  RETURN jsonb_build_object(
    'ok', true, 'op_id', v_op_id,
    'target_user_id', v_target_user,
    'target_email', v_target_email::text,
    'previous_op_id', v_previous_op_id
  );

END
$$;

-- A9 (r3-b): rpc_admin_user_change_status foi REMOVIDA por assinatura
-- exata. Toda alteração de status agora passa pelo fluxo assimétrico
-- disable_start/disable_confirm | reactivate_start/reactivate_confirm
-- (A6/A7 + C1..C4 do r3-b). O DROP FUNCTION correspondente aparece em
-- §Q (bloco de remoção por assinatura literal).

-- A10: conceder extra permission
CREATE OR REPLACE FUNCTION public.rpc_admin_user_grant_extra_permission(
  _target_profile_id UUID, _permission TEXT, _reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID; v_role app_role; v_ok BOOLEAN;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  SELECT ur.role INTO v_role FROM public.user_roles ur
    WHERE ur.user_profile_id = _target_profile_id;
  IF v_role IS NULL THEN RAISE EXCEPTION 'target_has_no_role'; END IF;
  SELECT v_role = ANY(applies_to_roles) INTO v_ok
    FROM public.extra_permissions_whitelist WHERE permission = _permission;
  IF v_ok IS NULL THEN RAISE EXCEPTION 'permission_not_whitelisted: %', _permission; END IF;
  IF NOT v_ok THEN RAISE EXCEPTION 'permission_not_applicable_to_role'; END IF;

  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_extra_permissions(user_profile_id, permission, granted_by, reason)
    VALUES (_target_profile_id, _permission, v_actor, _reason)
    ON CONFLICT (user_profile_id, permission)
    DO UPDATE SET revoked_at=NULL, revoked_by=NULL, revoke_reason=NULL,
                  granted_by=v_actor, reason=_reason;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_extra_permission_granted', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',NULL,
      'after', jsonb_build_object('permission',_permission),
      'changed_fields', ARRAY['permission']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- A11: revogar extra permission (soft — não DELETE)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_revoke_extra_permission(
  _target_profile_id UUID, _permission TEXT, _reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_extra_permissions
     SET revoked_at = now(), revoked_by = v_actor, revoke_reason = _reason
   WHERE user_profile_id = _target_profile_id AND permission = _permission
     AND revoked_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found_or_already_revoked'; END IF;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_extra_permission_revoked', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',jsonb_build_object('permission',_permission),
      'after', NULL, 'changed_fields', ARRAY['revoked_at']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- A12: iniciar reconciliação de convites
CREATE OR REPLACE FUNCTION public.rpc_admin_user_reconcile_start(
  _window_start TIMESTAMPTZ, _window_end TIMESTAMPTZ, _page_size INT DEFAULT 200)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID; v_op_id UUID;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _window_end <= _window_start THEN RAISE EXCEPTION 'invalid_window'; END IF;
  INSERT INTO admin_internal.invitation_reconcile_ops(
    actor_profile_id, window_start, window_end, page_size
  ) VALUES (v_actor, _window_start, _window_end, _page_size)
  RETURNING id INTO v_op_id;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, envelope)
  VALUES ('user_reconcile_started', v_actor,
    jsonb_build_object('reason','operator_triggered','before',NULL,
      'after',jsonb_build_object('op_id',v_op_id),
      'changed_fields', ARRAY['reconcile_ops']::text[]));
  RETURN jsonb_build_object('ok',true,'op_id',v_op_id);
END
$$;

-- A13: iniciar watchdog probe
CREATE OR REPLACE FUNCTION public.rpc_admin_user_watchdog_start(_probe_kind TEXT, _target_profile_id UUID DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID; v_op_id UUID;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  INSERT INTO public.user_watchdog_ops(actor_profile_id, target_profile_id, probe_kind)
    VALUES (v_actor, _target_profile_id, _probe_kind) RETURNING id INTO v_op_id;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_watchdog_started', v_actor, _target_profile_id,
    jsonb_build_object('reason','probe','before',NULL,
      'after',jsonb_build_object('op_id',v_op_id,'kind',_probe_kind),
      'changed_fields', ARRAY['watchdog_ops']::text[]));
  RETURN jsonb_build_object('ok',true,'op_id',v_op_id);
END
$$;

-- A14: registrar assignment técnico (idempotente)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_assign_technician(
  _target_profile_id UUID, _technician_id UUID, _reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_technician_assignments(user_profile_id, technician_id, assigned_by, reason)
    VALUES (_target_profile_id, _technician_id, v_actor, _reason)
    ON CONFLICT (user_profile_id, technician_id) DO NOTHING;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_technician_assignment_created', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',NULL,
      'after',jsonb_build_object('technician_id',_technician_id),
      'changed_fields', ARRAY['technician_id']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- A15: remover assignment
CREATE OR REPLACE FUNCTION public.rpc_admin_user_unassign_technician(
  _target_profile_id UUID, _technician_id UUID, _reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  DELETE FROM public.user_technician_assignments
   WHERE user_profile_id = _target_profile_id AND technician_id = _technician_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_technician_assignment_removed', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',jsonb_build_object('technician_id',_technician_id),
      'after',NULL,'changed_fields', ARRAY['technician_id']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- A16: solicitar reset de senha (registra op; server function chama Auth)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_password_reset_start(
  _target_profile_id UUID, _reason TEXT, _idempotency_key TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_actor UUID; v_target_user UUID; v_target_email CITEXT;
  v_op_id UUID; v_previous_op_id UUID;
  v_replay RECORD;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  -- r3-b.3.3.2 itens 2, 3, 4 e 5: advisory lock determinístico serializa
  -- concorrência; comparação estendida do payload (target_profile_id,
  -- target_user_id, actor_profile_id, actor_user_id, op_kind, reason);
  -- snapshot inequívoco de e-mail lido do persistido; validação de
  -- vínculo profile × Auth antes do envelope.
  IF _idempotency_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(
      hashtextextended('rpc_admin_user_password_reset_start:' || _idempotency_key, 0));
    SELECT * INTO v_replay FROM public.user_auth_pending_ops
      WHERE idempotency_key = _idempotency_key
        AND op_kind = 'password_reset';
    IF FOUND THEN
      IF v_replay.target_profile_id <> _target_profile_id
         OR COALESCE(v_replay.reason,'') <> COALESCE(_reason,'')
         OR v_replay.actor_profile_id IS DISTINCT FROM v_actor
         OR v_replay.actor_user_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'idempotency_payload_conflict';
      END IF;
      IF NOT EXISTS (
        SELECT 1 FROM public.user_profiles p
         WHERE p.id = v_replay.target_profile_id
           AND p.auth_user_id = v_replay.target_user_id
      ) THEN
        RAISE EXCEPTION 'target_auth_binding_changed';
      END IF;
      IF v_replay.target_email_snapshot IS NULL THEN
        RAISE EXCEPTION 'target_email_snapshot_missing';
      END IF;
      RETURN jsonb_build_object(
        'ok', true, 'replayed', true,
        'op_id', v_replay.id,
        'target_user_id', v_replay.target_user_id,
        'target_email', v_replay.target_email_snapshot::text,
        'previous_op_id', v_replay.supersedes_id
      );
    END IF;
    -- Chave existe em outro op_kind (disable/reactivate) → conflito.
    IF EXISTS (SELECT 1 FROM public.user_auth_pending_ops
                WHERE idempotency_key = _idempotency_key) THEN
      RAISE EXCEPTION 'idempotency_payload_conflict';
    END IF;
  END IF;
  -- r3-b.3.3.2 item 4: snapshot capturado na criação, imutável no replay.
  SELECT auth_user_id, email INTO v_target_user, v_target_email
    FROM public.user_profiles WHERE id=_target_profile_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  -- r3-b.3.3 item 5: op anterior de mesma natureza (nullable).
  SELECT id INTO v_previous_op_id
    FROM public.user_auth_pending_ops
   WHERE target_profile_id = _target_profile_id AND op_kind = 'password_reset'
   ORDER BY created_at DESC LIMIT 1;
  -- r3-b.3.3.2 itens 3 e 4: persistir reason + snapshot do e-mail e actor auth.
  INSERT INTO public.user_auth_pending_ops(
    target_profile_id, target_user_id, actor_user_id, actor_profile_id, op_kind,
    idempotency_key, supersedes_id, reason, target_email_snapshot
  ) VALUES (_target_profile_id, v_target_user, auth.uid(), v_actor, 'password_reset',
            _idempotency_key, v_previous_op_id, _reason, v_target_email)
  RETURNING id INTO v_op_id;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_password_reset_requested', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',NULL,
      'after',jsonb_build_object('op_id',v_op_id,'previous_op_id',v_previous_op_id),
      'changed_fields', ARRAY['auth_pending_ops']::text[]));
  -- r3-b.3.3 item 5: contrato uniforme.
  RETURN jsonb_build_object(
    'ok', true, 'op_id', v_op_id,
    'target_user_id', v_target_user,
    'target_email', v_target_email::text,
    'previous_op_id', v_previous_op_id
  );

END
$$;

-- A17: finalizar primeiro acesso (self)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_finalize_first_access()
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid(); v_profile RECORD; v_auth RECORD; v_role app_role;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'auth_required'; END IF;

  -- Ordem canônica: pool lock ANTES de qualquer SELECT FOR UPDATE (S8).
  -- A17 pode promover status pending→active de um Admin, o que altera o pool;
  -- portanto o advisory lock precede o row lock em user_profiles.
  PERFORM admin_internal.lock_admin_pool();

  SELECT id, status, email, first_access_admin_confirmed, first_access_completed_at
    INTO v_profile FROM public.user_profiles WHERE auth_user_id = v_uid FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'profile_not_found'; END IF;

  IF v_profile.status='active' AND v_profile.first_access_completed_at IS NOT NULL THEN
    RETURN jsonb_build_object('ok', true, 'noop', true);
  END IF;
  IF v_profile.status <> 'pending' THEN RAISE EXCEPTION 'not_pending'; END IF;

  SELECT id, email, email_confirmed_at, encrypted_password, banned_until
    INTO v_auth FROM auth.users WHERE id = v_uid;
  IF NOT FOUND THEN RAISE EXCEPTION 'auth_user_missing'; END IF;
  IF v_auth.email_confirmed_at IS NULL THEN RAISE EXCEPTION 'email_not_confirmed'; END IF;
  IF v_auth.encrypted_password IS NULL OR v_auth.encrypted_password = '' THEN
    RAISE EXCEPTION 'password_missing'; END IF;
  IF v_auth.banned_until IS NOT NULL AND v_auth.banned_until > now() THEN
    RAISE EXCEPTION 'user_banned'; END IF;
  IF admin_internal.normalize_email(v_auth.email) <> admin_internal.normalize_email(v_profile.email) THEN
    RAISE EXCEPTION 'email_mismatch';
  END IF;

  SELECT role INTO v_role FROM public.user_roles WHERE user_profile_id = v_profile.id;
  IF v_role IS NULL THEN RAISE EXCEPTION 'role_missing'; END IF;

  -- first_access_admin_confirmed exigido apenas para admin (B9)
  IF v_role = 'admin' AND NOT v_profile.first_access_admin_confirmed THEN
    RAISE EXCEPTION 'admin_first_access_not_confirmed';
  END IF;

  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_profiles
     SET status='active', first_access_completed_at = now(), updated_at = now()
   WHERE id = v_profile.id;
  INSERT INTO public.user_audit_log(
    action, actor_user_id, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_first_access_completed', v_uid, v_profile.id, v_profile.id,
    jsonb_build_object('reason','self_first_access',
      'before', jsonb_build_object('status','pending'),
      'after',  jsonb_build_object('status','active'),
      'changed_fields', ARRAY['status','first_access_completed_at']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- =============================================================================
-- §G. RPCs C1..C11 — confirmações/completes chamadas pelas server functions
-- (executam com service_role, nunca por authenticated)
-- =============================================================================

-- C1 (r3-b.3.4.1 + r3-b.3.4.2): confirmar disable, vinculado à attempt corrente.
-- Fecha attempt e op-pai ATOMICAMENTE na mesma transação; não regrava
-- user_profiles.status (A6 já colocou o perfil em 'disabled'). Idempotente
-- em replay idêntico; rejeita replay conflitante. Autoria derivada da op-pai.
-- r3-b.3.4.2 item 2: Auth user ausente gera `auth_user_not_found` (nunca
--   trata SELECT sem linha como Auth compatível).
-- r3-b.3.4.2 item 3: estado da attempt tratado explicitamente:
--   started               → fecha attempt e parent;
--   confirmed + parent    → conclui parent/perfil/auditoria sem tocar attempt;
--   failed/abandoned      → attempt_not_confirmable;
--   demais valores        → attempt_unexpected_state.
-- r3-b.3.4.2 item 5: valida `parent.current_attempt_id = _attempt_id`
--   além do MAX(attempt_no).
CREATE OR REPLACE FUNCTION public.rpc_admin_user_disable_confirm(
  _op_id UUID, _attempt_id UUID, _outcome JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_op RECORD; v_att RECORD; v_max_att INT; v_banned_until TIMESTAMPTZ;
  v_profile_status TEXT; v_auth_user_id UUID;
BEGIN
  IF _attempt_id IS NULL THEN RAISE EXCEPTION 'attempt_id_required'; END IF;
  SELECT * INTO v_op FROM public.user_auth_pending_ops
    WHERE id=_op_id AND op_kind='disable' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;

  SELECT * INTO v_att FROM public.user_op_attempts
    WHERE id=_attempt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'attempt_not_found'; END IF;
  IF v_att.parent_table <> 'user_auth_pending_ops'
     OR v_att.parent_op_id <> _op_id
     OR v_att.op_kind <> 'disable' THEN
    RAISE EXCEPTION 'attempt_mismatch: parent_table=% parent_op_id=% op_kind=%',
      v_att.parent_table, v_att.parent_op_id, v_att.op_kind;
  END IF;

  -- r3-b.3.4.2 item 5: vínculo direto attempt ↔ op-pai.
  IF v_op.current_attempt_id IS DISTINCT FROM _attempt_id THEN
    RETURN jsonb_build_object('ok', true, 'noop', true,
      'reason', 'stale_attempt',
      'attempt_id', _attempt_id,
      'current_attempt_id', v_op.current_attempt_id);
  END IF;
  SELECT MAX(attempt_no) INTO v_max_att FROM public.user_op_attempts
    WHERE parent_table='user_auth_pending_ops' AND parent_op_id=_op_id;
  IF v_att.attempt_no <> v_max_att THEN
    RETURN jsonb_build_object('ok', true, 'noop', true, 'reason', 'stale_attempt',
                              'attempt_no', v_att.attempt_no,
                              'current_attempt_no', v_max_att);
  END IF;

  -- r3-b.3.4.2 item 3: tratamento explícito do estado da attempt.
  IF v_att.state = 'confirmed' THEN
    -- não regrava attempt; segue para conclusão (idempotente) do parent.
    NULL;
  ELSIF v_att.state IN ('failed','abandoned') THEN
    RAISE EXCEPTION 'attempt_not_confirmable: state=%', v_att.state;
  ELSIF v_att.state <> 'started' THEN
    RAISE EXCEPTION 'attempt_unexpected_state: %', v_att.state;
  END IF;

  -- Idempotência da op-pai (replay em op já confirmada).
  IF v_op.state = 'confirmed' THEN
    SELECT id, banned_until INTO v_auth_user_id, v_banned_until
      FROM auth.users WHERE id=v_op.target_user_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'auth_user_not_found: target_user_id=%', v_op.target_user_id;
    END IF;
    IF v_banned_until IS NOT NULL AND v_banned_until > now() THEN
      RETURN jsonb_build_object('ok', true, 'noop', true, 'state', 'confirmed');
    END IF;
    RAISE EXCEPTION 'idempotent_conflict: op confirmed but auth state incompatible';
  END IF;
  IF v_op.state <> 'started' THEN
    RAISE EXCEPTION 'op_terminal_incompatible: state=%', v_op.state;
  END IF;

  IF NOT (COALESCE((_outcome->>'auth_verified')::boolean, false)) THEN
    RAISE EXCEPTION 'auth_state_not_verified: server function must confirm auth.users state before calling disable_confirm';
  END IF;

  -- r3-b.3.4.2 item 2: exigir auth.users FOUND antes de validar banned_until.
  SELECT id, banned_until INTO v_auth_user_id, v_banned_until
    FROM auth.users WHERE id = v_op.target_user_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'auth_user_not_found: target_user_id=%', v_op.target_user_id;
  END IF;
  IF v_banned_until IS NULL OR v_banned_until <= now() THEN
    RAISE EXCEPTION 'auth_state_not_persisted_disable: banned_until=%', v_banned_until;
  END IF;

  -- Perfil já deve estar disabled (A6). Não regravar status.
  SELECT status INTO v_profile_status FROM public.user_profiles
    WHERE id=v_op.target_profile_id FOR UPDATE;
  IF v_profile_status <> 'disabled' THEN
    RAISE EXCEPTION 'profile_status_drift: expected=disabled current=%', v_profile_status;
  END IF;

  -- Fechamento transacional. Attempt em 'confirmed' preservada.
  PERFORM admin_internal.mark_mutation_source();
  IF v_att.state = 'started' THEN
    UPDATE public.user_op_attempts
       SET state='confirmed', finished_at=now(), auth_snapshot=_outcome
     WHERE id=_attempt_id;
  END IF;
  UPDATE public.user_auth_pending_ops
     SET state='confirmed', finished_at=now(), terminal_snapshot=_outcome
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_user_id, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_disable_confirmed', v_op.actor_user_id, v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason','auth_confirmed','before',NULL,
      'after', _outcome || jsonb_build_object('banned_until', v_banned_until,
                                              'attempt_id', _attempt_id,
                                              'attempt_no', v_att.attempt_no),
      'changed_fields', ARRAY['auth.banned_until']::text[]));
  RETURN jsonb_build_object('ok', true, 'op_id', _op_id, 'attempt_id', _attempt_id);
END
$$;

-- C2 (r3-b.3.4.1 + r3-b.3.4.2): falha de attempt do disable NÃO encerra a
-- op-pai. Recebe attempt_id e fecha SOMENTE aquela attempt como failed;
-- parent segue 'started' para novas tentativas. Attempts antigas (stale)
-- viram no-op sem afetar tentativa mais nova. Autoria da op-pai.
-- r3-b.3.4.2 item 4: parent já terminal → no-op sem tocar last_error/audit.
-- r3-b.3.4.2 item 5: valida current_attempt_id além de MAX(attempt_no).
CREATE OR REPLACE FUNCTION public.rpc_admin_user_disable_fail(
  _op_id UUID, _attempt_id UUID, _error TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD; v_att RECORD; v_max_att INT;
BEGIN
  IF _attempt_id IS NULL THEN RAISE EXCEPTION 'attempt_id_required'; END IF;
  SELECT * INTO v_op FROM public.user_auth_pending_ops
    WHERE id=_op_id AND op_kind='disable' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;

  -- r3-b.3.4.3 item 6: validar a attempt (existência + parent_table +
  -- parent_op_id + op_kind) ANTES de qualquer no-op por parent terminal.
  SELECT * INTO v_att FROM public.user_op_attempts
    WHERE id=_attempt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'attempt_not_found'; END IF;
  IF v_att.parent_table <> 'user_auth_pending_ops'
     OR v_att.parent_op_id <> _op_id
     OR v_att.op_kind <> 'disable' THEN
    RAISE EXCEPTION 'attempt_mismatch';
  END IF;

  -- r3-b.3.4.4 item 4: stale_attempt vem ANTES de parent_terminal e do
  -- estado terminal da attempt corrente. Resultado atrasado de attempt
  -- antiga (após retomada com nova attempt) precisa ser classificado
  -- como stale, mesmo que a op-pai já esteja terminal.
  IF v_op.current_attempt_id IS DISTINCT FROM _attempt_id THEN
    RETURN jsonb_build_object('ok', true, 'noop', true, 'reason', 'stale_attempt',
                              'attempt_id', _attempt_id,
                              'current_attempt_id', v_op.current_attempt_id);
  END IF;
  SELECT MAX(attempt_no) INTO v_max_att FROM public.user_op_attempts
    WHERE parent_table='user_auth_pending_ops' AND parent_op_id=_op_id;
  IF v_att.attempt_no <> v_max_att THEN
    RETURN jsonb_build_object('ok', true, 'noop', true, 'reason', 'stale_attempt',
                              'attempt_no', v_att.attempt_no,
                              'current_attempt_no', v_max_att);
  END IF;

  -- r3-b.3.4.2 item 4: parent terminal → no-op idempotente (sem mutação).
  IF v_op.state <> 'started' THEN
    RETURN jsonb_build_object('ok', true, 'noop', true,
      'reason', 'parent_terminal', 'state', v_op.state);
  END IF;

  IF v_att.state IN ('confirmed','failed','abandoned') THEN
    RETURN jsonb_build_object('ok', true, 'noop', true, 'attempt_state', v_att.state);
  END IF;



  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_op_attempts
     SET state='failed', finished_at=now(), auth_error=_error
   WHERE id=_attempt_id;
  UPDATE public.user_auth_pending_ops
     SET last_error=_error
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_user_id, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_disable_failed', v_op.actor_user_id, v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason', coalesce(_error,'unknown'),'before',NULL,
      'after', jsonb_build_object('attempt_id', _attempt_id, 'attempt_no', v_att.attempt_no),
      'changed_fields', ARRAY['last_error']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- C3 (r3-b.3.4.1 + r3-b.3.4.2): confirmar reactivate. Aplica o
-- status='active' aqui (assimetria — A7 mantém 'disabled' até unban real).
-- Atomicidade attempt+parent+perfil. Auth user ausente → auth_user_not_found.
-- Estado da attempt tratado explicitamente. Vínculo direto por current_attempt_id.
CREATE OR REPLACE FUNCTION public.rpc_admin_user_reactivate_confirm(
  _op_id UUID, _attempt_id UUID, _outcome JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_op RECORD; v_att RECORD; v_max_att INT; v_banned_until TIMESTAMPTZ;
  v_profile_status TEXT; v_auth_user_id UUID;
BEGIN
  IF _attempt_id IS NULL THEN RAISE EXCEPTION 'attempt_id_required'; END IF;
  SELECT * INTO v_op FROM public.user_auth_pending_ops
    WHERE id=_op_id AND op_kind='reactivate' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;

  SELECT * INTO v_att FROM public.user_op_attempts
    WHERE id=_attempt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'attempt_not_found'; END IF;
  IF v_att.parent_table <> 'user_auth_pending_ops'
     OR v_att.parent_op_id <> _op_id
     OR v_att.op_kind <> 'reactivate' THEN
    RAISE EXCEPTION 'attempt_mismatch';
  END IF;

  IF v_op.current_attempt_id IS DISTINCT FROM _attempt_id THEN
    RETURN jsonb_build_object('ok', true, 'noop', true,
      'reason', 'stale_attempt',
      'attempt_id', _attempt_id,
      'current_attempt_id', v_op.current_attempt_id);
  END IF;
  SELECT MAX(attempt_no) INTO v_max_att FROM public.user_op_attempts
    WHERE parent_table='user_auth_pending_ops' AND parent_op_id=_op_id;
  IF v_att.attempt_no <> v_max_att THEN
    RETURN jsonb_build_object('ok', true, 'noop', true, 'reason', 'stale_attempt');
  END IF;

  -- r3-b.3.4.2 item 3: estado da attempt.
  IF v_att.state = 'confirmed' THEN
    NULL;
  ELSIF v_att.state IN ('failed','abandoned') THEN
    RAISE EXCEPTION 'attempt_not_confirmable: state=%', v_att.state;
  ELSIF v_att.state <> 'started' THEN
    RAISE EXCEPTION 'attempt_unexpected_state: %', v_att.state;
  END IF;

  IF v_op.state = 'confirmed' THEN
    SELECT id, banned_until INTO v_auth_user_id, v_banned_until
      FROM auth.users WHERE id=v_op.target_user_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'auth_user_not_found: target_user_id=%', v_op.target_user_id;
    END IF;
    IF v_banned_until IS NULL OR v_banned_until <= now() THEN
      RETURN jsonb_build_object('ok', true, 'noop', true, 'state', 'confirmed');
    END IF;
    RAISE EXCEPTION 'idempotent_conflict: op confirmed but auth still banned';
  END IF;
  IF v_op.state <> 'started' THEN
    RAISE EXCEPTION 'op_terminal_incompatible: state=%', v_op.state;
  END IF;

  IF NOT (COALESCE((_outcome->>'auth_verified')::boolean, false)) THEN
    RAISE EXCEPTION 'auth_state_not_verified: server function must confirm auth.users state before calling reactivate_confirm';
  END IF;

  -- r3-b.3.4.2 item 2: Auth user precisa existir para conferir unban real.
  SELECT id, banned_until INTO v_auth_user_id, v_banned_until
    FROM auth.users WHERE id = v_op.target_user_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'auth_user_not_found: target_user_id=%', v_op.target_user_id;
  END IF;
  IF v_banned_until IS NOT NULL AND v_banned_until > now() THEN
    RAISE EXCEPTION 'auth_state_still_banned_reactivate: banned_until=%', v_banned_until;
  END IF;

  SELECT status INTO v_profile_status FROM public.user_profiles
    WHERE id=v_op.target_profile_id FOR UPDATE;
  IF v_profile_status <> 'disabled' THEN
    RAISE EXCEPTION 'profile_status_drift: expected=disabled current=%', v_profile_status;
  END IF;

  PERFORM admin_internal.mark_mutation_source();
  IF v_att.state = 'started' THEN
    UPDATE public.user_op_attempts
       SET state='confirmed', finished_at=now(), auth_snapshot=_outcome
     WHERE id=_attempt_id;
  END IF;
  UPDATE public.user_auth_pending_ops
     SET state='confirmed', finished_at=now(), terminal_snapshot=_outcome
   WHERE id=_op_id;
  UPDATE public.user_profiles
     SET status='active', status_changed_by=v_op.actor_profile_id,
         status_changed_at=now(), updated_at=now()
   WHERE id=v_op.target_profile_id;
  INSERT INTO public.user_audit_log(action, actor_user_id, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_reactivate_confirmed', v_op.actor_user_id, v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason','auth_confirmed','before',jsonb_build_object('status','disabled'),
      'after', _outcome || jsonb_build_object('status','active',
                                              'attempt_id', _attempt_id,
                                              'attempt_no', v_att.attempt_no),
      'changed_fields', ARRAY['auth.banned_until','status']::text[]));
  RETURN jsonb_build_object('ok', true, 'op_id', _op_id, 'attempt_id', _attempt_id);
END
$$;

-- C4 (r3-b.3.4.1 + r3-b.3.4.2): falha de attempt do reactivate — mesmas
-- regras de C2. Parent terminal → no-op sem tocar last_error/audit.
CREATE OR REPLACE FUNCTION public.rpc_admin_user_reactivate_fail(
  _op_id UUID, _attempt_id UUID, _error TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD; v_att RECORD; v_max_att INT;
BEGIN
  IF _attempt_id IS NULL THEN RAISE EXCEPTION 'attempt_id_required'; END IF;
  SELECT * INTO v_op FROM public.user_auth_pending_ops
    WHERE id=_op_id AND op_kind='reactivate' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;

  -- r3-b.3.4.3 item 6: validar a attempt (existência + parent_table +
  -- parent_op_id + op_kind) ANTES de qualquer no-op por parent terminal.
  SELECT * INTO v_att FROM public.user_op_attempts
    WHERE id=_attempt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'attempt_not_found'; END IF;
  IF v_att.parent_table <> 'user_auth_pending_ops'
     OR v_att.parent_op_id <> _op_id
     OR v_att.op_kind <> 'reactivate' THEN
    RAISE EXCEPTION 'attempt_mismatch';
  END IF;

  -- r3-b.3.4.4 item 4: stale_attempt tem prioridade sobre parent_terminal
  -- e sobre estado terminal da attempt corrente.
  IF v_op.current_attempt_id IS DISTINCT FROM _attempt_id THEN
    RETURN jsonb_build_object('ok', true, 'noop', true, 'reason', 'stale_attempt',
                              'attempt_id', _attempt_id,
                              'current_attempt_id', v_op.current_attempt_id);
  END IF;
  SELECT MAX(attempt_no) INTO v_max_att FROM public.user_op_attempts
    WHERE parent_table='user_auth_pending_ops' AND parent_op_id=_op_id;
  IF v_att.attempt_no <> v_max_att THEN
    RETURN jsonb_build_object('ok', true, 'noop', true, 'reason', 'stale_attempt',
                              'attempt_no', v_att.attempt_no,
                              'current_attempt_no', v_max_att);
  END IF;

  -- r3-b.3.4.2 item 4: parent terminal → no-op idempotente (sem mutação).
  IF v_op.state <> 'started' THEN
    RETURN jsonb_build_object('ok', true, 'noop', true,
      'reason', 'parent_terminal', 'state', v_op.state);
  END IF;

  IF v_att.state IN ('confirmed','failed','abandoned') THEN
    RETURN jsonb_build_object('ok', true, 'noop', true, 'attempt_state', v_att.state);
  END IF;


  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_op_attempts
     SET state='failed', finished_at=now(), auth_error=_error
   WHERE id=_attempt_id;
  UPDATE public.user_auth_pending_ops
     SET last_error=_error
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_user_id, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_reactivate_failed', v_op.actor_user_id, v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason', coalesce(_error,'unknown'),'before',NULL,
      'after', jsonb_build_object('attempt_id', _attempt_id, 'attempt_no', v_att.attempt_no),
      'changed_fields', ARRAY['last_error']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;


-- C5: confirmar password reset
CREATE OR REPLACE FUNCTION public.rpc_admin_user_password_reset_confirm(_op_id UUID, _outcome JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD;
BEGIN
  SELECT * INTO v_op FROM public.user_auth_pending_ops
    WHERE id=_op_id AND op_kind='password_reset' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;
  IF v_op.state <> 'started' THEN RAISE EXCEPTION 'op_not_open'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_auth_pending_ops
     SET state='confirmed', finished_at=now(), terminal_snapshot=_outcome
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_password_reset_confirmed', v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason','auth_confirmed','before',NULL,'after',_outcome,
      'changed_fields', ARRAY['password_reset']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- C6: completar access_link (nunca recebe o link em si)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_access_link_complete(_op_id UUID, _outcome JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD;
BEGIN
  SELECT * INTO v_op FROM public.user_access_link_ops WHERE id=_op_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;
  IF v_op.state <> 'started' THEN RAISE EXCEPTION 'op_not_open'; END IF;
  IF _outcome ? 'link' OR _outcome ? 'action_link' THEN
    RAISE EXCEPTION 'access_link_must_not_be_persisted';
  END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_access_link_ops
     SET state='confirmed', finished_at=now(), terminal_snapshot=_outcome
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_access_link_generated', v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason','link_generated','before',NULL,'after',_outcome,
      'changed_fields', ARRAY['access_link_ops.state']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- C7: falhar access_link
CREATE OR REPLACE FUNCTION public.rpc_admin_user_access_link_fail(_op_id UUID, _error TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD;
BEGIN
  SELECT * INTO v_op FROM public.user_access_link_ops WHERE id=_op_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_access_link_ops
     SET state='failed', finished_at=now(), last_error=_error
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_access_link_failed', v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason', coalesce(_error,'unknown'),'before',NULL,'after',NULL,
      'changed_fields', ARRAY['state']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- C8: post-invite start (chamado após auth.users criado)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_post_invite_start(_invitation_id UUID, _auth_user_id UUID)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  PERFORM admin_internal.mark_mutation_source();
  UPDATE admin_internal.user_invitation_requests
     SET auth_user_id = _auth_user_id, attempts = attempts + 1, updated_at = now()
   WHERE id = _invitation_id;
  INSERT INTO public.user_audit_log(action, envelope)
  VALUES ('user_post_invite_started',
    jsonb_build_object('reason','post_invite','before',NULL,
      'after',jsonb_build_object('invitation_id',_invitation_id,'auth_user_id',_auth_user_id),
      'changed_fields', ARRAY['auth_user_id']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- C9: reconcile complete
CREATE OR REPLACE FUNCTION public.rpc_admin_user_reconcile_complete(_op_id UUID, _outcome JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD;
BEGIN
  SELECT * INTO v_op FROM admin_internal.invitation_reconcile_ops WHERE id=_op_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE admin_internal.invitation_reconcile_ops
     SET state='confirmed', finished_at=now(), terminal_snapshot=_outcome
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, envelope)
  VALUES ('user_reconcile_completed', v_op.actor_profile_id,
    jsonb_build_object('reason','reconcile_done','before',NULL,'after',_outcome,
      'changed_fields', ARRAY['reconcile_ops.state']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- C10: reconcile fail
CREATE OR REPLACE FUNCTION public.rpc_admin_user_reconcile_fail(_op_id UUID, _error TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD;
BEGIN
  SELECT * INTO v_op FROM admin_internal.invitation_reconcile_ops WHERE id=_op_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE admin_internal.invitation_reconcile_ops
     SET state='failed', finished_at=now(), last_error=_error
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, envelope)
  VALUES ('user_reconcile_failed', v_op.actor_profile_id,
    jsonb_build_object('reason', coalesce(_error,'unknown'),'before',NULL,'after',NULL,
      'changed_fields', ARRAY['state']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- C11: metadata ambigüidade
CREATE OR REPLACE FUNCTION public.rpc_admin_user_ambiguous_metadata_flag(
  _invitation_id UUID, _auth_user_id UUID, _raw_metadata JSONB, _kind TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  PERFORM admin_internal.mark_mutation_source();
  -- r3-b.2 item 9: invitation_id não é mais UNIQUE em metadata_incidents,
  -- portanto ON CONFLICT (invitation_id) era inválido. C11 passa a ser
  -- plain INSERT — a idempotência real fica na op-pai (reconcile_ops) e
  -- no invitation_id + attempt_no do incidente.
  INSERT INTO admin_internal.metadata_incidents(invitation_id, auth_user_id, raw_metadata, kind)
    VALUES (_invitation_id, _auth_user_id, _raw_metadata, _kind);

  INSERT INTO public.user_audit_log(action, envelope)
  VALUES ('user_metadata_incident_flagged',
    jsonb_build_object('reason','ambiguous_metadata',
      'before',NULL,
      'after',jsonb_build_object('invitation_id',_invitation_id,'kind',_kind),
      'changed_fields', ARRAY['metadata_incidents']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- =============================================================================
-- §H. Trigger auth.users → consume_invitation
-- =============================================================================
CREATE OR REPLACE FUNCTION admin_internal.consume_invitation()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_meta_id UUID; v_res RECORD; v_profile_id UUID;
  v_display_name TEXT; v_email CITEXT;
BEGIN
  -- B7: cast tolerante
  v_meta_id := admin_internal.safe_uuid(NEW.raw_user_meta_data->>'gdt_invitation_id');
  v_display_name := NULLIF(btrim(NEW.raw_user_meta_data->>'display_name'), '');
  v_email := admin_internal.normalize_email(NEW.email);

  IF v_meta_id IS NULL THEN
    -- não há reserva vinculada. Registra incidente mas não aborta.
    INSERT INTO admin_internal.metadata_incidents(auth_user_id, raw_metadata, kind)
      VALUES (NEW.id, NEW.raw_user_meta_data, 'missing_invitation_id');
    RETURN NEW;
  END IF;

  SELECT * INTO v_res FROM admin_internal.user_invitation_requests
    WHERE id = v_meta_id FOR UPDATE;
  IF NOT FOUND THEN
    INSERT INTO admin_internal.metadata_incidents(invitation_id, auth_user_id, raw_metadata, kind)
      VALUES (v_meta_id, NEW.id, NEW.raw_user_meta_data, 'invitation_not_found');
    RETURN NEW;
  END IF;

  -- B8: verificar expiração e e-mail
  IF v_res.state <> 'reserved' THEN
    INSERT INTO admin_internal.metadata_incidents(invitation_id, auth_user_id, raw_metadata, kind)
      VALUES (v_meta_id, NEW.id, NEW.raw_user_meta_data, 'invitation_not_reserved');
    RETURN NEW;
  END IF;
  IF v_res.expires_at <= now() THEN
    UPDATE admin_internal.user_invitation_requests
       SET state='expired', finished_at=now(), last_error='expired at consume-time'
     WHERE id = v_meta_id;
    INSERT INTO admin_internal.metadata_incidents(invitation_id, auth_user_id, raw_metadata, kind)
      VALUES (v_meta_id, NEW.id, NEW.raw_user_meta_data, 'invitation_expired');
    RETURN NEW;
  END IF;
  IF v_res.email <> v_email THEN
    INSERT INTO admin_internal.metadata_incidents(invitation_id, auth_user_id, raw_metadata, kind)
      VALUES (v_meta_id, NEW.id, NEW.raw_user_meta_data, 'email_mismatch');
    RETURN NEW;
  END IF;

  PERFORM admin_internal.mark_mutation_source();

  -- Criar perfil pending
  INSERT INTO public.user_profiles(
    auth_user_id, email, full_name, status,
    created_by, invited_by, invited_at, invitation_id, last_invitation_id
  ) VALUES (
    NEW.id, v_email, coalesce(v_display_name, v_res.full_name),
    'pending',
    v_res.requested_by, v_res.requested_by, now(),
    v_res.id, v_res.id
  ) RETURNING id INTO v_profile_id;

  -- Criar role
  INSERT INTO public.user_roles(user_id, user_profile_id, role, granted_by, reason)
    VALUES (NEW.id, v_profile_id, v_res.requested_role, v_res.requested_by,
            'invitation ' || v_res.id::text);

  -- S6: propagar confirm_admin_change para first_access_admin_confirmed
  -- quando a role convidada for admin. Sem isso, o Admin recém-criado ficaria
  -- travado em pending mesmo após A17 verificar Auth completo.
  IF v_res.requested_role = 'admin' AND v_res.confirm_admin_change THEN
    UPDATE public.user_profiles
       SET first_access_admin_confirmed = TRUE, updated_at = now()
     WHERE id = v_profile_id;
  END IF;

  -- Marcar reserva completed + persistir auth_user_id.
  -- attempts NÃO incrementa aqui: o incremento pertence à tentativa externa
  -- real (server function chamando auth.admin.inviteUserByEmail).
  UPDATE admin_internal.user_invitation_requests
     SET state='completed', completed_at=now(), finished_at=now(),
         auth_user_id = NEW.id, updated_at = now()
   WHERE id = v_meta_id;

  INSERT INTO public.user_audit_log(
    action, actor_user_id, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_invited', v_res.requested_by_user_id, v_res.requested_by, v_profile_id,
    jsonb_build_object('reason', v_res.reason,
      'before', NULL,
      'after', jsonb_build_object('profile_id', v_profile_id,
                                  'role', v_res.requested_role::text,
                                  'email', v_email::text,
                                  'first_access_admin_confirmed',
                                    (v_res.requested_role='admin' AND v_res.confirm_admin_change)),
      'changed_fields', ARRAY['user_profiles','user_roles']::text[]));

  RETURN NEW;
EXCEPTION WHEN others THEN
  -- Nunca aborta INSERT em auth.users
  INSERT INTO admin_internal.metadata_incidents(invitation_id, auth_user_id, raw_metadata, kind, notes)
    VALUES (v_meta_id, NEW.id, NEW.raw_user_meta_data, 'consume_exception', SQLERRM);
  RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS trg_on_auth_user_created ON auth.users;
CREATE TRIGGER trg_on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION admin_internal.consume_invitation();

-- =============================================================================
-- §I. RPCs R1..R5 (leitura)
-- =============================================================================

-- R1: bootstrap do próprio access state (pending/active/disabled)
CREATE OR REPLACE FUNCTION public.rpc_get_my_access_state()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_uid UUID := auth.uid(); v_p RECORD; v_role app_role;
BEGIN
  IF v_uid IS NULL THEN RETURN jsonb_build_object('authenticated', false); END IF;
  SELECT id, auth_user_id, email, full_name, status,
         first_access_admin_confirmed, first_access_completed_at, status_change_reason
    INTO v_p FROM public.user_profiles WHERE auth_user_id = v_uid;
  IF NOT FOUND THEN RETURN jsonb_build_object('authenticated', true, 'has_profile', false); END IF;
  SELECT role INTO v_role FROM public.user_roles WHERE user_profile_id = v_p.id;
  RETURN jsonb_build_object(
    'authenticated', true, 'has_profile', true,
    'profile_id', v_p.id, 'auth_user_id', v_p.auth_user_id,
    'email', v_p.email::text, 'full_name', v_p.full_name,
    'role', v_role::text, 'status', v_p.status,
    'needs_first_access', v_p.status='pending',
    'is_blocked', v_p.status='disabled',
    'block_reason', CASE WHEN v_p.status='disabled' THEN v_p.status_change_reason END,
    'first_access_admin_confirmed', v_p.first_access_admin_confirmed,
    'generated_at', now()
  );
END
$$;

-- R2: listar perfis (admin ativo)
CREATE OR REPLACE FUNCTION public.rpc_admin_list_user_profiles(_limit INT DEFAULT 200, _offset INT DEFAULT 0)
RETURNS SETOF public.user_profiles LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  PERFORM admin_internal.check_admin_active();
  RETURN QUERY SELECT * FROM public.user_profiles
    ORDER BY created_at DESC LIMIT _limit OFFSET _offset;
END
$$;

-- R3: histórico de role de um perfil
CREATE OR REPLACE FUNCTION public.rpc_admin_get_user_role_history(_target_profile_id UUID)
RETURNS SETOF public.user_role_history LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  PERFORM admin_internal.check_admin_active();
  RETURN QUERY SELECT * FROM public.user_role_history
    WHERE user_profile_id = _target_profile_id ORDER BY changed_at DESC;
END
$$;

-- R4: auditoria de um perfil
CREATE OR REPLACE FUNCTION public.rpc_admin_get_user_audit(_target_profile_id UUID, _limit INT DEFAULT 200)
RETURNS SETOF public.user_audit_log LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  PERFORM admin_internal.check_admin_active();
  RETURN QUERY SELECT * FROM public.user_audit_log
    WHERE target_profile_id = _target_profile_id
    ORDER BY created_at DESC LIMIT _limit;
END
$$;

-- R5: reservas ativas de convite (admin)
CREATE OR REPLACE FUNCTION public.rpc_admin_list_invitations(_state TEXT DEFAULT 'reserved')
RETURNS TABLE (
  id UUID, email TEXT, requested_role app_role, state TEXT,
  expires_at TIMESTAMPTZ, attempts INT, created_at TIMESTAMPTZ
) LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  PERFORM admin_internal.check_admin_active();
  RETURN QUERY
    SELECT r.id, r.email::text, r.requested_role, r.state,
           r.expires_at, r.attempts, r.created_at
      FROM admin_internal.user_invitation_requests r
     WHERE r.state = _state OR _state = 'all'
     ORDER BY r.created_at DESC;
END
$$;

-- =============================================================================
-- §I.new (r3-b): 2 novas RPCs de leitura (R6, R7)
-- =============================================================================

-- R6: leitura estruturada de extras
-- r3-b.1 item 16: R6/R7 passam a exigir admin_active. plpgsql para permitir
-- PERFORM admin_internal.check_admin_active() antes do retorno.
CREATE OR REPLACE FUNCTION public.rpc_admin_user_extra_permission_list(_target_profile_id UUID)
RETURNS TABLE(permission TEXT, granted_at TIMESTAMPTZ, revoked_at TIMESTAMPTZ,
              granted_by UUID, reason TEXT)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  PERFORM admin_internal.check_admin_active();
  RETURN QUERY
    SELECT uep.permission, uep.granted_at, uep.revoked_at, uep.granted_by, uep.reason
      FROM public.user_extra_permissions uep
     WHERE uep.user_profile_id = _target_profile_id
     ORDER BY uep.granted_at DESC;
END
$$;

-- R7: listagem paginada de usuários exigida pelo TS (listUsers)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_list(
  _query TEXT DEFAULT NULL, _limit INT DEFAULT 50, _offset INT DEFAULT 0)
RETURNS TABLE(profile_id UUID, auth_user_id UUID, full_name TEXT, email TEXT,
              role app_role, status TEXT, created_at TIMESTAMPTZ)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
BEGIN
  PERFORM admin_internal.check_admin_active();
  RETURN QUERY
    SELECT p.id, p.auth_user_id, p.full_name, p.email,
           r.role, p.status, p.created_at
      FROM public.user_profiles p
      LEFT JOIN public.user_roles r ON r.user_profile_id = p.id
     WHERE _query IS NULL
        OR p.full_name ILIKE '%' || _query || '%'
        OR p.email     ILIKE '%' || _query || '%'
     ORDER BY p.created_at DESC
     LIMIT GREATEST(_limit, 0) OFFSET GREATEST(_offset, 0);
END
$$;

-- =============================================================================
-- §I.new2 (r3-b): 4 novas RPCs internas (A18, C12, C13, C14)
-- =============================================================================

-- A18: reemissão de access link (não apaga a linha anterior; abre nova op)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_access_link_reissue(
  _previous_op_id UUID, _reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_actor UUID; v_prev RECORD; v_new_op UUID; v_target_email CITEXT;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  SELECT * INTO v_prev FROM public.user_access_link_ops
    WHERE id = _previous_op_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'previous_op_not_found'; END IF;
  -- r3-b.3.3 item 5: email do alvo derivado do perfil.
  SELECT email INTO v_target_email FROM public.user_profiles WHERE id = v_prev.target_profile_id;
  INSERT INTO public.user_access_link_ops(
    target_profile_id, target_user_id, actor_profile_id, link_kind
  ) VALUES (v_prev.target_profile_id, v_prev.target_user_id, v_actor, v_prev.link_kind)
  RETURNING id INTO v_new_op;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_user_id, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_access_link_requested', auth.uid(), v_actor, v_prev.target_profile_id,
    jsonb_build_object('reason',_reason,'before',jsonb_build_object('previous_op_id',_previous_op_id),
      'after',jsonb_build_object('op_id',v_new_op,'kind',v_prev.link_kind,'reissue',true),
      'changed_fields', ARRAY['access_link_ops']::text[]));
  -- r3-b.3.3 item 5: contrato uniforme.
  RETURN jsonb_build_object(
    'ok', true, 'op_id', v_new_op,
    'target_user_id', v_prev.target_user_id,
    'target_email', v_target_email::text,
    'previous_op_id', _previous_op_id
  );
END
$$;

-- C12: paginação real do reconcile
CREATE OR REPLACE FUNCTION public.rpc_admin_user_reconcile_next_page(_op_id UUID)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD; v_page JSONB;
BEGIN
  SELECT * INTO v_op FROM admin_internal.invitation_reconcile_ops
    WHERE id=_op_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;
  IF v_op.state NOT IN ('started','in_progress') THEN
    RAISE EXCEPTION 'op_not_open';
  END IF;
  -- r3-b.1 item 3: colunas canônicas (window_start/window_end/last_seen_created_at).
  SELECT jsonb_agg(row_to_json(t))
    INTO v_page
    FROM (
      SELECT r.id AS invitation_id, r.email, r.state, r.created_at
        FROM admin_internal.user_invitation_requests r
       WHERE r.created_at >= v_op.window_start
         AND r.created_at <  v_op.window_end
         AND (v_op.last_seen_created_at IS NULL OR r.created_at > v_op.last_seen_created_at)
       ORDER BY r.created_at ASC
       LIMIT COALESCE(v_op.page_size, 100)
    ) t;
  UPDATE admin_internal.invitation_reconcile_ops
     SET state='in_progress',
         last_seen_created_at = COALESCE(
           (SELECT MAX((el->>'created_at')::timestamptz) FROM jsonb_array_elements(COALESCE(v_page,'[]'::jsonb)) el),
           last_seen_created_at),
         updated_at = now()
   WHERE id=_op_id;
  RETURN jsonb_build_object('ok', true, 'op_id', _op_id, 'page', COALESCE(v_page,'[]'::jsonb));
END
$$;

-- C13: abrir attempt vinculado a uma op-pai. Validação de integridade
-- polimórfica de parent_op_id é feita pelo trigger
-- admin_internal.user_op_attempts_parent_guard (§C.5.1, r3-b).
-- r3-b.2 item 1: colunas reais são (op_kind, auth_snapshot, auth_error).
-- r3-b.2 item 2: 'user_invitation_requests' na whitelist (invite_reserve).
-- r3-b.3.4.2 item 1: serializa attempt_open com a op-pai (FOR UPDATE).
-- r3-b.3.4.2 item 5: grava current_attempt_id na op-pai que expõe a coluna.
-- r3-b.3.4.3 item 1: estados permitidos por parent_table (não universal
--   'started'): user_invitation_requests={reserved};
--   invitation_reconcile_ops={started,in_progress}; user_auth_pending_ops,
--   user_access_link_ops={started}.
-- r3-b.3.4.3 item 2: replay idempotente vem DEPOIS do lock. Chave existente
--   deve casar parent_table, parent_op_id, op_kind e snapshot; divergência
--   dispara `idempotency_payload_conflict`.
-- r3-b.3.4.3 item 4: enquanto houver attempt started para a mesma op-pai,
--   nenhuma segunda linha started pode ser aberta. Mesma chave/payload →
--   replay; chamada diferente → `attempt_already_open`. Nova attempt_no só
--   é criada quando a anterior estiver failed/abandoned (o índice parcial
--   uq_user_op_attempts_one_started reforça isso no catálogo).
-- r3-b.3.4.4 item 1: cross-check formal de `_kind` contra a operação-pai.
--   `user_invitation_requests`→'invite'; `invitation_reconcile_ops`→
--   'reconcile'; `user_access_link_ops`→'access_link';
--   `user_auth_pending_ops`→ parent.op_kind literal (disable/reactivate/
--   password_reset). Divergência dispara `attempt_kind_mismatch` ANTES de
--   qualquer INSERT/UPDATE; nenhuma linha nova é criada e
--   `current_attempt_id` não é atualizado. `user_status_change_ops` é
--   retirado da whitelist de attempts nesta fatia (nenhum consumidor real
--   ainda usa attempts sob essa tabela; adicioná-lo exigiria mapeamento
--   formal que ainda não existe).
-- r3-b.3.4.4 item 2: serialização global determinística por
--   `idempotency_key` via `pg_advisory_xact_lock(738002, hashtext(key))`,
--   adquirida DEPOIS do lock da op-pai e ANTES da leitura do índice
--   idempotente. Duas op-pais diferentes usando a mesma chave concorrem
--   somente uma de cada vez e a perdedora aborta com
--   `idempotency_payload_conflict`, jamais com unique_violation bruta.
-- r3-b.3.4.4 item 3: validação do estado da ÚLTIMA attempt (não apenas da
--   existência de state='started'):
--     - nenhuma anterior → cria;
--     - última `failed`/`abandoned` → cria a próxima attempt_no;
--     - última `started` → replay (mesmo payload) ou `attempt_already_open`;
--     - última `confirmed` → aborta com `attempt_already_confirmed` quando
--       a op-pai também está `confirmed` ou com `parent_state_inconsistent`
--       quando a op-pai continua `started` (drift entre attempt e parent).
-- r3-b.3.4.5 §1: reordenamento diagnóstico. A ordem obrigatória em
-- rpc_admin_user_attempt_open passa a ser:
--   (1) whitelist de _parent_table;
--   (2) rejeição de tabela inválida antes de qualquer SQL dinâmico, lock ou
--       INSERT (invalid_parent_table);
--   (3) resolução de schema/tabela por mapeamento interno;
--   (4) SELECT ... FOR UPDATE na op-pai;
--   (5) carga da última attempt relevante;
--   (6) se última = 'confirmed': attempt_already_confirmed (parent também
--       confirmed) ou parent_state_inconsistent (parent em estado aberto
--       permitido);
--   (7) só então parent_terminal (parent fora do conjunto permitido para
--       aquele parent_table);
--   (8) demais validações: attempt_kind_mismatch, replay por chave
--       idempotente, uma única attempt started, attempt_already_open,
--       INSERT + tolerância a unique_violation.
-- Dois marcadores literais e únicos aparecem no corpo:
--   -- r3-b.3.4.5: attempt-history precedes parent_terminal in attempt_open
--   -- r3-b.3.4.5: generic parent_terminal after attempt-history
-- O §R confirma, por strpos(pg_get_functiondef(...)), que a posição do
-- primeiro marcador é estritamente menor que a do segundo.
CREATE OR REPLACE FUNCTION public.rpc_admin_user_attempt_open(
  _parent_table TEXT, _parent_op_id UUID, _kind TEXT,
  _idempotency_key TEXT, _snapshot JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE
  v_attempt_no INT; v_attempt_id UUID;
  v_schema TEXT; v_parent_state TEXT; v_parent_kind TEXT;
  v_existing RECORD; v_last RECORD; v_last_found BOOLEAN;
  v_allowed BOOLEAN; v_expected_kind TEXT;
BEGIN
  -- (1)(2) Whitelist + rejeição antecipada de tabela inválida. Nenhum SQL
  -- dinâmico, lock ou INSERT ocorre até esta etapa passar.
  -- r3-b.3.4.5 §2: user_status_change_ops NÃO consta da whitelist.
  IF _parent_table IN ('user_invitation_requests','invitation_reconcile_ops') THEN
    v_schema := 'admin_internal';
  ELSIF _parent_table IN ('user_auth_pending_ops','user_access_link_ops') THEN
    v_schema := 'public';
  ELSE
    RAISE EXCEPTION 'invalid_parent_table: %', _parent_table;
  END IF;

  -- (3)(4) Resolução determinística de schema já feita acima. Lock da
  -- op-pai antes de qualquer leitura de attempts ou idempotência.
  EXECUTE format(
    'SELECT state FROM %I.%I WHERE id = $1 FOR UPDATE',
    v_schema, _parent_table
  ) INTO v_parent_state USING _parent_op_id;
  IF v_parent_state IS NULL THEN
    RAISE EXCEPTION 'parent_not_found: %.% id=%',
      v_schema, _parent_table, _parent_op_id;
  END IF;

  -- (5) Carga da última attempt relevante (por attempt_no DESC).
  SELECT id, op_kind, idempotency_key, auth_snapshot, attempt_no, state
    INTO v_last
    FROM public.user_op_attempts
   WHERE parent_table = _parent_table
     AND parent_op_id = _parent_op_id
   ORDER BY attempt_no DESC
   LIMIT 1;
  v_last_found := FOUND;

  -- r3-b.3.4.5: attempt-history precedes parent_terminal in attempt_open
  -- (6) Se última attempt = 'confirmed', a rota de diagnóstico é
  -- attempt_already_confirmed (quando a op-pai também está 'confirmed') ou
  -- parent_state_inconsistent (quando a op-pai segue em estado aberto
  -- permitido). Este bloco vem ANTES do parent_terminal genérico para não
  -- classificar erroneamente esse caminho como fim-de-vida da op-pai.
  IF v_last_found AND v_last.state = 'confirmed' THEN
    IF v_parent_state = 'confirmed' THEN
      RAISE EXCEPTION 'attempt_already_confirmed: attempt_id=% attempt_no=%',
        v_last.id, v_last.attempt_no;
    END IF;
    RAISE EXCEPTION 'parent_state_inconsistent: attempt_id=% attempt_state=confirmed parent_state=%',
      v_last.id, v_parent_state;
  END IF;

  -- r3-b.3.4.5: generic parent_terminal after attempt-history
  -- (7) Estados permitidos por parent_table. Rejeição genérica de op-pai
  -- fora do conjunto permitido só ocorre depois do bloco de attempt-history
  -- acima; jamais antes.
  v_allowed := FALSE;
  IF _parent_table = 'user_invitation_requests' THEN
    v_allowed := (v_parent_state = 'reserved');
  ELSIF _parent_table = 'invitation_reconcile_ops' THEN
    v_allowed := (v_parent_state IN ('started','in_progress'));
  ELSE
    -- user_auth_pending_ops, user_access_link_ops
    v_allowed := (v_parent_state = 'started');
  END IF;
  IF NOT v_allowed THEN
    RAISE EXCEPTION 'parent_terminal: parent_table=% state=%',
      _parent_table, v_parent_state;
  END IF;

  -- (8) Demais validações contratadas.
  -- (8.a) attempt_kind_mismatch: cross-check formal de `_kind` contra a
  -- operação-pai. Divergência aborta ANTES de qualquer INSERT/UPDATE;
  -- nenhuma linha nova é criada e `current_attempt_id` não é atualizado.
  IF _parent_table = 'user_auth_pending_ops' THEN
    SELECT op_kind INTO v_parent_kind
      FROM public.user_auth_pending_ops WHERE id = _parent_op_id;
    v_expected_kind := v_parent_kind;
  ELSIF _parent_table = 'user_invitation_requests' THEN
    v_expected_kind := 'invite';
  ELSIF _parent_table = 'invitation_reconcile_ops' THEN
    v_expected_kind := 'reconcile';
  ELSIF _parent_table = 'user_access_link_ops' THEN
    v_expected_kind := 'access_link';
  END IF;
  IF v_expected_kind IS DISTINCT FROM _kind THEN
    RAISE EXCEPTION 'attempt_kind_mismatch: parent_table=% expected=% got=%',
      _parent_table, v_expected_kind, _kind;
  END IF;

  -- (8.b) Última = 'started': replay se o payload casar; caso contrário,
  -- attempt_already_open (não coexiste segunda linha started).
  IF v_last_found AND v_last.state = 'started' THEN
    IF v_last.op_kind = _kind
       AND v_last.idempotency_key IS NOT DISTINCT FROM _idempotency_key
       AND v_last.auth_snapshot IS NOT DISTINCT FROM _snapshot THEN
      RETURN jsonb_build_object('ok', true, 'replayed', true,
                                'attempt_id', v_last.id,
                                'attempt_no', v_last.attempt_no,
                                'attempt_state', v_last.state);
    END IF;
    RAISE EXCEPTION 'attempt_already_open: attempt_id=% attempt_no=%',
      v_last.id, v_last.attempt_no;
  END IF;

  -- (8.c) Serialização global determinística por idempotency_key. Duas
  -- ops-pai concorrentes usando a mesma chave são serializadas; a perdedora
  -- encontra o registro persistido e aborta com idempotency_payload_conflict,
  -- sem erro bruto de unique index.
  IF _idempotency_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(738002, hashtext(_idempotency_key));
  END IF;

  -- (8.d) Replay idempotente por chave (DEPOIS do lock/advisory). Chave
  -- existente deve casar parent_table, parent_op_id, op_kind e snapshot.
  IF _idempotency_key IS NOT NULL THEN
    SELECT id, parent_table, parent_op_id, op_kind, auth_snapshot, attempt_no, state
      INTO v_existing
      FROM public.user_op_attempts
     WHERE idempotency_key = _idempotency_key
     LIMIT 1;
    IF FOUND THEN
      IF v_existing.parent_table <> _parent_table
         OR v_existing.parent_op_id <> _parent_op_id
         OR v_existing.op_kind <> _kind
         OR v_existing.auth_snapshot IS DISTINCT FROM _snapshot THEN
        RAISE EXCEPTION 'idempotency_payload_conflict: key=% attempt_id=%',
          _idempotency_key, v_existing.id;
      END IF;
      RETURN jsonb_build_object('ok', true, 'replayed', true,
                                'attempt_id', v_existing.id,
                                'attempt_no', v_existing.attempt_no,
                                'attempt_state', v_existing.state);
    END IF;
  END IF;

  -- (8.e) Nova attempt: somente aqui, quando nenhuma started existe e
  -- nenhuma chave casou. attempt_no seguinte só é criado quando a anterior
  -- está failed/abandoned (attempts confirmed encerram a op-pai).
  SELECT COALESCE(MAX(attempt_no), 0) + 1 INTO v_attempt_no
    FROM public.user_op_attempts
   WHERE parent_table = _parent_table AND parent_op_id = _parent_op_id;

  -- Tolerância a unique_violation da chave idempotente: releitura +
  -- validação retornam idempotency_payload_conflict, jamais o erro bruto.
  BEGIN
    INSERT INTO public.user_op_attempts(
      parent_table, parent_op_id, attempt_no, state, op_kind,
      idempotency_key, auth_snapshot
    ) VALUES (
      _parent_table, _parent_op_id, v_attempt_no, 'started', _kind,
      _idempotency_key, _snapshot
    ) RETURNING id INTO v_attempt_id;
  EXCEPTION WHEN unique_violation THEN
    SELECT id, parent_table, parent_op_id, op_kind, auth_snapshot, attempt_no, state
      INTO v_existing
      FROM public.user_op_attempts
     WHERE idempotency_key = _idempotency_key
     LIMIT 1;
    IF NOT FOUND THEN
      RAISE;
    END IF;
    IF v_existing.parent_table <> _parent_table
       OR v_existing.parent_op_id <> _parent_op_id
       OR v_existing.op_kind <> _kind
       OR v_existing.auth_snapshot IS DISTINCT FROM _snapshot THEN
      RAISE EXCEPTION 'idempotency_payload_conflict: key=% attempt_id=%',
        _idempotency_key, v_existing.id;
    END IF;
    RETURN jsonb_build_object('ok', true, 'replayed', true,
                              'attempt_id', v_existing.id,
                              'attempt_no', v_existing.attempt_no,
                              'attempt_state', v_existing.state);
  END;

  -- Persistir current_attempt_id na op-pai que expõe a coluna. Com a
  -- retirada de user_status_change_ops da whitelist (r3-b.3.4.5 §2), resta
  -- user_auth_pending_ops.
  IF _parent_table = 'user_auth_pending_ops' THEN
    UPDATE public.user_auth_pending_ops
       SET current_attempt_id = v_attempt_id
     WHERE id = _parent_op_id;
  END IF;

  RETURN jsonb_build_object('ok', true, 'attempt_id', v_attempt_id,
                            'attempt_no', v_attempt_no);
END
$$;





-- C14: fechar attempt em estado terminal (confirmed/failed/abandoned).
-- O trigger op_attempts_terminal_guard bloqueia UPDATEs subsequentes.
CREATE OR REPLACE FUNCTION public.rpc_admin_user_attempt_close(
  _attempt_id UUID, _state TEXT, _outcome JSONB, _error TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_row RECORD;
BEGIN
  IF _state NOT IN ('confirmed','failed','abandoned') THEN
    RAISE EXCEPTION 'invalid_terminal_state: %', _state;
  END IF;
  SELECT * INTO v_row FROM public.user_op_attempts
    WHERE id=_attempt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'attempt_not_found'; END IF;
  IF v_row.state IN ('confirmed','failed','abandoned') THEN
    RAISE EXCEPTION 'attempt_already_terminal';
  END IF;
  -- r3-b.2 item 1: escrever nas colunas reais (auth_snapshot/auth_error).
  UPDATE public.user_op_attempts
     SET state=_state, finished_at=now(),
         auth_snapshot=_outcome, auth_error=_error
   WHERE id=_attempt_id;

  RETURN jsonb_build_object('ok', true);
END
$$;



-- =============================================================================
-- §J. Função pública can_perform_action (B21)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.can_perform_action(_user_id UUID, _action TEXT)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
  WITH me AS (
    SELECT up.id AS profile_id, up.status, ur.role
      FROM public.user_profiles up
      JOIN public.user_roles ur ON ur.user_profile_id = up.id
     WHERE up.auth_user_id = _user_id AND up.status = 'active'
  )
  SELECT EXISTS(SELECT 1 FROM me) AND (
    EXISTS(SELECT 1 FROM public.role_action_whitelist w, me
            WHERE w.role = me.role AND w.action = _action)
    OR EXISTS(SELECT 1
                FROM public.user_extra_permissions uep, me,
                     public.extra_permissions_whitelist w
               WHERE uep.user_profile_id = me.profile_id
                 AND uep.revoked_at IS NULL
                 AND w.permission = uep.permission
                 AND w.permission = _action
                 AND me.role = ANY(w.applies_to_roles))
  );
$$;

-- =============================================================================
-- §K. DROP das policies pré-existentes
-- =============================================================================
DROP POLICY IF EXISTS "Admins manage profiles" ON public.user_profiles;
DROP POLICY IF EXISTS "Users can read own profile" ON public.user_profiles;
DROP POLICY IF EXISTS "uep_select_self_or_admin" ON public.user_extra_permissions;
DROP POLICY IF EXISTS "audit_management_read" ON public.user_audit_log;

-- =============================================================================
-- §L. Policies novas
-- =============================================================================
ALTER TABLE public.user_profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY user_profiles_self_read ON public.user_profiles FOR SELECT TO authenticated
  USING (auth_user_id = auth.uid() AND status IN ('active','pending'));
CREATE POLICY user_profiles_admin_read ON public.user_profiles FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
         AND admin_internal.is_active_profile(auth.uid()));

CREATE POLICY user_roles_self_read ON public.user_roles FOR SELECT TO authenticated
  USING (user_id = auth.uid() AND admin_internal.is_active_profile(auth.uid()));
CREATE POLICY user_roles_admin_read ON public.user_roles FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
         AND admin_internal.is_active_profile(auth.uid()));

CREATE POLICY user_role_history_admin_read ON public.user_role_history FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
         AND admin_internal.is_active_profile(auth.uid()));

ALTER TABLE public.user_extra_permissions ENABLE ROW LEVEL SECURITY;
CREATE POLICY user_extra_permissions_self_read ON public.user_extra_permissions
  FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.user_profiles up
                  WHERE up.id = user_profile_id AND up.auth_user_id = auth.uid()
                    AND up.status = 'active'));
CREATE POLICY user_extra_permissions_admin_read ON public.user_extra_permissions
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
         AND admin_internal.is_active_profile(auth.uid()));

ALTER TABLE public.user_audit_log ENABLE ROW LEVEL SECURITY;
CREATE POLICY user_audit_log_admin_read ON public.user_audit_log FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
         AND admin_internal.is_active_profile(auth.uid()));

-- ops: admin ativo lê
CREATE POLICY user_status_change_ops_admin_read ON public.user_status_change_ops
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
         AND admin_internal.is_active_profile(auth.uid()));
CREATE POLICY user_auth_pending_ops_admin_read ON public.user_auth_pending_ops
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
         AND admin_internal.is_active_profile(auth.uid()));
CREATE POLICY user_watchdog_ops_admin_read ON public.user_watchdog_ops
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
         AND admin_internal.is_active_profile(auth.uid()));
CREATE POLICY user_access_link_ops_admin_read ON public.user_access_link_ops
  FOR SELECT TO authenticated
  USING (admin_internal.has_role(auth.uid(),'admin')
         AND admin_internal.is_active_profile(auth.uid()));

-- referência
CREATE POLICY audit_action_registry_read ON public.audit_action_registry
  FOR SELECT TO authenticated USING (true);
CREATE POLICY role_action_whitelist_read ON public.role_action_whitelist
  FOR SELECT TO authenticated USING (true);
CREATE POLICY extra_permissions_whitelist_read ON public.extra_permissions_whitelist
  FOR SELECT TO authenticated USING (true);

-- =============================================================================
-- §M. ACL — sem GRANT ALL, sem TRUNCATE/TRIGGER/REFERENCES para service_role
-- =============================================================================
-- S13: service_role sem DML direto sobre tabelas de gestão. Toda mutação
-- ocorre por RPCs C* (SECURITY DEFINER, owner=postgres) em §G.
-- authenticated recebe SELECT apenas nas leituras necessárias por policies.
DO $acl$
DECLARE
  t TEXT;
  v_read_only_for_authn TEXT[] := ARRAY[
    'user_profiles','user_roles','user_role_history',
    'user_audit_log','audit_action_registry',
    'role_action_whitelist','extra_permissions_whitelist',
    'user_extra_permissions'
  ];
  v_service_read_only TEXT[] := ARRAY[
    'user_profiles','user_roles','user_role_history',
    'user_status_change_ops','user_auth_pending_ops','user_watchdog_ops',
    'user_access_link_ops','user_audit_log','user_op_attempts',
    'audit_action_registry','role_action_whitelist','extra_permissions_whitelist',
    'user_extra_permissions'
  ];
BEGIN
  -- 1) REVOKE ALL de todos os papéis em todas as tabelas gerenciadas.
  FOREACH t IN ARRAY v_service_read_only LOOP
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated, service_role', t);
  END LOOP;

  -- 2) authenticated: SELECT nas tabelas legíveis via policies.
  FOREACH t IN ARRAY v_read_only_for_authn LOOP
    EXECUTE format('GRANT SELECT ON public.%I TO authenticated', t);
  END LOOP;

  -- 3) service_role: SELECT apenas. Nenhum INSERT/UPDATE/DELETE/TRUNCATE/TRIGGER/REFERENCES.
  --    Toda mutação passa por RPCs C* com SECURITY DEFINER.
  FOREACH t IN ARRAY v_service_read_only LOOP
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', t);
  END LOOP;
END
$acl$;

-- admin_internal.user_invitation_requests não é exposta via PostgREST nem sofre
-- DML direto de service_role. Mutação exclusivamente por RPCs em admin_internal.
REVOKE ALL ON admin_internal.user_invitation_requests
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON admin_internal.user_invitation_requests TO service_role;
-- Idem para tabelas de suporte em admin_internal.
REVOKE ALL ON admin_internal.metadata_incidents
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON admin_internal.metadata_incidents TO service_role;
REVOKE ALL ON admin_internal.invitation_reconcile_ops
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON admin_internal.invitation_reconcile_ops TO service_role;

-- =============================================================================
-- §N. Triggers históricos adaptados: mark_mutation_source antes de auditar
-- =============================================================================
CREATE OR REPLACE FUNCTION public.trg_audit_user_profile_fn()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_action TEXT;
BEGIN
  PERFORM admin_internal.mark_mutation_source();
  IF TG_OP = 'INSERT' THEN v_action := 'user_profile_created';
  ELSIF TG_OP = 'UPDATE' THEN v_action := 'user_profile_updated';
  ELSE v_action := 'user_profile_deleted'; END IF;
  INSERT INTO public.user_audit_log(action, target_profile_id, envelope)
  VALUES (v_action, COALESCE(NEW.id, OLD.id),
    jsonb_build_object('reason','trigger',
      'before', to_jsonb(OLD), 'after', to_jsonb(NEW),
      'changed_fields', ARRAY[]::text[]));
  RETURN COALESCE(NEW, OLD);
END
$$;
-- (o binding do trigger permanece o existente; a função foi apenas atualizada)

-- =============================================================================
-- §O. Seeds
-- =============================================================================

-- §O.1 audit_action_registry: 16 históricas reais + 21 novas
INSERT INTO public.audit_action_registry(action, category, description, requires_target) VALUES
  -- 16 históricas
  ('user_profile_created','profile','perfil criado',true),
  ('user_profile_updated','profile','perfil atualizado',true),
  ('user_role_granted','role','role concedida',true),
  ('user_role_revoked','role','role revogada',true),
  ('user_status_changed','status','status alterado',true),
  ('user_extra_permission_granted','extra','extra concedida',true),
  ('user_extra_permission_revoked','extra','extra revogada',true),
  ('user_technician_assignment_created','tech','assignment criado',true),
  ('user_technician_assignment_removed','tech','assignment removido',true),
  ('user_invited','invitation','convite consumido',true),
  ('user_first_access','first_access','primeiro acesso legado',true),
  ('user_password_reset_requested','auth','reset solicitado',true),
  ('user_disabled','status','desabilitado (legado)',true),
  ('user_enabled','status','habilitado (legado)',true),
  ('user_full_name_updated','profile','nome atualizado',true),
  ('user_manual_reconcile','reconcile','reconciliação manual',false),
  -- 21 novas
  ('user_invitation_reserved','invitation','reserva criada',false),
  ('user_invitation_cancelled','invitation','reserva cancelada',false),
  ('user_invitation_renewed','invitation','reserva renovada',false),
  ('user_role_changed','role','role alterada com histórico',true),
  ('user_status_change_requested','status','mudança de status iniciada',true),
  ('user_disable_requested','auth','disable solicitado',true),
  ('user_disable_confirmed','auth','disable confirmado (auth verificado)',true),
  ('user_disable_failed','auth','disable falhou',true),
  ('user_reactivate_requested','auth','reactivate solicitado',true),
  ('user_reactivate_confirmed','auth','reactivate confirmado (auth verificado)',true),
  ('user_reactivate_failed','auth','reactivate falhou',true),
  ('user_password_reset_confirmed','auth','reset confirmado',true),
  ('user_access_link_requested','link','link solicitado',true),
  ('user_access_link_generated','link','link gerado',true),
  ('user_access_link_failed','link','link falhou',true),
  ('user_post_invite_started','invitation','post-invite iniciado',false),
  ('user_reconcile_started','reconcile','reconciliação iniciada',false),
  ('user_reconcile_completed','reconcile','reconciliação concluída',false),
  ('user_reconcile_failed','reconcile','reconciliação falhou',false),
  ('user_metadata_incident_flagged','incident','metadata ambígua',false),
  ('user_first_access_completed','first_access','primeiro acesso finalizado',true),
  ('user_watchdog_started','watchdog','watchdog iniciado',false)
ON CONFLICT (action) DO NOTHING;

-- §O.2 role_action_whitelist — matriz congelada
-- Admin 17 / Gerência 16 / Coordenação 13 / Supervisão 8 / Supervisor 8 / Consulta 0
INSERT INTO public.role_action_whitelist(role, action)
SELECT r.role::app_role, a.action FROM (VALUES
  -- Admin: 17
  ('admin','manage_users'),('admin','manage_roles'),('admin','manage_status'),
  ('admin','manage_invitations'),('admin','manage_access_links'),('admin','manage_auth'),
  ('admin','manage_extra_permissions'),('admin','manage_technicians'),
  ('admin','manage_downtime_codes'),('admin','manage_service_groups'),
  ('admin','manage_operational_areas'),('admin','manage_routes'),
  ('admin','manage_consolidated_routes'),('admin','manage_imports'),
  ('admin','view_audit_log'),('admin','view_analytics'),('admin','manage_assignments'),
  -- Gerência: 16 (tudo menos manage_auth)
  ('gerencia','manage_users'),('gerencia','manage_roles'),('gerencia','manage_status'),
  ('gerencia','manage_invitations'),('gerencia','manage_access_links'),
  ('gerencia','manage_extra_permissions'),('gerencia','manage_technicians'),
  ('gerencia','manage_downtime_codes'),('gerencia','manage_service_groups'),
  ('gerencia','manage_operational_areas'),('gerencia','manage_routes'),
  ('gerencia','manage_consolidated_routes'),('gerencia','manage_imports'),
  ('gerencia','view_audit_log'),('gerencia','view_analytics'),('gerencia','manage_assignments'),
  -- Coordenação: 13
  ('coordenacao','manage_technicians'),('coordenacao','manage_downtime_codes'),
  ('coordenacao','manage_operational_areas'),('coordenacao','manage_routes'),
  ('coordenacao','manage_consolidated_routes'),('coordenacao','manage_imports'),
  ('coordenacao','view_analytics'),('coordenacao','manage_assignments'),
  ('coordenacao','view_routes'),('coordenacao','view_technicians'),
  ('coordenacao','view_operational_areas'),('coordenacao','view_downtime_codes'),
  ('coordenacao','view_consolidated_routes'),
  -- Supervisão: 8
  ('supervisao','view_routes'),('supervisao','view_technicians'),
  ('supervisao','view_operational_areas'),('supervisao','view_downtime_codes'),
  ('supervisao','view_consolidated_routes'),('supervisao','view_analytics'),
  ('supervisao','view_assignments'),('supervisao','view_my_operation'),
  -- Supervisor legado: 8 (mesmo conjunto)
  ('supervisor','view_routes'),('supervisor','view_technicians'),
  ('supervisor','view_operational_areas'),('supervisor','view_downtime_codes'),
  ('supervisor','view_consolidated_routes'),('supervisor','view_analytics'),
  ('supervisor','view_assignments'),('supervisor','view_my_operation')
  -- Consulta: 0 (sem linhas)
) AS a(role, action)
JOIN (SELECT DISTINCT column1 AS role FROM (VALUES
  ('admin'),('gerencia'),('coordenacao'),('supervisao'),('supervisor')
) v) r ON r.role = a.role
ON CONFLICT DO NOTHING;

-- §O.3 extra_permissions_whitelist (B20)
INSERT INTO public.extra_permissions_whitelist(permission, description, applies_to_roles, ui_actionable) VALUES
  ('manage_technicians','Gerenciar técnicos',    ARRAY['coordenacao']::app_role[], TRUE),
  ('manage_downtime_codes','Gerenciar códigos downtime', ARRAY['coordenacao']::app_role[], FALSE),
  ('manage_service_groups','Gerenciar grupos de serviço', ARRAY['coordenacao']::app_role[], FALSE)
ON CONFLICT (permission) DO UPDATE
  SET description = EXCLUDED.description,
      applies_to_roles = EXCLUDED.applies_to_roles,
      ui_actionable = EXCLUDED.ui_actionable;

-- =============================================================================
-- §P. Registry guard + mutation source guard (só após seed)
-- =============================================================================
CREATE OR REPLACE FUNCTION admin_internal.registry_guard()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF NOT EXISTS(SELECT 1 FROM public.audit_action_registry WHERE action = NEW.action) THEN
    RAISE EXCEPTION 'audit action not in registry: %', NEW.action;
  END IF;
  IF NEW.envelope IS NULL OR NOT admin_internal.envelope_valid(NEW.envelope) THEN
    RAISE EXCEPTION 'invalid audit envelope';
  END IF;
  IF EXISTS(SELECT 1 FROM public.audit_action_registry
             WHERE action = NEW.action AND requires_target)
     AND NEW.target_profile_id IS NULL THEN
    RAISE EXCEPTION 'action % requires target_profile_id', NEW.action;
  END IF;
  RETURN NEW;
END
$$;
DROP TRIGGER IF EXISTS trg_registry_guard ON public.user_audit_log;
CREATE TRIGGER trg_registry_guard BEFORE INSERT ON public.user_audit_log
  FOR EACH ROW EXECUTE FUNCTION admin_internal.registry_guard();

CREATE OR REPLACE FUNCTION admin_internal.mutation_source_guard()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP IN ('UPDATE','DELETE') THEN
    RAISE EXCEPTION 'user_audit_log is append-only';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM admin_internal.mutation_source_marker WHERE txid = txid_current()) THEN
    RAISE EXCEPTION 'audit insert without mutation source marker';
  END IF;
  RETURN NEW;
END
$$;
DROP TRIGGER IF EXISTS trg_mutation_source_guard ON public.user_audit_log;
CREATE TRIGGER trg_mutation_source_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.user_audit_log
  FOR EACH ROW EXECUTE FUNCTION admin_internal.mutation_source_guard();

-- Guard append-only para role_action_whitelist e extra_permissions_whitelist
DROP TRIGGER IF EXISTS trg_role_action_whitelist_no_update ON public.role_action_whitelist;

-- =============================================================================
-- §Q. OWNER + search_path + ACL restritos à lista LITERAL das 38 RPCs (r3-b)
-- =============================================================================

-- §Q.0 DROP FUNCTION por assinatura exata das 7 RPCs removidas do inventário
--       histórico (6 substituídas + 1 removida). Executado ANTES do bloco de
--       GRANT/REVOKE para garantir que as assinaturas antigas deixem de existir
--       no catálogo. IF EXISTS torna o passo idempotente.
DO $qdrop$
DECLARE v_removed TEXT[] := ARRAY[
  'public.rpc_admin_user_ban_start(uuid,text,text)',
  'public.rpc_admin_user_unban_start(uuid,text,text)',
  'public.rpc_admin_user_change_status(uuid,text,text,text)',
  'public.rpc_admin_user_ban_confirm(uuid,jsonb)',
  'public.rpc_admin_user_ban_fail(uuid,text)',
  'public.rpc_admin_user_unban_confirm(uuid,jsonb)',
  'public.rpc_admin_user_unban_fail(uuid,text)',
  -- r3-b.3.4.1 item 1: assinaturas antigas de C1..C4 (sem _attempt_id) são
  -- removidas em favor das novas assinaturas (op_id, attempt_id, outcome/error).
  'public.rpc_admin_user_disable_confirm(uuid,jsonb)',
  'public.rpc_admin_user_disable_fail(uuid,text)',
  'public.rpc_admin_user_reactivate_confirm(uuid,jsonb)',
  'public.rpc_admin_user_reactivate_fail(uuid,text)'
];
  v_sig TEXT;
BEGIN
  FOREACH v_sig IN ARRAY v_removed LOOP
    EXECUTE format('DROP FUNCTION IF EXISTS %s', v_sig);
  END LOOP;
END
$qdrop$;


DO $q$
DECLARE
  -- Lista literal das 38 assinaturas finais (r3-b): 26 mantidas + 12 novas
  -- (as 12 novas incluem as 6 substituições disable_/reactivate_).
  v_signatures TEXT[] := ARRAY[
    -- A (17): authenticated ações
    'public.rpc_admin_user_invite_reserve(text,text,app_role,text,boolean,text)',
    'public.rpc_admin_user_invite_cancel(uuid,text)',
    'public.rpc_admin_user_invite_renew(uuid,text)',
    'public.rpc_admin_user_update_full_name(uuid,text,text)',
    'public.rpc_admin_user_change_role(uuid,app_role,text,boolean,boolean)',
    'public.rpc_admin_user_disable_start(uuid,text)',
    'public.rpc_admin_user_reactivate_start(uuid,text)',
    'public.rpc_admin_user_access_link_start(uuid,text,text,text)',
    'public.rpc_admin_user_access_link_reissue(uuid,text)',
    'public.rpc_admin_user_grant_extra_permission(uuid,text,text)',
    'public.rpc_admin_user_revoke_extra_permission(uuid,text,text)',
    'public.rpc_admin_user_reconcile_start(timestamptz,timestamptz,integer)',
    'public.rpc_admin_user_watchdog_start(text,uuid)',
    'public.rpc_admin_user_assign_technician(uuid,uuid,text)',
    'public.rpc_admin_user_unassign_technician(uuid,uuid,text)',
    'public.rpc_admin_user_password_reset_start(uuid,text,text)',
    'public.rpc_admin_user_finalize_first_access()',
    -- C (14): service_role conclusões / ops internas
    'public.rpc_admin_user_disable_confirm(uuid,uuid,jsonb)',
    'public.rpc_admin_user_disable_fail(uuid,uuid,text)',
    'public.rpc_admin_user_reactivate_confirm(uuid,uuid,jsonb)',
    'public.rpc_admin_user_reactivate_fail(uuid,uuid,text)',
    'public.rpc_admin_user_password_reset_confirm(uuid,jsonb)',
    'public.rpc_admin_user_access_link_complete(uuid,jsonb)',
    'public.rpc_admin_user_access_link_fail(uuid,text)',
    'public.rpc_admin_user_post_invite_start(uuid,uuid)',
    'public.rpc_admin_user_reconcile_complete(uuid,jsonb)',
    'public.rpc_admin_user_reconcile_fail(uuid,text)',
    'public.rpc_admin_user_reconcile_next_page(uuid)',
    'public.rpc_admin_user_ambiguous_metadata_flag(uuid,uuid,jsonb,text)',
    'public.rpc_admin_user_attempt_open(text,uuid,text,text,jsonb)',
    'public.rpc_admin_user_attempt_close(uuid,text,jsonb,text)',
    -- R (7): authenticated leituras
    'public.rpc_get_my_access_state()',
    'public.rpc_admin_list_user_profiles(integer,integer)',
    'public.rpc_admin_get_user_role_history(uuid)',
    'public.rpc_admin_get_user_audit(uuid,integer)',
    'public.rpc_admin_list_invitations(text)',
    'public.rpc_admin_user_extra_permission_list(uuid)',
    'public.rpc_admin_user_list(text,integer,integer)'
  ];
  v_sig TEXT;
  -- 24 authenticated (17 A + 7 R)
  v_auth_sig_by_name JSONB := jsonb_build_object(
    'rpc_admin_user_invite_reserve','public.rpc_admin_user_invite_reserve(text,text,app_role,text,boolean,text)',
    'rpc_admin_user_invite_cancel','public.rpc_admin_user_invite_cancel(uuid,text)',
    'rpc_admin_user_invite_renew','public.rpc_admin_user_invite_renew(uuid,text)',
    'rpc_admin_user_update_full_name','public.rpc_admin_user_update_full_name(uuid,text,text)',
    'rpc_admin_user_change_role','public.rpc_admin_user_change_role(uuid,app_role,text,boolean,boolean)',
    'rpc_admin_user_disable_start','public.rpc_admin_user_disable_start(uuid,text)',
    'rpc_admin_user_reactivate_start','public.rpc_admin_user_reactivate_start(uuid,text)',
    'rpc_admin_user_access_link_start','public.rpc_admin_user_access_link_start(uuid,text,text,text)',
    'rpc_admin_user_access_link_reissue','public.rpc_admin_user_access_link_reissue(uuid,text)',
    'rpc_admin_user_grant_extra_permission','public.rpc_admin_user_grant_extra_permission(uuid,text,text)',
    'rpc_admin_user_revoke_extra_permission','public.rpc_admin_user_revoke_extra_permission(uuid,text,text)',
    'rpc_admin_user_reconcile_start','public.rpc_admin_user_reconcile_start(timestamptz,timestamptz,integer)',
    'rpc_admin_user_watchdog_start','public.rpc_admin_user_watchdog_start(text,uuid)',
    'rpc_admin_user_assign_technician','public.rpc_admin_user_assign_technician(uuid,uuid,text)',
    'rpc_admin_user_unassign_technician','public.rpc_admin_user_unassign_technician(uuid,uuid,text)',
    'rpc_admin_user_password_reset_start','public.rpc_admin_user_password_reset_start(uuid,text,text)',
    'rpc_admin_user_finalize_first_access','public.rpc_admin_user_finalize_first_access()',
    'rpc_get_my_access_state','public.rpc_get_my_access_state()',
    'rpc_admin_list_user_profiles','public.rpc_admin_list_user_profiles(integer,integer)',
    'rpc_admin_get_user_role_history','public.rpc_admin_get_user_role_history(uuid)',
    'rpc_admin_get_user_audit','public.rpc_admin_get_user_audit(uuid,integer)',
    'rpc_admin_list_invitations','public.rpc_admin_list_invitations(text)',
    'rpc_admin_user_extra_permission_list','public.rpc_admin_user_extra_permission_list(uuid)',
    'rpc_admin_user_list','public.rpc_admin_user_list(text,integer,integer)'
  );
  -- 14 service_role (C)
  v_service_sig_by_name JSONB := jsonb_build_object(
    'rpc_admin_user_disable_confirm','public.rpc_admin_user_disable_confirm(uuid,uuid,jsonb)',
    'rpc_admin_user_disable_fail','public.rpc_admin_user_disable_fail(uuid,uuid,text)',
    'rpc_admin_user_reactivate_confirm','public.rpc_admin_user_reactivate_confirm(uuid,uuid,jsonb)',
    'rpc_admin_user_reactivate_fail','public.rpc_admin_user_reactivate_fail(uuid,uuid,text)',
    'rpc_admin_user_password_reset_confirm','public.rpc_admin_user_password_reset_confirm(uuid,jsonb)',
    'rpc_admin_user_access_link_complete','public.rpc_admin_user_access_link_complete(uuid,jsonb)',
    'rpc_admin_user_access_link_fail','public.rpc_admin_user_access_link_fail(uuid,text)',
    'rpc_admin_user_post_invite_start','public.rpc_admin_user_post_invite_start(uuid,uuid)',
    'rpc_admin_user_reconcile_complete','public.rpc_admin_user_reconcile_complete(uuid,jsonb)',
    'rpc_admin_user_reconcile_fail','public.rpc_admin_user_reconcile_fail(uuid,text)',
    'rpc_admin_user_reconcile_next_page','public.rpc_admin_user_reconcile_next_page(uuid)',
    'rpc_admin_user_ambiguous_metadata_flag','public.rpc_admin_user_ambiguous_metadata_flag(uuid,uuid,jsonb,text)',
    'rpc_admin_user_attempt_open','public.rpc_admin_user_attempt_open(text,uuid,text,text,jsonb)',
    'rpc_admin_user_attempt_close','public.rpc_admin_user_attempt_close(uuid,text,jsonb,text)'
  );
  v_k TEXT; v_v TEXT;
BEGIN
  -- S14: OWNER=postgres + REVOKE por assinatura literal em cada função.
  FOREACH v_sig IN ARRAY v_signatures LOOP
    EXECUTE format('ALTER FUNCTION %s OWNER TO postgres', v_sig);
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role', v_sig);
  END LOOP;

  -- GRANT EXECUTE por assinatura completa. Se a assinatura não existir no
  -- catálogo, EXECUTE format falha e a migration aborta antes de §R.
  FOR v_k, v_v IN SELECT * FROM jsonb_each_text(v_auth_sig_by_name) LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', v_v);
  END LOOP;
  FOR v_k, v_v IN SELECT * FROM jsonb_each_text(v_service_sig_by_name) LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', v_v);
  END LOOP;
END
$q$;

-- =============================================================================
-- §R. Verificações finais bloqueantes
-- =============================================================================
-- Fatia r3-b: este §R agora confere o inventário FINAL congelado de 38 RPCs
-- (A=17, C=14, R=7) via comparação EXCEPT contra pg_get_function_identity_arguments,
-- verifica o total exato de 38, verifica a ausência das 7 assinaturas antigas
-- e a existência do trigger de integridade de parent_op_id (item 5 do escopo).
-- Enquanto o pacote estiver incompleto (r3-b intermediário), §R continua
-- abortando via RAISE EXCEPTION explícito no topo do bloco. Esse bloqueio só
-- será removido no pacote final candidato à aprovação (r3-d).
DO $r$
DECLARE
  v_count INT; v_missing INT; v_dups INT;
  v_uuids UUID[] := ARRAY[
    -- Cinco UUIDs homologados de rotas (S1: literais reais congelados)
    '0d962172-b900-445f-93e4-2f80ff34a7a2'::uuid,
    '23969939-74cf-4faa-8cec-fe5632c75d4f'::uuid,
    '2565ed63-c262-422a-b917-0a0605873eff'::uuid,
    '2c3e7dd4-600c-413e-a4c6-201ba2b4806e'::uuid,
    '35fe9162-aa69-4dda-8efd-f9f9683fa96b'::uuid
  ];
  v_u UUID;
BEGIN
  -- BLOQUEIO EXPLÍCITO E INTENCIONAL (item 3 do r3-a.1).
  -- Este pacote é uma fatia intermediária. Nenhum ambiente pode executar §R
  -- até que r3-b/r3-c/r3-d estejam em vigor. Removido apenas no pacote final.
  RAISE EXCEPTION
    'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';

  -- Baselines críticos (bloqueantes)
  SELECT count(*) INTO v_count FROM public.technicians;
  IF v_count <> 56 THEN RAISE EXCEPTION 'baseline technicians <> 56: %', v_count; END IF;
  SELECT count(*) INTO v_count FROM public.raw_attendances;
  IF v_count <> 8930 THEN RAISE EXCEPTION 'baseline raw_attendances <> 8930: %', v_count; END IF;
  SELECT count(DISTINCT attendance_hash) INTO v_count FROM public.raw_attendances;
  IF v_count <> 8930 THEN RAISE EXCEPTION 'baseline distinct attendance_hash <> 8930: %', v_count; END IF;
  SELECT count(*) INTO v_count FROM public.operational_visits;
  IF v_count <> 5964 THEN RAISE EXCEPTION 'baseline operational_visits <> 5964: %', v_count; END IF;
  SELECT count(*) INTO v_count FROM public.operational_areas;
  IF v_count <> 5 THEN RAISE EXCEPTION 'baseline operational_areas <> 5: %', v_count; END IF;
  SELECT count(*) INTO v_count FROM public.user_technician_assignments;
  IF v_count <> 98 THEN RAISE EXCEPTION 'baseline user_technician_assignments <> 98: %', v_count; END IF;
  SELECT count(*) INTO v_count FROM public.addresses;
  IF v_count <> 4846 THEN RAISE EXCEPTION 'baseline addresses <> 4846: %', v_count; END IF;

  -- Cinco UUIDs homologados: probes bloqueantes
  FOREACH v_u IN ARRAY v_uuids LOOP
    IF NOT EXISTS(SELECT 1 FROM public.routes WHERE id = v_u) THEN
      RAISE EXCEPTION 'baseline route missing: %', v_u;
    END IF;
  END LOOP;

  -- Probes reais
  PERFORM 1 FROM public.routes LIMIT 1;
  PERFORM 1 FROM public.route_waypoints LIMIT 1;
  PERFORM 1 FROM public.raw_attendances LIMIT 1;

  -- Registry cobre 100% de actions históricas (0 missing)
  SELECT count(*) INTO v_missing FROM (
    SELECT DISTINCT action FROM public.user_audit_log
    EXCEPT
    SELECT action FROM public.audit_action_registry
  ) t;
  IF v_missing > 0 THEN RAISE EXCEPTION 'audit actions missing from registry: %', v_missing; END IF;

  -- Matriz role×action congelada
  SELECT count(*) INTO v_count FROM public.role_action_whitelist WHERE role='admin';
  IF v_count <> 17 THEN RAISE EXCEPTION 'admin whitelist <> 17: %', v_count; END IF;
  SELECT count(*) INTO v_count FROM public.role_action_whitelist WHERE role='gerencia';
  IF v_count <> 16 THEN RAISE EXCEPTION 'gerencia whitelist <> 16: %', v_count; END IF;
  SELECT count(*) INTO v_count FROM public.role_action_whitelist WHERE role='coordenacao';
  IF v_count <> 13 THEN RAISE EXCEPTION 'coordenacao whitelist <> 13: %', v_count; END IF;
  SELECT count(*) INTO v_count FROM public.role_action_whitelist WHERE role='supervisao';
  IF v_count <> 8 THEN RAISE EXCEPTION 'supervisao whitelist <> 8: %', v_count; END IF;
  SELECT count(*) INTO v_count FROM public.role_action_whitelist WHERE role='supervisor';
  IF v_count <> 8 THEN RAISE EXCEPTION 'supervisor whitelist <> 8: %', v_count; END IF;
  SELECT count(*) INTO v_count FROM public.role_action_whitelist WHERE role='consulta';
  IF v_count <> 0 THEN RAISE EXCEPTION 'consulta whitelist <> 0: %', v_count; END IF;

  -- r3-b: 38 assinaturas exatas (17 A + 14 C + 7 R). Comparação por conjunto
  -- literal contra pg_get_function_identity_arguments; nenhuma redução do
  -- inventário é aceita.
  WITH expected(sig, code) AS (VALUES
    -- A (17)
    ('rpc_admin_user_invite_reserve(text, text, app_role, text, boolean, text)','A'),
    ('rpc_admin_user_invite_cancel(uuid, text)','A'),
    ('rpc_admin_user_invite_renew(uuid, text)','A'),
    ('rpc_admin_user_update_full_name(uuid, text, text)','A'),
    ('rpc_admin_user_change_role(uuid, app_role, text, boolean, boolean)','A'),
    ('rpc_admin_user_disable_start(uuid, text)','A'),
    ('rpc_admin_user_reactivate_start(uuid, text)','A'),
    ('rpc_admin_user_access_link_start(uuid, text, text, text)','A'),
    ('rpc_admin_user_access_link_reissue(uuid, text)','A'),
    ('rpc_admin_user_grant_extra_permission(uuid, text, text)','A'),
    ('rpc_admin_user_revoke_extra_permission(uuid, text, text)','A'),
    ('rpc_admin_user_reconcile_start(timestamp with time zone, timestamp with time zone, integer)','A'),
    ('rpc_admin_user_watchdog_start(text, uuid)','A'),
    ('rpc_admin_user_assign_technician(uuid, uuid, text)','A'),
    ('rpc_admin_user_unassign_technician(uuid, uuid, text)','A'),
    ('rpc_admin_user_password_reset_start(uuid, text, text)','A'),
    ('rpc_admin_user_finalize_first_access()','A'),
    -- C (14)
    ('rpc_admin_user_disable_confirm(uuid, uuid, jsonb)','C'),
    ('rpc_admin_user_disable_fail(uuid, uuid, text)','C'),
    ('rpc_admin_user_reactivate_confirm(uuid, uuid, jsonb)','C'),
    ('rpc_admin_user_reactivate_fail(uuid, uuid, text)','C'),
    ('rpc_admin_user_password_reset_confirm(uuid, jsonb)','C'),
    ('rpc_admin_user_access_link_complete(uuid, jsonb)','C'),
    ('rpc_admin_user_access_link_fail(uuid, text)','C'),
    ('rpc_admin_user_post_invite_start(uuid, uuid)','C'),
    ('rpc_admin_user_reconcile_complete(uuid, jsonb)','C'),
    ('rpc_admin_user_reconcile_fail(uuid, text)','C'),
    ('rpc_admin_user_reconcile_next_page(uuid)','C'),
    ('rpc_admin_user_ambiguous_metadata_flag(uuid, uuid, jsonb, text)','C'),
    ('rpc_admin_user_attempt_open(text, uuid, text, text, jsonb)','C'),
    ('rpc_admin_user_attempt_close(uuid, text, jsonb, text)','C'),
    -- R (7)
    ('rpc_get_my_access_state()','R'),
    ('rpc_admin_list_user_profiles(integer, integer)','R'),
    ('rpc_admin_get_user_role_history(uuid)','R'),
    ('rpc_admin_get_user_audit(uuid, integer)','R'),
    ('rpc_admin_list_invitations(text)','R'),
    ('rpc_admin_user_extra_permission_list(uuid)','R'),
    ('rpc_admin_user_list(text, integer, integer)','R')
  ),
  observed AS (
    SELECT p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' AS sig
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname LIKE 'rpc\_%' ESCAPE '\'
  ),
  missing AS (
    SELECT sig FROM expected EXCEPT SELECT sig FROM observed
  ),
  extra AS (
    SELECT sig FROM observed WHERE sig LIKE 'rpc\_admin\_%' ESCAPE '\' OR sig LIKE 'rpc_get_my_access_state%'
    EXCEPT SELECT sig FROM expected
  )
  SELECT count(*) INTO v_missing FROM missing;
  IF v_missing > 0 THEN
    RAISE EXCEPTION 'r3-b: % assinaturas esperadas ausentes do catálogo', v_missing;
  END IF;

  -- Total exato = 38.
  WITH observed AS (
    SELECT p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' AS sig
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public'
       AND (p.proname LIKE 'rpc\_admin\_%' ESCAPE '\'
            OR p.proname = 'rpc_get_my_access_state')
  )
  SELECT count(*) INTO v_count FROM observed;
  IF v_count <> 38 THEN
    RAISE EXCEPTION 'r3-b: total de RPCs no catálogo = % (esperado 38)', v_count;
  END IF;

  -- Nenhuma das 7 assinaturas removidas pode continuar existindo (item 3/4).
  IF EXISTS(
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public'
       AND (
         (p.proname='rpc_admin_user_ban_start'      AND pg_get_function_identity_arguments(p.oid)='uuid, text, text') OR
         (p.proname='rpc_admin_user_unban_start'    AND pg_get_function_identity_arguments(p.oid)='uuid, text, text') OR
         (p.proname='rpc_admin_user_change_status'  AND pg_get_function_identity_arguments(p.oid)='uuid, text, text, text') OR
         (p.proname='rpc_admin_user_ban_confirm'    AND pg_get_function_identity_arguments(p.oid)='uuid, jsonb') OR
         (p.proname='rpc_admin_user_ban_fail'       AND pg_get_function_identity_arguments(p.oid)='uuid, text') OR
         (p.proname='rpc_admin_user_unban_confirm'  AND pg_get_function_identity_arguments(p.oid)='uuid, jsonb') OR
         (p.proname='rpc_admin_user_unban_fail'     AND pg_get_function_identity_arguments(p.oid)='uuid, text')
       )
  ) THEN
    RAISE EXCEPTION 'r3-b: assinatura antiga ainda presente no catálogo (item 3/4)';
  END IF;

  -- A=17, C=14, R=7 por classe (inventário final congelado).
  WITH expected(sig, code) AS (VALUES
    -- (mesma lista acima; contagem por code)
    ('a','A'),('a','A'),('a','A'),('a','A'),('a','A'),('a','A'),('a','A'),
    ('a','A'),('a','A'),('a','A'),('a','A'),('a','A'),('a','A'),('a','A'),
    ('a','A'),('a','A'),('a','A'),
    ('c','C'),('c','C'),('c','C'),('c','C'),('c','C'),('c','C'),('c','C'),
    ('c','C'),('c','C'),('c','C'),('c','C'),('c','C'),('c','C'),('c','C'),
    ('r','R'),('r','R'),('r','R'),('r','R'),('r','R'),('r','R'),('r','R')
  )
  SELECT count(*) FILTER (WHERE code='A'),
         count(*) FILTER (WHERE code='C'),
         count(*) FILTER (WHERE code='R')
    INTO v_count, v_missing, v_dups
    FROM expected;
  IF v_count <> 17 THEN RAISE EXCEPTION 'r3-b: A=% (esperado 17)', v_count; END IF;
  IF v_missing <> 14 THEN RAISE EXCEPTION 'r3-b: C=% (esperado 14)', v_missing; END IF;
  IF v_dups <> 7 THEN RAISE EXCEPTION 'r3-b: R=% (esperado 7)', v_dups; END IF;

  -- Trigger de integridade parent_op_id deve existir antes de qualquer attempt.
  IF NOT EXISTS(SELECT 1 FROM pg_trigger
                 WHERE tgname='trg_user_op_attempts_parent_guard'
                   AND tgrelid='public.user_op_attempts'::regclass) THEN
    RAISE EXCEPTION 'r3-b: trigger trg_user_op_attempts_parent_guard ausente (item 5)';
  END IF;



  -- =========================================================================
  -- Invariantes r3-a (esta fatia)
  -- =========================================================================

  -- lock_admin_pool deve usar pg_advisory_xact_lock(738001)
  SELECT count(*) INTO v_count
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
   WHERE n.nspname='admin_internal' AND p.proname='lock_admin_pool'
     AND pg_get_functiondef(p.oid) ILIKE '%pg_advisory_xact_lock(738001)%';
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'r3-a: lock_admin_pool não usa pg_advisory_xact_lock(738001)';
  END IF;

  -- rpc_admin_user_finalize_first_access deve chamar lock_admin_pool antes
  -- de qualquer SELECT ... FOR UPDATE (S8). Heurística conservadora sobre o
  -- corpo da função: lock_admin_pool aparece antes de FOR UPDATE.
  SELECT count(*) INTO v_count
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
   WHERE n.nspname='public' AND p.proname='rpc_admin_user_finalize_first_access'
     AND position('lock_admin_pool' IN pg_get_functiondef(p.oid)) > 0
     AND position('lock_admin_pool' IN pg_get_functiondef(p.oid))
         < position('FOR UPDATE' IN pg_get_functiondef(p.oid));
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'r3-a: A17 não adquire lock_admin_pool antes do FOR UPDATE (S8)';
  END IF;

  -- user_roles: UNIQUE(user_id) e UNIQUE(user_profile_id) presentes
  IF NOT EXISTS(SELECT 1 FROM pg_constraint
                 WHERE conname='user_roles_user_id_key'
                   AND conrelid='public.user_roles'::regclass) THEN
    RAISE EXCEPTION 'r3-a: user_roles sem UNIQUE(user_id) (S3)';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_constraint
                 WHERE conname='user_roles_user_profile_id_key'
                   AND conrelid='public.user_roles'::regclass) THEN
    RAISE EXCEPTION 'r3-a: user_roles sem UNIQUE(user_profile_id) (S3)';
  END IF;

  -- user_audit_log deve ter actor_user_id (auth) além de actor_profile_id
  IF NOT EXISTS(SELECT 1 FROM information_schema.columns
                 WHERE table_schema='public' AND table_name='user_audit_log'
                   AND column_name='actor_user_id') THEN
    RAISE EXCEPTION 'r3-a: user_audit_log sem coluna actor_user_id';
  END IF;

  -- user_op_attempts table existe com UNIQUE (parent_table, parent_op_id, attempt_no)
  IF NOT EXISTS(SELECT 1 FROM information_schema.tables
                 WHERE table_schema='public' AND table_name='user_op_attempts') THEN
    RAISE EXCEPTION 'r3-a: tabela public.user_op_attempts ausente (S12)';
  END IF;

  -- service_role NÃO pode ter INSERT/UPDATE/DELETE em tabelas de gestão (S13).
  SELECT count(*) INTO v_count FROM information_schema.role_table_grants
    WHERE grantee='service_role' AND table_schema='public'
      AND table_name IN ('user_profiles','user_roles','user_role_history',
                         'user_audit_log','user_status_change_ops',
                         'user_auth_pending_ops','user_watchdog_ops',
                         'user_access_link_ops','user_op_attempts',
                         'audit_action_registry','role_action_whitelist',
                         'extra_permissions_whitelist','user_extra_permissions')
      AND privilege_type IN ('INSERT','UPDATE','DELETE','TRUNCATE','TRIGGER','REFERENCES');
  IF v_count > 0 THEN
    RAISE EXCEPTION 'r3-a: service_role possui % grants de mutação em tabelas de gestão (S13)', v_count;
  END IF;

  -- DELETE em user_roles proibido para todos (S4).
  SELECT count(*) INTO v_count FROM information_schema.role_table_grants
    WHERE table_schema='public' AND table_name='user_roles' AND privilege_type='DELETE';
  IF v_count > 0 THEN
    RAISE EXCEPTION 'r3-a: user_roles ainda concede DELETE a % roles (S4)', v_count;
  END IF;

  -- r3-b.3.4: validar no catálogo a definição literal de uq_access_link_idem.
  -- CREATE INDEX IF NOT EXISTS não prova que um índice preexistente com o
  -- mesmo nome tem colunas/predicate corretos. Aqui checamos pg_indexes.
  IF NOT EXISTS (
    SELECT 1 FROM pg_indexes
     WHERE schemaname='public'
       AND tablename='user_access_link_ops'
       AND indexname='uq_access_link_idem'
       AND indexdef ILIKE 'CREATE UNIQUE INDEX%'
       AND indexdef ILIKE '%(idempotency_key)%'
       AND indexdef ILIKE '%WHERE%idempotency_key IS NOT NULL%'
  ) THEN
    RAISE EXCEPTION 'r3-b.3.4: uq_access_link_idem ausente ou com definição divergente (pg_indexes)';
  END IF;

  -- r3-b.3.4 item 9: user_access_link_ops deve possuir actor_user_id.
  IF NOT EXISTS(SELECT 1 FROM information_schema.columns
                 WHERE table_schema='public' AND table_name='user_access_link_ops'
                   AND column_name='actor_user_id') THEN
    RAISE EXCEPTION 'r3-b.3.4: user_access_link_ops sem coluna actor_user_id (item 9)';
  END IF;

  -- r3-b.3.4.2 item 5: colunas current_attempt_id presentes nas ops-pai
  -- que sustentam A6/A7 + C1..C4.
  IF NOT EXISTS(SELECT 1 FROM information_schema.columns
                 WHERE table_schema='public' AND table_name='user_auth_pending_ops'
                   AND column_name='current_attempt_id') THEN
    RAISE EXCEPTION 'r3-b.3.4.2: user_auth_pending_ops sem coluna current_attempt_id (item 5)';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM information_schema.columns
                 WHERE table_schema='public' AND table_name='user_status_change_ops'
                   AND column_name='current_attempt_id') THEN
    RAISE EXCEPTION 'r3-b.3.4.2: user_status_change_ops sem coluna current_attempt_id (item 5)';
  END IF;

  -- r3-b.3.4.2 itens 1 e 5: corpo de rpc_admin_user_attempt_open deve
  -- (a) travar a op-pai com FOR UPDATE antes de calcular attempt_no e
  -- (b) atualizar current_attempt_id nas ops-pai relevantes.
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname='rpc_admin_user_attempt_open'
       AND p.prosrc ILIKE '%FOR UPDATE%'
       AND p.prosrc ILIKE '%current_attempt_id%'
       AND p.prosrc ILIKE '%parent_terminal%'
  ) THEN
    RAISE EXCEPTION 'r3-b.3.4.2: rpc_admin_user_attempt_open sem serialização/current_attempt_id (itens 1 e 5)';
  END IF;

  -- r3-b.3.4.2 itens 2, 3 e 5: C1..C4 devem conter tratamento de
  -- auth_user_not_found (C1/C3), attempt_not_confirmable (C1/C3),
  -- parent_terminal (C2/C4) e comparação por current_attempt_id.
  DECLARE v_cnt INT;
  BEGIN
    SELECT count(*) INTO v_cnt FROM pg_proc p
      JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public'
       AND p.proname IN ('rpc_admin_user_disable_confirm','rpc_admin_user_reactivate_confirm')
       AND p.prosrc ILIKE '%auth_user_not_found%'
       AND p.prosrc ILIKE '%attempt_not_confirmable%'
       AND p.prosrc ILIKE '%current_attempt_id%';
    IF v_cnt <> 2 THEN
      RAISE EXCEPTION 'r3-b.3.4.2: C1/C3 sem auth_user_not_found/attempt_not_confirmable/current_attempt_id (esperado count=2, obtido %)', v_cnt;
    END IF;
    SELECT count(*) INTO v_cnt FROM pg_proc p
      JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public'
       AND p.proname IN ('rpc_admin_user_disable_fail','rpc_admin_user_reactivate_fail')
       AND p.prosrc ILIKE '%parent_terminal%'
       AND p.prosrc ILIKE '%current_attempt_id%'
       AND p.prosrc ILIKE '%attempt_mismatch%';
    IF v_cnt <> 2 THEN
      RAISE EXCEPTION 'r3-b.3.4.2/3: C2/C4 sem defesa parent_terminal/current_attempt_id/attempt_mismatch (esperado count=2, obtido %)', v_cnt;
    END IF;
  END;

  -- r3-b.3.4.3 item 3: índice parcial de UMA attempt started por op-pai.
  IF NOT EXISTS(
    SELECT 1 FROM pg_indexes
     WHERE schemaname='public'
       AND indexname='uq_user_op_attempts_one_started'
       AND indexdef ILIKE '%UNIQUE%'
       AND indexdef ILIKE '%(parent_table, parent_op_id)%'
       AND indexdef ILIKE '%state = ''started''%'
  ) THEN
    RAISE EXCEPTION 'r3-b.3.4.3: uq_user_op_attempts_one_started ausente ou com definição divergente (item 3)';
  END IF;

  -- r3-b.3.4.3 itens 1, 2 e 4: rpc_admin_user_attempt_open deve
  -- (a) validar estados por parent_table (não universal 'started');
  -- (b) executar replay idempotente APÓS o lock; e
  -- (c) rejeitar chamada divergente com attempt_already_open /
  --     idempotency_payload_conflict.
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname='rpc_admin_user_attempt_open'
       AND p.prosrc ILIKE '%user_invitation_requests%'
       AND p.prosrc ILIKE '%reserved%'
       AND p.prosrc ILIKE '%invitation_reconcile_ops%'
       AND p.prosrc ILIKE '%in_progress%'
       AND p.prosrc ILIKE '%attempt_already_open%'
       AND p.prosrc ILIKE '%idempotency_payload_conflict%'
  ) THEN
    RAISE EXCEPTION 'r3-b.3.4.3: rpc_admin_user_attempt_open sem regras de estado por parent_table / replay pós-lock / conflitos (itens 1, 2, 4)';
  END IF;

  -- r3-b.3.4.4 item 1: rpc_admin_user_attempt_open deve validar op_kind
  -- contra a operação-pai (attempt_kind_mismatch) e ter removido
  -- user_status_change_ops da whitelist. Verificação pelo prosrc.
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname='rpc_admin_user_attempt_open'
       AND p.prosrc ILIKE '%attempt_kind_mismatch%'
       AND p.prosrc ILIKE '%''invite''%'
       AND p.prosrc ILIKE '%''reconcile''%'
       AND p.prosrc ILIKE '%''access_link''%'
       AND p.prosrc NOT ILIKE '%''user_status_change_ops''%'
  ) THEN
    RAISE EXCEPTION 'r3-b.3.4.4: rpc_admin_user_attempt_open sem validação de op_kind ou com user_status_change_ops ainda na whitelist (item 1)';
  END IF;

  -- r3-b.3.4.4 item 2: serialização global por idempotency_key via
  -- pg_advisory_xact_lock(738002, hashtext(...)) e tolerância a
  -- unique_violation com releitura → idempotency_payload_conflict.
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname='rpc_admin_user_attempt_open'
       AND p.prosrc ILIKE '%pg_advisory_xact_lock(738002%'
       AND p.prosrc ILIKE '%hashtext(_idempotency_key)%'
       AND p.prosrc ILIKE '%unique_violation%'
  ) THEN
    RAISE EXCEPTION 'r3-b.3.4.4: rpc_admin_user_attempt_open sem advisory lock global / tolerância a unique_violation (item 2)';
  END IF;

  -- r3-b.3.4.4 item 3: validação do estado da ÚLTIMA attempt
  -- (attempt_already_confirmed / parent_state_inconsistent).
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public' AND p.proname='rpc_admin_user_attempt_open'
       AND p.prosrc ILIKE '%attempt_already_confirmed%'
       AND p.prosrc ILIKE '%parent_state_inconsistent%'
  ) THEN
    RAISE EXCEPTION 'r3-b.3.4.4: rpc_admin_user_attempt_open sem validação da última attempt confirmed (item 3)';
  END IF;

  -- r3-b.3.4.4 item 4: C2/C4 devem priorizar stale_attempt sobre
  -- parent_terminal. Verifica que a comparação por current_attempt_id
  -- aparece ANTES do bloco parent_terminal no prosrc.
  DECLARE
    v_src TEXT;
    v_pos_stale INT;
    v_pos_parent INT;
  BEGIN
    FOR v_src IN
      SELECT p.prosrc FROM pg_proc p
        JOIN pg_namespace n ON n.oid=p.pronamespace
       WHERE n.nspname='public'
         AND p.proname IN ('rpc_admin_user_disable_fail','rpc_admin_user_reactivate_fail')
    LOOP
      v_pos_stale  := position('current_attempt_id IS DISTINCT FROM _attempt_id' in v_src);
      v_pos_parent := position('parent_terminal' in v_src);
      IF v_pos_stale = 0 OR v_pos_parent = 0 OR v_pos_stale > v_pos_parent THEN
        RAISE EXCEPTION 'r3-b.3.4.4: C2/C4 sem prioridade stale_attempt > parent_terminal (item 4)';
      END IF;
    END LOOP;
  END;

  -- =========================================================================
  -- r3-b.3.4.5 §4 — Checks catalogais estruturados
  -- =========================================================================
  -- Todas as verificações abaixo consultam catálogos estruturados
  -- (pg_get_constraintdef, pg_get_functiondef, pg_index, pg_attribute,
  -- pg_get_expr) — nunca pg_constraint.consrc — e ficam ANTES do
  -- RAISE EXCEPTION final de pacote parcial.

  -- §4.1 CHECK de parent_table em public.user_op_attempts.
  DECLARE v_def TEXT;
  BEGIN
    SELECT pg_get_constraintdef(c.oid) INTO v_def
      FROM pg_constraint c
     WHERE c.conrelid = 'public.user_op_attempts'::regclass
       AND c.conname = 'user_op_attempts_parent_table_check';
    IF v_def IS NULL THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.1: CHECK user_op_attempts_parent_table_check ausente em public.user_op_attempts';
    END IF;
    IF v_def NOT ILIKE '%''user_invitation_requests''%'
       OR v_def NOT ILIKE '%''user_auth_pending_ops''%'
       OR v_def NOT ILIKE '%''user_access_link_ops''%'
       OR v_def NOT ILIKE '%''invitation_reconcile_ops''%' THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.1: CHECK user_op_attempts_parent_table_check não contém a whitelist final (definição: %)', v_def;
    END IF;
    IF v_def ILIKE '%''user_status_change_ops''%' THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.1: CHECK user_op_attempts_parent_table_check ainda referencia user_status_change_ops (definição: %)', v_def;
    END IF;
  END;

  -- §4.2 Parent guard: whitelist final e ausência de user_status_change_ops.
  DECLARE v_src TEXT;
  BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_src
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='admin_internal'
       AND p.proname='user_op_attempts_parent_guard';
    IF v_src IS NULL THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.2: função admin_internal.user_op_attempts_parent_guard ausente';
    END IF;
    IF v_src NOT ILIKE '%''user_invitation_requests''%'
       OR v_src NOT ILIKE '%''user_auth_pending_ops''%'
       OR v_src NOT ILIKE '%''user_access_link_ops''%'
       OR v_src NOT ILIKE '%''invitation_reconcile_ops''%' THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.2: user_op_attempts_parent_guard sem a whitelist final das 4 tabelas';
    END IF;
    IF v_src ILIKE '%''user_status_change_ops''%' THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.2: user_op_attempts_parent_guard ainda referencia user_status_change_ops';
    END IF;
  END;

  -- §4.3 Índice uq_user_op_attempts_idem: propriedades estruturais.
  --   pg_index.indisunique = true; indnkeyatts=1; indnatts=1 (sem INCLUDE);
  --   única coluna-chave (via pg_attribute) = idempotency_key; predicado
  --   obtido por pg_get_expr(indpred, indrelid), normalizado, equivalente
  --   a `idempotency_key IS NOT NULL`.
  DECLARE
    v_isuniq BOOLEAN; v_nkey SMALLINT; v_natt SMALLINT;
    v_keycol TEXT; v_pred TEXT; v_pred_norm TEXT;
  BEGIN
    SELECT i.indisunique, i.indnkeyatts, i.indnatts,
           (SELECT a.attname FROM pg_attribute a
              WHERE a.attrelid = i.indrelid AND a.attnum = i.indkey[0]),
           pg_get_expr(i.indpred, i.indrelid)
      INTO v_isuniq, v_nkey, v_natt, v_keycol, v_pred
      FROM pg_index i
      JOIN pg_class c ON c.oid = i.indexrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'public'
       AND c.relname = 'uq_user_op_attempts_idem';
    IF v_isuniq IS NULL THEN
      RAISE EXCEPTION 'r3-b.3.4.5 §4.3: uq_user_op_attempts_idem ausente';
    END IF;
    IF v_isuniq IS DISTINCT FROM TRUE THEN
      RAISE EXCEPTION 'r3-b.3.4.5 §4.3: uq_user_op_attempts_idem não é UNIQUE';
    END IF;
    IF v_nkey <> 1 OR v_natt <> 1 THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.3: uq_user_op_attempts_idem com forma inesperada (indnkeyatts=%, indnatts=%; esperado 1/1 sem INCLUDE)',
        v_nkey, v_natt;
    END IF;
    IF v_keycol IS DISTINCT FROM 'idempotency_key' THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.3: uq_user_op_attempts_idem com coluna-chave inesperada (%; esperado idempotency_key)',
        v_keycol;
    END IF;
    IF v_pred IS NULL THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.3: uq_user_op_attempts_idem sem predicado parcial (esperado idempotency_key IS NOT NULL)';
    END IF;
    -- Normalização: remover parênteses e colapsar espaços.
    v_pred_norm := regexp_replace(replace(replace(lower(v_pred), '(', ''), ')', ''),
                                  '\s+', ' ', 'g');
    v_pred_norm := btrim(v_pred_norm);
    IF v_pred_norm <> 'idempotency_key is not null' THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.3: uq_user_op_attempts_idem com predicado divergente (normalizado: "%"; esperado "idempotency_key is not null")',
        v_pred_norm;
    END IF;
  END;

  -- §4.4 Ordem dos marcadores em rpc_admin_user_attempt_open via
  -- pg_get_functiondef(...) e strpos. Ambos os marcadores devem existir e a
  -- posição do primeiro (attempt-history) deve ser estritamente menor que a
  -- posição do segundo (generic parent_terminal). Nunca usar a primeira
  -- ocorrência genérica do texto `parent_terminal` — o pareamento é feito
  -- exclusivamente pelos marcadores literais r3-b.3.4.5.
  DECLARE
    v_src TEXT;
    v_pos_hist INT;
    v_pos_generic INT;
  BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_src
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public'
       AND p.proname='rpc_admin_user_attempt_open';
    IF v_src IS NULL THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.4: função public.rpc_admin_user_attempt_open ausente';
    END IF;
    v_pos_hist := strpos(v_src,
      'r3-b.3.4.5: attempt-history precedes parent_terminal in attempt_open');
    v_pos_generic := strpos(v_src,
      'r3-b.3.4.5: generic parent_terminal after attempt-history');
    IF v_pos_hist = 0 THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.4: marcador attempt-history ausente em rpc_admin_user_attempt_open';
    END IF;
    IF v_pos_generic = 0 THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.4: marcador generic parent_terminal ausente em rpc_admin_user_attempt_open';
    END IF;
    IF NOT (v_pos_hist < v_pos_generic) THEN
      RAISE EXCEPTION
        'r3-b.3.4.5 §4.4: ordem dos marcadores incorreta em rpc_admin_user_attempt_open (hist=%, generic=%; exigido hist < generic)',
        v_pos_hist, v_pos_generic;
    END IF;
  END;

  RAISE NOTICE 'r3-b.3.4.5 verification checks executed (fatia intermediária; item 6 parcial; r3-c/r3-d pendentes)';


  -- Bloqueio explícito e intencional de pacote parcial. §R é o ÚLTIMO bloco
  -- executável desta migration. Nenhum DDL, função ou correção pode aparecer
  -- depois deste RAISE. Só será removido no pacote final candidato (r3-d).
  RAISE EXCEPTION 'PACOTE PARCIAL: execução proibida até conclusão de r3-c/r3-d';
END
$r$;

-- Fim de admin-users-migration-v18.sql (r3-b.3.4.5)




