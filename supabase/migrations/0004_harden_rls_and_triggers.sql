-- ============================================================================
-- 0004_harden_rls_and_triggers.sql — RLS, trigger, and Storage hardening
-- Run after 0003_prefs.sql (0001 first, then 0002, 0003, 0004).
-- Idempotent (safe to run twice).
--
-- Addresses Supabase database linter findings and aligns live DB state:
--  1. Updates public.set_server_updated_at() with the no-op guard and fixed
--     empty search_path.
--  2. Revokes direct EXECUTE on Supabase's SECURITY DEFINER event trigger
--     function public.rls_auto_enable() from public/anon/authenticated.
--  3. Scopes all 16 public table RLS policies and storage.objects policy
--     TO authenticated with (select auth.uid()) to avoid per-row initplan
--     re-evaluation.
--  4. Revokes unused anon table privileges across all 16 public sync tables.
--  5. Configures a 10 MiB file size cap and image MIME allowlist on the
--     private receipts Storage bucket.
-- ============================================================================

-- 1. Update set_server_updated_at() with the v3.0.7 no-op guard and a fixed empty search_path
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

-- 2. Revoke direct EXECUTE on Supabase's SECURITY DEFINER event trigger function public.rls_auto_enable()
do $$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    execute 'revoke execute on function public.rls_auto_enable() from public, anon, authenticated';
  end if;
end $$;

-- 3. Scope all 16 public table RLS policies TO authenticated and wrap auth.uid() in (select auth.uid())
--    to eliminate per-row re-evaluation (auth_rls_initplan).
drop policy if exists accounts_owner_all on public.accounts;
create policy accounts_owner_all on public.accounts
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists categories_owner_all on public.categories;
create policy categories_owner_all on public.categories
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists goals_owner_all on public.goals;
create policy goals_owner_all on public.goals
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists wallets_owner_all on public.wallets;
create policy wallets_owner_all on public.wallets
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists installment_plans_owner_all on public.installment_plans;
create policy installment_plans_owner_all on public.installment_plans
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists debts_owner_all on public.debts;
create policy debts_owner_all on public.debts
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists debt_payments_owner_all on public.debt_payments;
create policy debt_payments_owner_all on public.debt_payments
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists goal_deposits_owner_all on public.goal_deposits;
create policy goal_deposits_owner_all on public.goal_deposits
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists recurring_transactions_owner_all on public.recurring_transactions;
create policy recurring_transactions_owner_all on public.recurring_transactions
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists transactions_owner_all on public.transactions;
create policy transactions_owner_all on public.transactions
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists transaction_photos_owner_all on public.transaction_photos;
create policy transaction_photos_owner_all on public.transaction_photos
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists budgets_owner_all on public.budgets;
create policy budgets_owner_all on public.budgets
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists transaction_templates_owner_all on public.transaction_templates;
create policy transaction_templates_owner_all on public.transaction_templates
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists category_keywords_owner_all on public.category_keywords;
create policy category_keywords_owner_all on public.category_keywords
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists devices_owner_all on public.devices;
create policy devices_owner_all on public.devices
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

drop policy if exists sync_prefs_owner_all on public.sync_prefs;
create policy sync_prefs_owner_all on public.sync_prefs
  for all to authenticated
  using ((select auth.uid()) = owner_id)
  with check ((select auth.uid()) = owner_id);

-- 4. Revoke unused anon table privileges on all 16 public sync tables (authenticated & service_role keep theirs)
revoke all on table
  public.accounts,
  public.categories,
  public.goals,
  public.wallets,
  public.installment_plans,
  public.debts,
  public.debt_payments,
  public.goal_deposits,
  public.recurring_transactions,
  public.transactions,
  public.transaction_photos,
  public.budgets,
  public.transaction_templates,
  public.category_keywords,
  public.devices,
  public.sync_prefs
from anon;

-- 5. Harden receipts Storage bucket (10 MiB limit, safe image MIME allowlist) and optimize storage.objects policy
update storage.buckets
set
  file_size_limit = 10485760,
  allowed_mime_types = array[
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/heic',
    'image/heif'
  ]
where id = 'receipts';

drop policy if exists receipts_owner_folder on storage.objects;
create policy receipts_owner_folder on storage.objects
  for all to authenticated
  using (bucket_id = 'receipts' and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'receipts' and (storage.foldername(name))[1] = (select auth.uid())::text);
