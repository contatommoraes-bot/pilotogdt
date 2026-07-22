-- F0.2 POC — LOCAL AND DISPOSABLE ONLY.
-- Do NOT apply to PROJ-GDT or PROJ-EXT. Not part of production migrations.
-- Minimal schema to exercise the B2 signed-upload flow contracts of F0.3-r3.

create schema if not exists poc;

-- Reduced import_batches surface (only the fields the POC exercises).
create table if not exists poc.import_batches (
  id uuid primary key default gen_random_uuid(),
  status text not null check (status in ('running','success','error')),
  created_at timestamptz not null default now(),
  finished_at timestamptz
);

-- Content-level row (SHA-based deduplication).
create table if not exists poc.pcp_ingestions (
  id uuid primary key default gen_random_uuid(),
  source text not null check (source = 'pcp-connect'),
  internal_path text not null,
  expected_sha256 text,
  size_bytes bigint,
  object_sha256 text,
  status text not null check (status in ('reserved','uploaded','committing','committed','failed')),
  batch_id uuid references poc.import_batches(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (object_sha256)
);

-- Attempt-level row (one active reservation, replay bumps version).
create table if not exists poc.pcp_ingestion_attempts (
  id uuid primary key default gen_random_uuid(),
  ingestion_id uuid not null references poc.pcp_ingestions(id) on delete cascade,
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
  on poc.pcp_ingestion_attempts (ingestion_id)
  where state in ('reserved','processing');
