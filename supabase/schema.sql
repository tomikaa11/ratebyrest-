-- Rate by Restaurants
-- Supabase → SQL Editor → illeszd be ezt a fájlt → Run.
-- Újra is lefuttatható.

create table if not exists public.restaurants (
  id uuid primary key default gen_random_uuid(),
  place_key text not null unique,
  name text not null,
  city text not null,
  country_code text not null,
  country_name text not null,
  address text not null default '',
  latitude double precision not null,
  longitude double precision not null,
  created_at timestamptz not null default now()
);

create table if not exists public.ratings (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  stars integer not null check (stars between 1 and 5),
  created_at timestamptz not null default now(),
  unique (restaurant_id, user_id)
);

create table if not exists public.dishes (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 80),
  created_at timestamptz not null default now()
);

create unique index if not exists dishes_one_vote
  on public.dishes (restaurant_id, user_id, lower(name));

create index if not exists restaurants_country_city
  on public.restaurants (country_code, city);

alter table public.restaurants
  add column if not exists cuisine text default 'General';

create index if not exists restaurants_city_cuisine
  on public.restaurants (city, cuisine);

create table if not exists public.reports (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  restaurant_id uuid not null references public.restaurants (id) on delete cascade,
  dish_id uuid references public.dishes (id) on delete set null,
  reason text not null check (char_length(btrim(reason)) between 1 and 200),
  created_at timestamptz not null default now()
);

alter table public.restaurants enable row level security;
alter table public.ratings enable row level security;
alter table public.dishes enable row level security;
alter table public.reports enable row level security;

grant select on public.restaurants to anon, authenticated;
grant insert on public.restaurants to authenticated;
grant select on public.ratings to anon, authenticated;
grant insert, update, delete on public.ratings to authenticated;
grant select on public.dishes to anon, authenticated;
grant insert, delete on public.dishes to authenticated;
grant insert on public.reports to authenticated;
grant select on public.reports to authenticated;

drop policy if exists "restaurants readable" on public.restaurants;
drop policy if exists "restaurants insert" on public.restaurants;
create policy "restaurants readable" on public.restaurants
  for select using (true);
create policy "restaurants insert" on public.restaurants
  for insert to authenticated with check (true);

drop policy if exists "ratings readable" on public.ratings;
drop policy if exists "ratings insert own" on public.ratings;
drop policy if exists "ratings update own" on public.ratings;
drop policy if exists "ratings delete own" on public.ratings;
create policy "ratings readable" on public.ratings
  for select using (true);
create policy "ratings insert own" on public.ratings
  for insert to authenticated with check (auth.uid() = user_id);
create policy "ratings update own" on public.ratings
  for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "ratings delete own" on public.ratings
  for delete to authenticated using (auth.uid() = user_id);

drop policy if exists "dishes readable" on public.dishes;
drop policy if exists "dishes insert own" on public.dishes;
drop policy if exists "dishes delete own" on public.dishes;
create policy "dishes readable" on public.dishes
  for select using (true);
create policy "dishes insert own" on public.dishes
  for insert to authenticated with check (auth.uid() = user_id);
create policy "dishes delete own" on public.dishes
  for delete to authenticated using (auth.uid() = user_id);

drop policy if exists "reports insert own" on public.reports;
drop policy if exists "reports read own" on public.reports;
create policy "reports insert own" on public.reports
  for insert to authenticated with check (auth.uid() = user_id);
create policy "reports read own" on public.reports
  for select to authenticated using (auth.uid() = user_id);

create or replace function public.delete_own_account()
returns void
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  delete from auth.users where id = auth.uid();
end;
$$;

revoke all on function public.delete_own_account() from public;
grant execute on function public.delete_own_account() to authenticated;

create table if not exists public.favorites (
  user_id uuid primary key references auth.users (id) on delete cascade,
  country_code text,
  place_key text,
  name text,
  city text,
  country_name text,
  address text,
  latitude double precision,
  longitude double precision,
  updated_at timestamptz not null default now()
);

alter table public.favorites enable row level security;

grant select, insert, update on public.favorites to authenticated;

