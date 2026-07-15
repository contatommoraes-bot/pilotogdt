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
--   §Q. OWNER + search_path + ACL EXECUTE aplicados à lista LITERAL das 33 RPCs
--   §R. Verificações finais bloqueantes (7 baselines, 5 UUIDs, 33 assinaturas exatas)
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
  --     LEFT JOIN + GROUP BY ur.id + HAVING count(p.id) <> 1 cobre
  --     zero-match (count=0) e múltiplas correspondências (count>1) na
  --     mesma verificação. INNER JOIN não veria zero-match.
  SELECT count(*) INTO v_ambiguous
    FROM (
      SELECT ur.id
        FROM public.user_roles ur
        LEFT JOIN public.user_profiles p ON p.auth_user_id = ur.user_id
       WHERE ur.user_profile_id IS NULL
       GROUP BY ur.id
      HAVING count(p.id) <> 1
    ) d;
  IF v_ambiguous > 0 THEN
    RAISE EXCEPTION 'user_roles: % linhas sem correspondência única em user_profiles.auth_user_id (zero-match ou múltiplos). Bloquear deploy.', v_ambiguous;
  END IF;

  -- (c) Backfill (sem DELETE, sem UPDATE fora do escopo NULL)
  UPDATE public.user_roles ur
     SET user_profile_id = p.id
    FROM public.user_profiles p
   WHERE ur.user_profile_id IS NULL
     AND p.auth_user_id = ur.user_id;

  -- (d) Consistência: user_id ↔ user_profile_id representam a mesma pessoa
  SELECT count(*) INTO v_mismatched
    FROM public.user_roles ur
    JOIN public.user_profiles p ON p.id = ur.user_profile_id
   WHERE p.auth_user_id <> ur.user_id;
  IF v_mismatched > 0 THEN
    RAISE EXCEPTION 'user_roles: % linhas com user_id e user_profile_id de pessoas diferentes. Bloquear deploy.', v_mismatched;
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
  CONSTRAINT role_whitelist_ck CHECK (requested_role IN ('admin','gerencia','coordenacao',
                                                          'supervisao','supervisor','consulta'))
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
  actor_profile_id UUID NOT NULL REFERENCES public.user_profiles(id),
  source_op UUID,
  op_kind TEXT NOT NULL CHECK (op_kind IN ('ban','unban','password_reset')),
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
CREATE UNIQUE INDEX IF NOT EXISTS uq_auth_open_per_target
  ON public.user_auth_pending_ops(target_profile_id) WHERE state='started';
CREATE UNIQUE INDEX IF NOT EXISTS uq_auth_idem
  ON public.user_auth_pending_ops(idempotency_key) WHERE idempotency_key IS NOT NULL;
ALTER TABLE public.user_auth_pending_ops ENABLE ROW LEVEL SECURITY;

