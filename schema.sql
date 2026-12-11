-- ARENA database setup for Supabase
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  role text not null check (role in ('owner','customer')),
  created_at timestamptz default now()
);

create table if not exists public.venues (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null,
  code text not null unique default upper(substr(encode(gen_random_bytes(6),'hex'),1,8)),
  hourly_price integer not null default 0 check (hourly_price >= 0),
  created_at timestamptz default now()
);

create table if not exists public.bookings (
  id uuid primary key default gen_random_uuid(),
  venue_id uuid not null references public.venues(id) on delete cascade,
  customer_id uuid not null references public.profiles(id) on delete cascade,
  booking_date date not null,
  start_time time not null,
  end_time time not null,
  status text not null default 'pending' check (status in ('pending','confirmed','rejected')),
  created_at timestamptz default now(),
  check (end_time > start_time)
);

create unique index if not exists bookings_no_double_slot
on public.bookings(venue_id, booking_date, start_time)
where status in ('pending','confirmed');

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles(id, full_name, role)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name',''),
    case when new.raw_user_meta_data->>'role' = 'owner' then 'owner' else 'customer' end
  );
  return new;
end; $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute procedure public.handle_new_user();

alter table public.profiles enable row level security;
alter table public.venues enable row level security;
alter table public.bookings enable row level security;

drop policy if exists "profile read self" on public.profiles;
create policy "profile read self" on public.profiles for select to authenticated using (id = auth.uid());

drop policy if exists "venues readable" on public.venues;
create policy "venues readable" on public.venues for select to authenticated using (true);
drop policy if exists "owner insert venue" on public.venues;
create policy "owner insert venue" on public.venues for insert to authenticated
with check (owner_id = auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='owner'));
drop policy if exists "owner update venue" on public.venues;
create policy "owner update venue" on public.venues for update to authenticated using (owner_id=auth.uid()) with check (owner_id=auth.uid());

drop policy if exists "customer create booking" on public.bookings;
create policy "customer create booking" on public.bookings for insert to authenticated
with check (customer_id=auth.uid() and status='pending' and exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='customer'));
drop policy if exists "customer read own booking" on public.bookings;
create policy "customer read own booking" on public.bookings for select to authenticated using (customer_id=auth.uid());
drop policy if exists "owner read venue bookings" on public.bookings;
create policy "owner read venue bookings" on public.bookings for select to authenticated
using (exists(select 1 from public.venues v where v.id=venue_id and v.owner_id=auth.uid()));
drop policy if exists "owner update venue bookings" on public.bookings;
create policy "owner update venue bookings" on public.bookings for update to authenticated
using (exists(select 1 from public.venues v where v.id=venue_id and v.owner_id=auth.uid()))
with check (exists(select 1 from public.venues v where v.id=venue_id and v.owner_id=auth.uid()));

-- In Supabase Dashboard > Database > Replication, enable Realtime for bookings if desired.