drop policy if exists "favorites read own" on public.favorites;
drop policy if exists "favorites insert own" on public.favorites;
drop policy if exists "favorites update own" on public.favorites;
create policy "favorites read own" on public.favorites
  for select to authenticated using (auth.uid() = user_id);
create policy "favorites insert own" on public.favorites
  for insert to authenticated with check (auth.uid() = user_id);
create policy "favorites update own" on public.favorites
  for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);

create table if not exists public.favorite_countries (
  user_id uuid not null references auth.users (id) on delete cascade,
  country_code text not null,
  created_at timestamptz not null default now(),
  primary key (user_id, country_code)
);

alter table public.favorite_countries enable row level security;

grant select, insert, delete on public.favorite_countries to authenticated;

drop policy if exists "favorite countries read own" on public.favorite_countries;
drop policy if exists "favorite countries insert own" on public.favorite_countries;
drop policy if exists "favorite countries delete own" on public.favorite_countries;

create or replace function public.can_add_favorite_country(target uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() = target
    and (
      select count(*) from public.favorite_countries f where f.user_id = target
    ) < (
      case
        when (select count(*) from public.ratings r where r.user_id = target) >= 10
         and (select count(*) from public.ratings r where r.user_id = target and r.stars >= 4) >= 5
         and (select count(*) from public.favorite_countries f where f.user_id = target) >= 3
        then 10
        when (select count(*) from public.ratings r where r.user_id = target) >= 3
         and (select count(*) from public.favorite_countries f where f.user_id = target) >= 1
        then 3
        else 1
      end
    );
$$;

revoke all on function public.can_add_favorite_country(uuid) from public;
grant execute on function public.can_add_favorite_country(uuid) to authenticated;

create policy "favorite countries read own" on public.favorite_countries
  for select to authenticated using (auth.uid() = user_id);

create policy "favorite countries delete own" on public.favorite_countries
  for delete to authenticated using (auth.uid() = user_id);

create policy "favorite countries insert own" on public.favorite_countries
  for insert to authenticated
  with check (public.can_add_favorite_country(user_id));

-- Friends. A request stays pending until the other person accepts.
-- After that, both people are friends with each other.

create table if not exists public.profiles (
  user_id uuid primary key references auth.users (id) on delete cascade,
  username text not null,
  created_at timestamptz not null default now(),
  constraint username_format check (username ~ '^[a-z0-9_]{3,20}$')
);

create unique index if not exists profiles_username_lower
  on public.profiles (lower(username));

alter table public.profiles
  add column if not exists first_name text,
  add column if not exists last_name text,
  add column if not exists birth_date date;

alter table public.profiles drop constraint if exists profile_first_name_length;
alter table public.profiles add constraint profile_first_name_length
  check (first_name is null or char_length(btrim(first_name)) between 1 and 40);

alter table public.profiles drop constraint if exists profile_last_name_length;
alter table public.profiles add constraint profile_last_name_length
  check (last_name is null or char_length(btrim(last_name)) between 1 and 40);

create table if not exists public.friendships (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references auth.users (id) on delete cascade,
  addressee_id uuid not null references auth.users (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted')),
  created_at timestamptz not null default now(),
  check (requester_id <> addressee_id),
  unique (requester_id, addressee_id)
);

create unique index if not exists friendships_one_pair
  on public.friendships (least(requester_id, addressee_id), greatest(requester_id, addressee_id));

alter table public.profiles enable row level security;
alter table public.friendships enable row level security;

grant select, insert, update on public.profiles to authenticated;
grant select, insert, update, delete on public.friendships to authenticated;

drop policy if exists "profiles read related" on public.profiles;
drop policy if exists "profiles insert own" on public.profiles;
drop policy if exists "profiles update own" on public.profiles;
create policy "profiles read related" on public.profiles
  for select to authenticated
  using (
    user_id = auth.uid()
    or exists (
      select 1 from public.friendships f
      where (f.requester_id = auth.uid() and f.addressee_id = profiles.user_id)
         or (f.addressee_id = auth.uid() and f.requester_id = profiles.user_id)
    )
  );
create policy "profiles insert own" on public.profiles
  for insert to authenticated with check (auth.uid() = user_id);
create policy "profiles update own" on public.profiles
  for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- New accounts must send a username, first name, last name, and date of birth.
-- The trigger copies that metadata into profiles, including when email confirmation
-- means the app has no session yet.

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  handle text := lower(btrim(coalesce(new.raw_user_meta_data ->> 'username', '')));
  given_name text := regexp_replace(btrim(coalesce(new.raw_user_meta_data ->> 'first_name', '')), '\s+', ' ', 'g');
  family_name text := regexp_replace(btrim(coalesce(new.raw_user_meta_data ->> 'last_name', '')), '\s+', ' ', 'g');
  born date;
begin
  begin
    born := nullif(new.raw_user_meta_data ->> 'birth_date', '')::date;
  exception
    when others then
      born := null;
  end;

  if handle !~ '^[a-z0-9_]{3,20}$' then
    raise exception 'Use 3–20 letters, numbers, or underscores.';
  end if;
  if char_length(given_name) < 1 or char_length(given_name) > 40 then
    raise exception 'Enter your first name.';
  end if;
  if char_length(family_name) < 1 or char_length(family_name) > 40 then
    raise exception 'Enter your last name.';
  end if;
  if born is null or born >= current_date or born < (current_date - interval '120 years') then
    raise exception 'Enter a valid date of birth.';
  end if;

  insert into public.profiles (user_id, username, first_name, last_name, birth_date)
  values (new.id, handle, given_name, family_name, born);
  return new;
exception
  when unique_violation then
    raise exception 'That username is already taken.';
end;
$$;

revoke all on function public.handle_new_user() from public;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row
  execute function public.handle_new_user();

drop policy if exists "friendships read own" on public.friendships;
drop policy if exists "friendships request" on public.friendships;
drop policy if exists "friendships accept" on public.friendships;
drop policy if exists "friendships delete own" on public.friendships;
create policy "friendships read own" on public.friendships
  for select to authenticated
  using (auth.uid() = requester_id or auth.uid() = addressee_id);
create policy "friendships request" on public.friendships
  for insert to authenticated
  with check (
    auth.uid() = requester_id
    and requester_id <> addressee_id
    and status = 'pending'
    and exists (select 1 from public.profiles p where p.user_id = requester_id)
    and exists (select 1 from public.profiles p where p.user_id = addressee_id)
  );
create policy "friendships accept" on public.friendships
  for update to authenticated
  using (auth.uid() = addressee_id and status = 'pending')
  with check (auth.uid() = addressee_id and status = 'accepted');
create policy "friendships delete own" on public.friendships
  for delete to authenticated
  using (auth.uid() = requester_id or auth.uid() = addressee_id);

create or replace function public.search_friend(handle text)
returns table (user_id uuid, username text)
language sql
stable
security definer
set search_path = public
as $$
  select p.user_id, p.username
  from public.profiles p
  where lower(p.username) = lower(btrim(handle))
    and p.user_id is distinct from auth.uid()
  limit 1;
$$;

revoke all on function public.search_friend(text) from public;
grant execute on function public.search_friend(text) to authenticated;


-- Diet and allergen tags on dishes. People mark them; filters do not guess safety.

create table if not exists public.dish_tags (
  restaurant_id uuid not null references public.restaurants (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  dish_name text not null check (char_length(btrim(dish_name)) between 1 and 80),
  diets text[] not null default '{}',
  allergens text[] not null default '{}',
  primary key (restaurant_id, user_id, dish_name)
);

alter table public.dish_tags enable row level security;

grant select on public.dish_tags to anon, authenticated;
grant insert, update, delete on public.dish_tags to authenticated;

drop policy if exists "dish tags readable" on public.dish_tags;
drop policy if exists "dish tags insert own" on public.dish_tags;
drop policy if exists "dish tags update own" on public.dish_tags;
drop policy if exists "dish tags delete own" on public.dish_tags;
create policy "dish tags readable" on public.dish_tags
  for select using (true);
create policy "dish tags insert own" on public.dish_tags
  for insert to authenticated with check (auth.uid() = user_id);
create policy "dish tags update own" on public.dish_tags
  for update to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "dish tags delete own" on public.dish_tags
  for delete to authenticated using (auth.uid() = user_id);