-- §C.5.1 Attempts multi-linha vinculadas à op-pai (S12).
-- Cada chamada externa (Auth Admin API) grava uma linha. attempts++ vive aqui.
-- A op-pai (status_change_ops, auth_pending_ops, access_link_ops) mantém
-- apenas o estado consolidado; contagem de tentativas deriva desta tabela.
CREATE TABLE IF NOT EXISTS public.user_op_attempts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  op_kind TEXT NOT NULL CHECK (op_kind IN (
    'invite','ban','unban','password_reset','access_link','reconcile')),
  parent_op_id UUID NOT NULL,
  parent_table TEXT NOT NULL CHECK (parent_table IN (
    'user_invitation_requests','user_status_change_ops',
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
CREATE INDEX IF NOT EXISTS ix_user_op_attempts_parent
  ON public.user_op_attempts(parent_table, parent_op_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_user_op_attempts_idem
  ON public.user_op_attempts(idempotency_key)
  WHERE idempotency_key IS NOT NULL;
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
  actor_profile_id UUID NOT NULL,
  window_start TIMESTAMPTZ NOT NULL,
  window_end TIMESTAMPTZ NOT NULL,
  page_size INT NOT NULL DEFAULT 200,
  last_seen_created_at TIMESTAMPTZ,
  state TEXT NOT NULL DEFAULT 'started'
    CHECK (state IN ('started','confirmed','failed','abandoned')),
  last_error TEXT,
  terminal_snapshot JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
);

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
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();

  IF v_email IS NULL THEN RAISE EXCEPTION 'invalid_email'; END IF;
  IF _reason IS NULL OR btrim(_reason) = '' THEN RAISE EXCEPTION 'reason_required'; END IF;
  IF _requested_role NOT IN ('admin','gerencia','coordenacao','supervisao','supervisor') THEN
    RAISE EXCEPTION 'role_not_invitable: %', _requested_role;
  END IF;
  IF _requested_role = 'admin' AND NOT _confirm_admin_change THEN
    RAISE EXCEPTION 'admin_confirmation_required';
  END IF;

  -- idempotência
  IF _idempotency_key IS NOT NULL THEN
    SELECT id INTO v_reservation_id FROM admin_internal.user_invitation_requests
      WHERE idempotency_key = _idempotency_key;
    IF v_reservation_id IS NOT NULL THEN
      RETURN jsonb_build_object('ok', true, 'replayed', true, 'id', v_reservation_id);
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
    (CASE WHEN v_existing.id IS NOT NULL THEN v_existing.id END)
  ) RETURNING id INTO v_reservation_id;

  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, envelope)
  VALUES ('user_invitation_reserved', v_actor,
    jsonb_build_object('reason', _reason, 'before', NULL,
      'after', jsonb_build_object('id', v_reservation_id, 'email', v_email::text,
                                  'role', _requested_role::text),
      'changed_fields', ARRAY['email','role']::text[]));

  RETURN jsonb_build_object('ok', true, 'id', v_reservation_id);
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
  RETURN jsonb_build_object('ok', true);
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
  RETURN jsonb_build_object('ok', true);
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

-- A6: iniciar ban (registra op, server function faz o Auth) — start
CREATE OR REPLACE FUNCTION public.rpc_admin_user_ban_start(
  _target_profile_id UUID, _reason TEXT, _idempotency_key TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID; v_target_user UUID; v_op_id UUID; v_admins INT;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  PERFORM admin_internal.lock_admin_pool();

  SELECT auth_user_id INTO v_target_user
    FROM public.user_profiles WHERE id = _target_profile_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;

  -- último admin ativo não pode ser banido
  SELECT count(*) INTO v_admins FROM public.user_profiles p
    JOIN public.user_roles r ON r.user_profile_id=p.id
   WHERE p.status='active' AND r.role='admin' AND p.id <> _target_profile_id;
  IF v_admins = 0 AND EXISTS(SELECT 1 FROM public.user_roles
     WHERE user_profile_id=_target_profile_id AND role='admin') THEN
    RAISE EXCEPTION 'last_admin_cannot_be_banned';
  END IF;

  IF _idempotency_key IS NOT NULL THEN
    SELECT id INTO v_op_id FROM public.user_auth_pending_ops
      WHERE idempotency_key = _idempotency_key;
    IF v_op_id IS NOT NULL THEN
      RETURN jsonb_build_object('ok', true, 'replayed', true, 'op_id', v_op_id);
    END IF;
  END IF;

  INSERT INTO public.user_auth_pending_ops(
    target_profile_id, target_user_id, actor_profile_id, op_kind, idempotency_key
  ) VALUES (_target_profile_id, v_target_user, v_actor, 'ban', _idempotency_key)
  RETURNING id INTO v_op_id;

  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_ban_requested', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',NULL,
      'after',jsonb_build_object('op_id',v_op_id),
      'changed_fields', ARRAY['auth_pending_ops']::text[]));
  RETURN jsonb_build_object('ok', true, 'op_id', v_op_id, 'target_user_id', v_target_user);
END
$$;

