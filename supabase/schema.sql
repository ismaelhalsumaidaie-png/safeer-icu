-- Safeer ICU team server (Supabase / PostgreSQL).
-- Run once: Supabase dashboard > SQL Editor > New query > paste all of this > Run.
-- Before running, replace ADMIN_EMAIL below with the admin's sign-in email (lower case).
-- Plain PostgreSQL + Supabase Auth, so it can later move to a self-hosted Supabase on the hospital's own server.

create table if not exists public.app_settings (key text primary key, value text not null);
alter table public.app_settings enable row level security;   -- no policies: not readable from the app
insert into public.app_settings(key, value) values ('admin_email', lower('ADMIN_EMAIL'))
  on conflict (key) do update set value = excluded.value;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null default '',
  name text not null default '',
  grade text not null default '',
  role text not null default 'doctor' check (role in ('doctor','admin')),
  approved boolean not null default false,
  created_at timestamptz not null default now()
);
create table if not exists public.patients (
  id text primary key,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
create table if not exists public.entries (
  id text primary key,
  patient_id text not null references public.patients(id) on delete cascade,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
create index if not exists entries_patient_idx on public.entries(patient_id);
create table if not exists public.photos (
  id text primary key,
  data jsonb not null default '{}'::jsonb
);

-- Who is who (security definer so the checks are not blocked by the profiles policies themselves)
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'admin')
      or coalesce(lower(auth.jwt() ->> 'email') = (select value from app_settings where key = 'admin_email'), false);
$$;
create or replace function public.is_approved() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_admin() or exists (select 1 from profiles where id = auth.uid() and approved);
$$;

-- New sign-ups get a profile automatically: unapproved doctor, or approved admin for the admin email.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare adm boolean := lower(new.email) = (select value from app_settings where key = 'admin_email');
begin
  insert into profiles(id, email, name, grade, role, approved)
  values (new.id, lower(coalesce(new.email,'')),
          coalesce(new.raw_user_meta_data ->> 'name', new.email, ''),
          coalesce(new.raw_user_meta_data ->> 'grade', ''),
          case when adm then 'admin' else 'doctor' end, adm)
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- Members may change their own name/grade, never their role, approval or email.
create or replace function public.guard_profile() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then
    new.role := old.role; new.approved := old.approved; new.email := old.email; new.id := old.id;
  end if;
  return new;
end $$;
drop trigger if exists guard_profile on public.profiles;
create trigger guard_profile before update on public.profiles
  for each row execute function public.guard_profile();

-- Merge a change into a record (keeps other fields), like the app expects.
create or replace function public.patch_patient(pid text, patch jsonb) returns void
language sql security invoker set search_path = public as $$
  update patients set data = data || patch, updated_at = now() where id = pid;
$$;
create or replace function public.patch_entry(eid text, patch jsonb) returns void
language sql security invoker set search_path = public as $$
  update entries set data = data || patch, updated_at = now() where id = eid;
$$;

-- Row level security: nothing is visible without an approved account.
alter table public.profiles enable row level security;
alter table public.patients enable row level security;
alter table public.entries  enable row level security;
alter table public.photos   enable row level security;

drop policy if exists profiles_read on public.profiles;
create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_approved());
drop policy if exists profiles_insert_self on public.profiles;
create policy profiles_insert_self on public.profiles for insert to authenticated
  with check (id = auth.uid() and approved = false and role = 'doctor');
drop policy if exists profiles_update on public.profiles;
create policy profiles_update on public.profiles for update to authenticated
  using (id = auth.uid() or public.is_admin()) with check (id = auth.uid() or public.is_admin());
drop policy if exists profiles_delete on public.profiles;
create policy profiles_delete on public.profiles for delete to authenticated using (public.is_admin());

drop policy if exists patients_rw on public.patients;
create policy patients_rw on public.patients for select to authenticated using (public.is_approved());
drop policy if exists patients_ins on public.patients;
create policy patients_ins on public.patients for insert to authenticated with check (public.is_approved());
drop policy if exists patients_upd on public.patients;
create policy patients_upd on public.patients for update to authenticated using (public.is_approved()) with check (public.is_approved());
drop policy if exists patients_del on public.patients;
create policy patients_del on public.patients for delete to authenticated using (public.is_admin());

drop policy if exists entries_sel on public.entries;
create policy entries_sel on public.entries for select to authenticated using (public.is_approved());
drop policy if exists entries_ins on public.entries;
create policy entries_ins on public.entries for insert to authenticated with check (public.is_approved());
drop policy if exists entries_upd on public.entries;
create policy entries_upd on public.entries for update to authenticated using (public.is_approved()) with check (public.is_approved());
drop policy if exists entries_del on public.entries;
create policy entries_del on public.entries for delete to authenticated
  using (public.is_approved() and ((data ->> 'uid') = auth.uid()::text or public.is_admin()));

drop policy if exists photos_all on public.photos;
create policy photos_all on public.photos for all to authenticated using (public.is_approved()) with check (public.is_approved());

-- No access at all for signed-out visitors.
revoke all on public.app_settings from anon, authenticated;
revoke all on public.profiles, public.patients, public.entries, public.photos from anon;
grant usage on schema public to authenticated;
grant select, insert, update, delete on public.profiles, public.patients, public.entries, public.photos to authenticated;
grant execute on function public.is_admin(), public.is_approved(), public.patch_patient(text, jsonb), public.patch_entry(text, jsonb) to authenticated;

-- Live updates on other phones.
do $$ begin
  begin alter publication supabase_realtime add table public.profiles; exception when others then null; end;
  begin alter publication supabase_realtime add table public.patients; exception when others then null; end;
  begin alter publication supabase_realtime add table public.entries;  exception when others then null; end;
end $$;
