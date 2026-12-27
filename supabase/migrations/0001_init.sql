-- ============================================================================
-- Dmoney Manager — Encrypted Supabase Sync Schema (E2EE via Drive appDataFolder)
-- ============================================================================
-- Run the entire file once in the Supabase Dashboard SQL Editor on a fresh
-- (or reset) project. Safe to run twice: tables and indexes use IF NOT EXISTS,
-- policies and triggers are dropped before creation, and the bucket insert
-- uses ON CONFLICT DO UPDATE.
--
-- Architecture:
--  * Exactly 3 public tables:
--      1. public.sync_records — all 14 synced app tables stored as AES-256-GCM
--         encrypted JSON envelopes. Supabase only sees routing/cursor metadata
--         (owner_id, table_name, sync_id, server_updated_at, deleted_at, key_id)
--         and opaque ciphertext. Foreign keys, amounts, notes, categories, and
--         dates live strictly inside the encrypted payload.
--      2. public.devices      — device heartbeat registry for Settings.
--      3. public.sync_prefs   — synced currency + language preferences.
--  * Private Storage bucket `receipts` — stores AES-256-GCM encrypted receipt
--    bytes (application/octet-stream), 10 MiB cap, owner-folder RLS.
--  * The 256-bit Data Encryption Key (DEK) is NEVER stored in Supabase; it is
--    stored in the user's Google Drive hidden appDataFolder and cached locally
--    in OS secure storage (Android Keystore / iOS Keychain).
-- ============================================================================

-- --------------------------------------------------------------------------
-- 1. Trigger helper: refresh server_updated_at on real changes only
-- --------------------------------------------------------------------------
create or replace function public.set_server_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (pg_catalog.to_jsonb(new) - 'server_updated_at')
     is not distinct from (pg_catalog.to_jsonb(old) - 'server_updated_at') then
    new.server_updated_at = old.server_updated_at;
    return new;
  end if;
  new.server_updated_at = pg_catalog.now();
  return new;
end;
$$;

-- Revoke direct EXECUTE on Supabase's SECURITY DEFINER event trigger function if present
do $$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    execute 'revoke execute on function public.rls_auto_enable() from public, anon, authenticated';
  end if;
end $$;

-- --------------------------------------------------------------------------
-- 2. public.sync_records — unified encrypted envelope table
-- --------------------------------------------------------------------------
create table if not exists public.sync_records (
  table_name        text        not null,
  sync_id           text        not null,
  owner_id          uuid        not null,
  server_updated_at timestamptz not null default now(),
  deleted_at        timestamptz,
  key_id            text        not null,
  ciphertext        text        not null,
  primary key (table_name, sync_id)
);

alter table public.sync_records enable row level security;

drop policy if exists sync_records_owner_all on public.sync_records;
create policy sync_records_owner_all on public.sync_records
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

revoke all on table public.sync_records from anon;

-- Composite index for RLS + per-table keyset pagination (equality columns first)
create index if not exists idx_sync_records_owner_table_updated
  on public.sync_records (owner_id, table_name, server_updated_at, sync_id);

-- Composite index for RLS + unified cross-table incremental keyset pull
create index if not exists idx_sync_records_owner_updated
  on public.sync_records (owner_id, server_updated_at, table_name, sync_id);

-- Partial index for fast live-row counts in the first-run sync preview
create index if not exists idx_sync_records_owner_table_live
  on public.sync_records (owner_id, table_name)
  where deleted_at is null;

drop trigger if exists trg_sync_records_server_updated_at on public.sync_records;
create trigger trg_sync_records_server_updated_at
  before update on public.sync_records
  for each row execute function public.set_server_updated_at();

-- --------------------------------------------------------------------------
-- 3. public.devices — device heartbeat registry
-- --------------------------------------------------------------------------
create table if not exists public.devices (
  device_id    text        primary key,
  owner_id     uuid        not null,
  label        text        not null,
  last_seen_at timestamptz not null default now(),
  app_version  text
);

alter table public.devices enable row level security;

drop policy if exists devices_owner_all on public.devices;
create policy devices_owner_all on public.devices
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

revoke all on table public.devices from anon;

create index if not exists idx_devices_owner_seen
  on public.devices (owner_id, last_seen_at desc);

-- --------------------------------------------------------------------------
-- 4. public.sync_prefs — synced currency + language preferences
-- --------------------------------------------------------------------------
create table if not exists public.sync_prefs (
  owner_id          uuid        primary key,
  currency_code     text        not null default 'IDR',
  language_code     text,
  server_updated_at timestamptz not null default now()
);

alter table public.sync_prefs enable row level security;

drop policy if exists sync_prefs_owner_all on public.sync_prefs;
create policy sync_prefs_owner_all on public.sync_prefs
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

revoke all on table public.sync_prefs from anon;

drop trigger if exists trg_sync_prefs_server_updated_at on public.sync_prefs;
create trigger trg_sync_prefs_server_updated_at
  before update on public.sync_prefs
  for each row execute function public.set_server_updated_at();

-- --------------------------------------------------------------------------
-- 5. Storage bucket `receipts` — encrypted receipt photos (10 MiB limit)
-- --------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'receipts',
  'receipts',
  false,
  10485760,
  array['application/octet-stream']
)
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists receipts_owner_folder on storage.objects;
create policy receipts_owner_folder on storage.objects
  for all to authenticated
  using (bucket_id = 'receipts' and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'receipts' and (storage.foldername(name))[1] = (select auth.uid())::text);