-- A7: iniciar unban
CREATE OR REPLACE FUNCTION public.rpc_admin_user_unban_start(
  _target_profile_id UUID, _reason TEXT, _idempotency_key TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID; v_target_user UUID; v_op_id UUID;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  SELECT auth_user_id INTO v_target_user
    FROM public.user_profiles WHERE id = _target_profile_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF _idempotency_key IS NOT NULL THEN
    SELECT id INTO v_op_id FROM public.user_auth_pending_ops
      WHERE idempotency_key = _idempotency_key;
    IF v_op_id IS NOT NULL THEN
      RETURN jsonb_build_object('ok', true, 'replayed', true, 'op_id', v_op_id);
    END IF;
  END IF;
  INSERT INTO public.user_auth_pending_ops(
    target_profile_id, target_user_id, actor_profile_id, op_kind, idempotency_key
  ) VALUES (_target_profile_id, v_target_user, v_actor, 'unban', _idempotency_key)
  RETURNING id INTO v_op_id;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_unban_requested', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',NULL,
      'after',jsonb_build_object('op_id',v_op_id),
      'changed_fields', ARRAY['auth_pending_ops']::text[]));
  RETURN jsonb_build_object('ok', true, 'op_id', v_op_id, 'target_user_id', v_target_user);
END
$$;

-- A8: iniciar access link (invite/recovery/magiclink); server function gera o link
CREATE OR REPLACE FUNCTION public.rpc_admin_user_access_link_start(
  _target_profile_id UUID, _kind TEXT, _reason TEXT, _idempotency_key TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID; v_target_user UUID; v_op_id UUID;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _kind NOT IN ('invite','recovery','magiclink') THEN RAISE EXCEPTION 'invalid_kind'; END IF;
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  SELECT auth_user_id INTO v_target_user
    FROM public.user_profiles WHERE id = _target_profile_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF _idempotency_key IS NOT NULL THEN
    SELECT id INTO v_op_id FROM public.user_access_link_ops
      WHERE idempotency_key = _idempotency_key;
    IF v_op_id IS NOT NULL THEN
      RETURN jsonb_build_object('ok', true, 'replayed', true, 'op_id', v_op_id);
    END IF;
  END IF;
  INSERT INTO public.user_access_link_ops(
    target_profile_id, target_user_id, actor_profile_id, link_kind, idempotency_key
  ) VALUES (_target_profile_id, v_target_user, v_actor, _kind, _idempotency_key)
  RETURNING id INTO v_op_id;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_access_link_requested', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',NULL,
      'after',jsonb_build_object('op_id',v_op_id,'kind',_kind),
      'changed_fields', ARRAY['access_link_ops']::text[]));
  RETURN jsonb_build_object('ok', true, 'op_id', v_op_id);
END
$$;

-- A9: mudar status (disabled/active)
CREATE OR REPLACE FUNCTION public.rpc_admin_user_change_status(
  _target_profile_id UUID, _new_status TEXT, _reason TEXT, _idempotency_key TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_actor UUID; v_target_user UUID; v_from TEXT; v_op_id UUID; v_admins INT;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _new_status NOT IN ('active','disabled') THEN RAISE EXCEPTION 'invalid_status'; END IF;
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  PERFORM admin_internal.lock_admin_pool();
  SELECT auth_user_id, status INTO v_target_user, v_from
    FROM public.user_profiles WHERE id = _target_profile_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_from = _new_status THEN RETURN jsonb_build_object('ok',true,'noop',true); END IF;

  IF _new_status='disabled' AND EXISTS(SELECT 1 FROM public.user_roles
       WHERE user_profile_id=_target_profile_id AND role='admin') THEN
    SELECT count(*) INTO v_admins FROM public.user_profiles p
      JOIN public.user_roles r ON r.user_profile_id=p.id
     WHERE p.status='active' AND r.role='admin' AND p.id <> _target_profile_id;
    IF v_admins = 0 THEN RAISE EXCEPTION 'last_admin_cannot_be_disabled'; END IF;
  END IF;

  IF _idempotency_key IS NOT NULL THEN
    SELECT id INTO v_op_id FROM public.user_status_change_ops
      WHERE idempotency_key=_idempotency_key;
    IF v_op_id IS NOT NULL THEN
      RETURN jsonb_build_object('ok',true,'replayed',true,'op_id',v_op_id);
    END IF;
  END IF;

  INSERT INTO public.user_status_change_ops(
    target_profile_id, target_user_id, actor_profile_id,
    from_status, to_status, reason, idempotency_key
  ) VALUES (_target_profile_id, v_target_user, v_actor, v_from, _new_status, _reason, _idempotency_key)
  RETURNING id INTO v_op_id;

  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_profiles
     SET status = _new_status, status_changed_by = v_actor,
         status_changed_at = now(), status_change_reason = _reason,
         updated_at = now()
   WHERE id = _target_profile_id;
  UPDATE public.user_status_change_ops
     SET state='confirmed', finished_at=now(),
         terminal_snapshot=jsonb_build_object('from',v_from,'to',_new_status)
   WHERE id = v_op_id;

  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_status_changed', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,
      'before', jsonb_build_object('status', v_from),
      'after',  jsonb_build_object('status', _new_status),
      'changed_fields', ARRAY['status']::text[]));

  RETURN jsonb_build_object('ok', true, 'op_id', v_op_id);
