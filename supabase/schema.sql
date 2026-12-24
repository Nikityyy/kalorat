-- The tables behind Kalorat's optional cloud sync.
--
-- Run this in the SQL editor of a Supabase project. It can be run again on a
-- project that already has the tables: it only adds what is missing. Row level
-- security keeps every user to their own rows, which matters because the app
-- ships with the project's public key.

create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  name text,
  birthdate timestamp,
  height double precision,
  weight double precision,
  language text,
  goal integer,
  gender integer,
  photo_url text,
  day_start_hour integer,
  use_accurate_mode boolean,
  updated_at timestamptz
);

create table if not exists public.meals (
  id text primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  "timestamp" timestamp not null,
  meal_name text,
  calories double precision,
  protein double precision,
  carbs double precision,
  fats double precision,
  vitamins jsonb,
  minerals jsonb,
  is_pending boolean,
  is_manual_entry boolean,
  is_calorie_override boolean,
  portion_multiplier double precision,
  portion_unit text,
  quantity_per_unit double precision,
  calories_per_100g double precision,
  protein_per_100g double precision,
  carbs_per_100g double precision,
  fats_per_100g double precision,
  meal_context text,
  updated_at timestamptz
);

create table if not exists public.weights (
  id text primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  date timestamp not null,
  weight double precision not null,
  note text,
  updated_at timestamptz
);

-- What was deleted, so that other devices delete it too.
create table if not exists public.sync_tombstones (
  user_id uuid not null references auth.users (id) on delete cascade,
  entity_type text not null,
  entity_id text not null,
  deleted_at timestamptz not null,
  primary key (user_id, entity_type, entity_id)
);

-- Columns added after the first version.
alter table public.profiles
  add column if not exists activity_level integer;

alter table public.meals
  add column if not exists components jsonb,
  add column if not exists analysis_confidence double precision,
  add column if not exists analysis_note text,
  add column if not exists calories_min double precision,
  add column if not exists calories_max double precision;

create index if not exists meals_user_id_idx on public.meals (user_id);
create index if not exists weights_user_id_idx on public.weights (user_id);

alter table public.profiles enable row level security;
alter table public.meals enable row level security;
alter table public.weights enable row level security;
alter table public.sync_tombstones enable row level security;

drop policy if exists "own profile" on public.profiles;
create policy "own profile" on public.profiles for all to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

drop policy if exists "own meals" on public.meals;
create policy "own meals" on public.meals for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

drop policy if exists "own weights" on public.weights;
create policy "own weights" on public.weights for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

drop policy if exists "own tombstones" on public.sync_tombstones;
create policy "own tombstones" on public.sync_tombstones for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- "Delete account" in the settings: removes the signed-in user, and with them
-- every row above.
create or replace function public.delete_user() returns void
  language sql security definer set search_path = ''
  as $$ delete from auth.users where id = (select auth.uid()); $$;
revoke execute on function public.delete_user() from public, anon;
grant execute on function public.delete_user() to authenticated;

-- Makes the new columns known to the API at once.
notify pgrst, 'reload schema';
