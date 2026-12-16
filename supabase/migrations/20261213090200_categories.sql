-- 20261213090200_categories.sql
-- Categories are either predefined (user_id is null, seeded in the next
-- migration) or custom (user_id = the owner).
--
-- `type` and `icon`/`color` are plain text with CHECK constraints rather than
-- enums: the client owns the icon/colour vocabulary, and adding value to an
-- enum needs a migration, while a CHECK still rejects bad values.

create table public.categories (
  id         uuid primary key default gen_random_uuid(),
  -- Defaulting to auth.uid() makes it impossible to forget on a client insert.
  -- The seed sets user_id = null explicitly for predefined rows.
  user_id    uuid default auth.uid() references public.profiles (id) on delete cascade,
  name       text not null,
  type       text not null,
  icon       text,
  color      text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,

  constraint categories_name_length
    check (char_length(btrim(name)) between 1 and 60),
  constraint categories_type_valid
    check (type in ('income', 'expense')),
  constraint categories_icon_length
    check (icon is null or char_length(icon) <= 60),
  constraint categories_color_hex
    check (color is null or color ~* '^#[0-9a-f]{6}$')
);

comment on table public.categories is
  'Predefined (user_id is null) and user-created categories.';
comment on column public.categories.user_id is
  'null = predefined category shipped with the app.';

-- Predefined names are unique per type, so the seed is order independent.
create unique index categories_predefined_name_key
  on public.categories (type, lower(name))
  where user_id is null;

create index categories_user_type_idx
  on public.categories (user_id, type)
  where deleted_at is null;

-- Incremental sync pulls order by updated_at.
create index categories_updated_at_idx on public.categories (updated_at);

alter table public.categories enable row level security;

create policy "categories: read predefined or own" on public.categories
  for select to authenticated
  using (user_id is null or user_id = (select auth.uid()));

-- Predefined rows can never pass these checks, which blocks writes to them.
create policy "categories: owner can insert" on public.categories
  for insert to authenticated
  with check (user_id = (select auth.uid()));

create policy "categories: owner can update" on public.categories
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy "categories: owner can delete" on public.categories
  for delete to authenticated
  using (user_id = (select auth.uid()));