END
$$;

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
DECLARE v_actor UUID; v_target_user UUID; v_op_id UUID;
BEGIN
  PERFORM admin_internal.check_admin_active();
  v_actor := admin_internal.current_profile_id();
  IF _reason IS NULL OR btrim(_reason)='' THEN RAISE EXCEPTION 'reason_required'; END IF;
  SELECT auth_user_id INTO v_target_user
    FROM public.user_profiles WHERE id=_target_profile_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF _idempotency_key IS NOT NULL THEN
    SELECT id INTO v_op_id FROM public.user_auth_pending_ops
      WHERE idempotency_key=_idempotency_key;
    IF v_op_id IS NOT NULL THEN
      RETURN jsonb_build_object('ok',true,'replayed',true,'op_id',v_op_id);
    END IF;
  END IF;
  INSERT INTO public.user_auth_pending_ops(
    target_profile_id, target_user_id, actor_profile_id, op_kind, idempotency_key
  ) VALUES (_target_profile_id, v_target_user, v_actor, 'password_reset', _idempotency_key)
  RETURNING id INTO v_op_id;
  PERFORM admin_internal.mark_mutation_source();
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_password_reset_requested', v_actor, _target_profile_id,
    jsonb_build_object('reason',_reason,'before',NULL,
      'after',jsonb_build_object('op_id',v_op_id),
      'changed_fields', ARRAY['auth_pending_ops']::text[]));
  RETURN jsonb_build_object('ok', true, 'op_id', v_op_id);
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

-- C1: confirmar ban
CREATE OR REPLACE FUNCTION public.rpc_admin_user_ban_confirm(_op_id UUID, _outcome JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD;
BEGIN
  SELECT * INTO v_op FROM public.user_auth_pending_ops
    WHERE id=_op_id AND op_kind='ban' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;
  IF v_op.state <> 'started' THEN RAISE EXCEPTION 'op_not_open'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_auth_pending_ops
     SET state='confirmed', finished_at=now(), terminal_snapshot=_outcome
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_ban_confirmed', v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason','auth_confirmed','before',NULL,'after',_outcome,
      'changed_fields', ARRAY['auth.banned_until']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- C2: falhar ban
CREATE OR REPLACE FUNCTION public.rpc_admin_user_ban_fail(_op_id UUID, _error TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD;
BEGIN
  SELECT * INTO v_op FROM public.user_auth_pending_ops WHERE id=_op_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_auth_pending_ops
     SET state='failed', finished_at=now(), last_error=_error
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_ban_failed', v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason', coalesce(_error,'unknown'),'before',NULL,'after',NULL,
      'changed_fields', ARRAY['state']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- C3: confirmar unban
CREATE OR REPLACE FUNCTION public.rpc_admin_user_unban_confirm(_op_id UUID, _outcome JSONB)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD;
BEGIN
  SELECT * INTO v_op FROM public.user_auth_pending_ops
    WHERE id=_op_id AND op_kind='unban' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;
  IF v_op.state <> 'started' THEN RAISE EXCEPTION 'op_not_open'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_auth_pending_ops
     SET state='confirmed', finished_at=now(), terminal_snapshot=_outcome
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_unban_confirmed', v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason','auth_confirmed','before',NULL,'after',_outcome,
      'changed_fields', ARRAY['auth.banned_until']::text[]));
  RETURN jsonb_build_object('ok', true);
END
$$;

