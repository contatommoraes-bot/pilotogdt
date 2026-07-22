-- F0.2 POC — LOCAL AND DISPOSABLE ONLY.
-- Do NOT apply to PROJ-GDT or PROJ-EXT. Not part of production migrations.
-- Minimal schema to exercise the B2 signed-upload flow contracts of F0.3-r3.
--
-- r1 fix: tables live in `public` because the default Supabase CLI stack only
-- exposes `public` and `graphql_public` via PostgREST.
--
-- r2 fix: ingestion is keyed by `idempotency_key` (unique) because
-- `internal_path` is now a server-derived value per F0.3-r3 baseline:
--   pcp/<reference_date>/<extracted_at_normalized>-<hash12>-<attempt_suffix>.xlsx
-- The path can only be built AFTER an attempt id exists, so we cannot use it
-- as the row lookup key any more. `internal_path` remains NOT NULL and is
-- written in the same INSERT as the attempt (server-side, transactionally).

drop table if exists public.pcp_ingestion_attempts cascade;
drop table if exists public.pcp_ingestions cascade;
drop table if exists public.import_batches cascade;

-- Reduced import_batches surface (only the fields the POC exercises).
create table public.import_batches (
  id uuid primary key default gen_random_uuid(),
  status text not null check (status in ('running','success','error')),
  created_at timestamptz not null default now(),
  finished_at timestamptz
);

-- Content-level row (SHA-based deduplication + idempotency-key lookup).
create table public.pcp_ingestions (
  id uuid primary key default gen_random_uuid(),
  source text not null check (source = 'pcp-connect'),
  idempotency_key text not null,
  reference_date date not null,
  extracted_at timestamptz not null,
  internal_path text not null,
  expected_sha256 text,
  size_bytes bigint,
  object_sha256 text,
  status text not null check (status in ('reserved','uploaded','committing','committed','failed')),
  batch_id uuid references public.import_batches(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (idempotency_key),
  unique (object_sha256)
);

-- Attempt-level row (one active reservation, replay bumps version).
create table public.pcp_ingestion_attempts (
  id uuid primary key default gen_random_uuid(),
  ingestion_id uuid not null references public.pcp_ingestions(id) on delete cascade,
  state text not null check (state in (
    'reserved','uploaded','processing','confirmed',
    'failed_retryable','failed_terminal'
  )),
  reservation_token_hash text not null,
  reservation_token_version int not null default 1,
  commit_deadline timestamptz not null,
  lease_token_hash text,
  lease_expires_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Only one live reserved/processing attempt per ingestion.
create unique index if not exists uq_pcp_attempt_live
  on public.pcp_ingestion_attempts (ingestion_id)
  where state in ('reserved','processing');

-- Grants to service_role (edge function client) — RLS not exercised in POC.
grant all on public.import_batches, public.pcp_ingestions, public.pcp_ingestion_attempts to service_role;
