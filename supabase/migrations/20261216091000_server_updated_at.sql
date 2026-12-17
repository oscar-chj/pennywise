-- 20261216091000_server_updated_at.sql
-- The server owns `updated_at`. This supersedes the note in
-- 20261213090000_profiles.sql ("deliberately no server-side trigger"):
-- last-write-wins needs one clock, and a device clock cannot be trusted to
-- order two devices' edits.

create or replace function public.set_updated_at()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  -- clock_timestamp(), not now(): a bulk upsert must not stamp every row in
  -- one statement with the same value, or keyset paging cannot separate them.
  new.updated_at := clock_timestamp();
  return new;
end;
$$;

revoke execute on function public.set_updated_at() from public, anon;

drop trigger if exists set_updated_at on public.profiles;
create trigger set_updated_at before insert or update on public.profiles
  for each row execute function public.set_updated_at();

drop trigger if exists set_updated_at on public.categories;
create trigger set_updated_at before insert or update on public.categories
  for each row execute function public.set_updated_at();

drop trigger if exists set_updated_at on public.transactions;
create trigger set_updated_at before insert or update on public.transactions
  for each row execute function public.set_updated_at();

drop trigger if exists set_updated_at on public.budgets;
create trigger set_updated_at before insert or update on public.budgets
  for each row execute function public.set_updated_at();

drop trigger if exists set_updated_at on public.receipts;
create trigger set_updated_at before insert or update on public.receipts
  for each row execute function public.set_updated_at();

drop trigger if exists set_updated_at on public.receipt_items;
create trigger set_updated_at before insert or update on public.receipt_items
  for each row execute function public.set_updated_at();

drop trigger if exists set_updated_at on public.savings_suggestions;
create trigger set_updated_at before insert or update on public.savings_suggestions
  for each row execute function public.set_updated_at();

comment on table public.profiles is
  'Per-user settings. Created by trigger on auth.users insert. `updated_at` is set by the server.';
comment on column public.profiles.updated_at is
  'Server clock (clock_timestamp on insert/update). Client-sent values are overwritten.';