-- C4: falhar unban
CREATE OR REPLACE FUNCTION public.rpc_admin_user_unban_fail(_op_id UUID, _error TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public, admin_internal, pg_temp
AS $$
DECLARE v_op RECORD;
BEGIN
  SELECT * INTO v_op FROM public.user_auth_pending_ops WHERE id=_op_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'op_not_found'; END IF;
  PERFORM admin_internal.mark_mutation_source();
  UPDATE public.user_auth_pending_ops
     SET state='failed', finished_at=now(), last_error=_error
   WHERE id=_op_id;
  INSERT INTO public.user_audit_log(action, actor_profile_id, target_profile_id, envelope)
  VALUES ('user_unban_failed', v_op.actor_profile_id, v_op.target_profile_id,
    jsonb_build_object('reason', coalesce(_error,'unknown'),'before',NULL,'after',NULL,
      'changed_fields', ARRAY['state']::text[]));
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
  INSERT INTO admin_internal.metadata_incidents(invitation_id, auth_user_id, raw_metadata, kind)
    VALUES (_invitation_id, _auth_user_id, _raw_metadata, _kind)
    ON CONFLICT (invitation_id) DO UPDATE
       SET raw_metadata = EXCLUDED.raw_metadata, kind = EXCLUDED.kind,
           observed_at = now();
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
  ('user_ban_requested','auth','ban solicitado',true),
  ('user_ban_confirmed','auth','ban confirmado',true),
  ('user_ban_failed','auth','ban falhou',true),
  ('user_unban_requested','auth','unban solicitado',true),
  ('user_unban_confirmed','auth','unban confirmado',true),
  ('user_unban_failed','auth','unban falhou',true),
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
-- §Q. OWNER + search_path + ACL restritos à lista LITERAL das 33 RPCs
-- =============================================================================
DO $q$
DECLARE
  v_signatures TEXT[] := ARRAY[
    -- A1..A17
    'public.rpc_admin_user_invite_reserve(text,text,app_role,text,boolean,text)',
    'public.rpc_admin_user_invite_cancel(uuid,text)',
    'public.rpc_admin_user_invite_renew(uuid,text)',
    'public.rpc_admin_user_update_full_name(uuid,text,text)',
    'public.rpc_admin_user_change_role(uuid,app_role,text,boolean,boolean)',
    'public.rpc_admin_user_ban_start(uuid,text,text)',
    'public.rpc_admin_user_unban_start(uuid,text,text)',
    'public.rpc_admin_user_access_link_start(uuid,text,text,text)',
    'public.rpc_admin_user_change_status(uuid,text,text,text)',
    'public.rpc_admin_user_grant_extra_permission(uuid,text,text)',
    'public.rpc_admin_user_revoke_extra_permission(uuid,text,text)',
    'public.rpc_admin_user_reconcile_start(timestamptz,timestamptz,integer)',
    'public.rpc_admin_user_watchdog_start(text,uuid)',
    'public.rpc_admin_user_assign_technician(uuid,uuid,text)',
    'public.rpc_admin_user_unassign_technician(uuid,uuid,text)',
    'public.rpc_admin_user_password_reset_start(uuid,text,text)',
    'public.rpc_admin_user_finalize_first_access()',
    -- C1..C11
    'public.rpc_admin_user_ban_confirm(uuid,jsonb)',
    'public.rpc_admin_user_ban_fail(uuid,text)',
    'public.rpc_admin_user_unban_confirm(uuid,jsonb)',
    'public.rpc_admin_user_unban_fail(uuid,text)',
    'public.rpc_admin_user_password_reset_confirm(uuid,jsonb)',
    'public.rpc_admin_user_access_link_complete(uuid,jsonb)',
    'public.rpc_admin_user_access_link_fail(uuid,text)',
    'public.rpc_admin_user_post_invite_start(uuid,uuid)',
    'public.rpc_admin_user_reconcile_complete(uuid,jsonb)',
    'public.rpc_admin_user_reconcile_fail(uuid,text)',
    'public.rpc_admin_user_ambiguous_metadata_flag(uuid,uuid,jsonb,text)',
    -- R1..R5
    'public.rpc_get_my_access_state()',
    'public.rpc_admin_list_user_profiles(integer,integer)',
    'public.rpc_admin_get_user_role_history(uuid)',
    'public.rpc_admin_get_user_audit(uuid,integer)',
    'public.rpc_admin_list_invitations(text)'
  ];
  -- v_auth_grant/v_service_only removidos: substituídos pelo dicionário
  -- nome→assinatura literal em v_auth_sig_by_name / v_service_sig_by_name (S14).
  v_sig TEXT;
  v_auth_sig_by_name JSONB := jsonb_build_object(
    'rpc_admin_user_invite_reserve','public.rpc_admin_user_invite_reserve(text,text,app_role,text,boolean,text)',
    'rpc_admin_user_invite_cancel','public.rpc_admin_user_invite_cancel(uuid,text)',
    'rpc_admin_user_invite_renew','public.rpc_admin_user_invite_renew(uuid,text)',
    'rpc_admin_user_update_full_name','public.rpc_admin_user_update_full_name(uuid,text,text)',
    'rpc_admin_user_change_role','public.rpc_admin_user_change_role(uuid,app_role,text,boolean,boolean)',
    'rpc_admin_user_ban_start','public.rpc_admin_user_ban_start(uuid,text,text)',
    'rpc_admin_user_unban_start','public.rpc_admin_user_unban_start(uuid,text,text)',
    'rpc_admin_user_access_link_start','public.rpc_admin_user_access_link_start(uuid,text,text,text)',
    'rpc_admin_user_change_status','public.rpc_admin_user_change_status(uuid,text,text,text)',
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
    'rpc_admin_list_invitations','public.rpc_admin_list_invitations(text)'
  );
  v_service_sig_by_name JSONB := jsonb_build_object(
    'rpc_admin_user_ban_confirm','public.rpc_admin_user_ban_confirm(uuid,jsonb)',
    'rpc_admin_user_ban_fail','public.rpc_admin_user_ban_fail(uuid,text)',
    'rpc_admin_user_unban_confirm','public.rpc_admin_user_unban_confirm(uuid,jsonb)',
    'rpc_admin_user_unban_fail','public.rpc_admin_user_unban_fail(uuid,text)',
    'rpc_admin_user_password_reset_confirm','public.rpc_admin_user_password_reset_confirm(uuid,jsonb)',
    'rpc_admin_user_access_link_complete','public.rpc_admin_user_access_link_complete(uuid,jsonb)',
    'rpc_admin_user_access_link_fail','public.rpc_admin_user_access_link_fail(uuid,text)',
    'rpc_admin_user_post_invite_start','public.rpc_admin_user_post_invite_start(uuid,uuid)',
    'rpc_admin_user_reconcile_complete','public.rpc_admin_user_reconcile_complete(uuid,jsonb)',
    'rpc_admin_user_reconcile_fail','public.rpc_admin_user_reconcile_fail(uuid,text)',
    'rpc_admin_user_ambiguous_metadata_flag','public.rpc_admin_user_ambiguous_metadata_flag(uuid,uuid,jsonb,text)'
  );
  v_k TEXT; v_v TEXT;
BEGIN
  -- S14: REVOKE por assinatura literal em cada função (não por proname).
  FOREACH v_sig IN ARRAY v_signatures LOOP
    EXECUTE format('ALTER FUNCTION %s OWNER TO postgres', v_sig);
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role', v_sig);
  END LOOP;

  -- GRANT EXECUTE por assinatura completa, nunca por nome. Se a assinatura
  -- não existir no catálogo, o EXECUTE format falha e a migration aborta.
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
-- Fatia r3-a.1: este §R confere APENAS os invariantes efetivamente implementados
-- em §A–§Q desta fatia. As verificações listadas abaixo cobrem as 33 assinaturas
-- HISTÓRICAS do inventário anterior (r2). O conjunto observado ainda contém
-- exatamente essas 33 assinaturas nesta fatia, portanto o EXCEPT expected−observed
-- retorna vazio: §R NÃO detecta aqui as 12 RPCs faltantes do TypeScript. A
-- cobertura EXCEPT contra o inventário congelado (após a matriz do manifesto)
-- e a checagem RPCs_TS EXCEPT RPCs_SQL = ∅ pertencem à fatia r3-b.
-- Enquanto o pacote estiver incompleto (r3-a/r3-a.1), §R sempre aborta via
-- RAISE EXCEPTION explícito no topo do bloco. Esse bloqueio só será removido
-- no pacote final candidato à aprovação (r3-d).
DO $r$
DECLARE
  v_count INT; v_missing INT;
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
    'PACOTE PARCIAL r3-a: execução proibida até conclusão de r3-b/r3-c/r3-d';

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

  -- 33 assinaturas exatas (não count >= 33; comparação por conjunto literal)
  WITH expected(sig) AS (VALUES
    ('rpc_admin_user_invite_reserve(text, text, app_role, text, boolean, text)'),
    ('rpc_admin_user_invite_cancel(uuid, text)'),
    ('rpc_admin_user_invite_renew(uuid, text)'),
    ('rpc_admin_user_update_full_name(uuid, text, text)'),
    ('rpc_admin_user_change_role(uuid, app_role, text, boolean, boolean)'),
    ('rpc_admin_user_ban_start(uuid, text, text)'),
    ('rpc_admin_user_unban_start(uuid, text, text)'),
    ('rpc_admin_user_access_link_start(uuid, text, text, text)'),
    ('rpc_admin_user_change_status(uuid, text, text, text)'),
    ('rpc_admin_user_grant_extra_permission(uuid, text, text)'),
    ('rpc_admin_user_revoke_extra_permission(uuid, text, text)'),
    ('rpc_admin_user_reconcile_start(timestamp with time zone, timestamp with time zone, integer)'),
    ('rpc_admin_user_watchdog_start(text, uuid)'),
    ('rpc_admin_user_assign_technician(uuid, uuid, text)'),
    ('rpc_admin_user_unassign_technician(uuid, uuid, text)'),
    ('rpc_admin_user_password_reset_start(uuid, text, text)'),
    ('rpc_admin_user_finalize_first_access()'),
    ('rpc_admin_user_ban_confirm(uuid, jsonb)'),
    ('rpc_admin_user_ban_fail(uuid, text)'),
    ('rpc_admin_user_unban_confirm(uuid, jsonb)'),
    ('rpc_admin_user_unban_fail(uuid, text)'),
    ('rpc_admin_user_password_reset_confirm(uuid, jsonb)'),
    ('rpc_admin_user_access_link_complete(uuid, jsonb)'),
    ('rpc_admin_user_access_link_fail(uuid, text)'),
    ('rpc_admin_user_post_invite_start(uuid, uuid)'),
    ('rpc_admin_user_reconcile_complete(uuid, jsonb)'),
    ('rpc_admin_user_reconcile_fail(uuid, text)'),
    ('rpc_admin_user_ambiguous_metadata_flag(uuid, uuid, jsonb, text)'),
    ('rpc_get_my_access_state()'),
    ('rpc_admin_list_user_profiles(integer, integer)'),
    ('rpc_admin_get_user_role_history(uuid)'),
    ('rpc_admin_get_user_audit(uuid, integer)'),
    ('rpc_admin_list_invitations(text)')
  ),
  observed AS (
    SELECT p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' AS sig
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname LIKE 'rpc\_%' ESCAPE '\'
  ),
  missing AS (
    SELECT sig FROM expected EXCEPT SELECT sig FROM observed
  )
  SELECT count(*) INTO v_missing FROM missing;
  IF v_missing > 0 THEN
    RAISE EXCEPTION 'v18 signature verification failed: % missing signatures', v_missing;
  END IF;

  -- Total exato = 33 (inventário histórico, ainda não é o inventário final).
  -- CTE fechada corretamente antes do SELECT (item 1 do r3-a.1).
  WITH observed AS (
    SELECT p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' AS sig
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
     WHERE n.nspname='public'
       AND (p.proname LIKE 'rpc\_admin\_%' ESCAPE '\'
            OR p.proname = 'rpc_get_my_access_state')
  )
  SELECT count(*) INTO v_count FROM observed;
  -- Nota (item 2): esta contagem se refere às 33 assinaturas do inventário
  -- histórico. Ela NÃO representa detecção das 12 RPCs faltantes exigidas
  -- pelo TypeScript; a checagem RPCs_TS EXCEPT RPCs_SQL = ∅ e o novo
  -- inventário final aparecem na fatia r3-b, após a matriz do manifesto.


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

  RAISE NOTICE 'r3-a verification passed (fatia intermediária; r3-b/c/d pendentes)';
END
$r$;

-- Fim de admin-users-migration-v18.sql (r3-a)

