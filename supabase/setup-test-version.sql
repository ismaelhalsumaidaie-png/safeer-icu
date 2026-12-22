-- Safeer ICU test version: all server setup in one go (consultant accounts, notifications, fast Android notifications, iPhone notifications).
-- Supabase > SQL Editor > New query > paste all of this > Run. Safe to run again. Patients and notes are not changed.

-- ===== consultants.sql =====
-- Safeer ICU: visiting consultant accounts. Run once, after schema.sql:
-- Supabase dashboard > SQL Editor > New query > paste all of this > Run. Safe to run again.
-- A visiting consultant sees only the active patients the ICU team linked to them, and can only add their own notes.
begin;

alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles add constraint profiles_role_check check (role in ('doctor','admin','consultant'));

-- "Approved" now means ICU team only. Every existing rule uses this, so a consultant gets nothing by default.
create or replace function public.is_approved() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_admin() or exists (select 1 from profiles where id = auth.uid() and approved and role in ('doctor','admin'));
$$;

create table if not exists public.patient_access (
  patient_id text not null references public.patients(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  question text not null default '',
  granted_by uuid default auth.uid(),
  granted_name text not null default '',
  granted_at timestamptz not null default now(),
  primary key (patient_id, user_id)
);
alter table public.patient_access enable row level security;

create or replace function public.is_consultant(uid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = uid and approved and role = 'consultant');
$$;
-- Linked, still approved, and the patient is still in the ICU (access ends by itself at discharge).
create or replace function public.can_consult(pid text) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_consultant(auth.uid())
     and exists (select 1 from patient_access a join patients p on p.id = a.patient_id
                 where a.patient_id = pid and a.user_id = auth.uid() and p.data ->> 'status' = 'active');
$$;

drop policy if exists access_read on public.patient_access;
create policy access_read on public.patient_access for select to authenticated
  using (public.is_approved() or user_id = auth.uid());
drop policy if exists access_add on public.patient_access;
create policy access_add on public.patient_access for insert to authenticated
  with check (public.is_approved() and public.is_consultant(user_id) and granted_by = auth.uid());
drop policy if exists access_end on public.patient_access;
create policy access_end on public.patient_access for delete to authenticated using (public.is_approved());

drop policy if exists consult_patients on public.patients;
create policy consult_patients on public.patients for select to authenticated using (public.can_consult(id));
drop policy if exists consult_entries on public.entries;
create policy consult_entries on public.entries for select to authenticated using (public.can_consult(patient_id));
drop policy if exists consult_photos on public.photos;
create policy consult_photos on public.photos for select to authenticated using (public.can_consult(data ->> 'pid'));
drop policy if exists consult_note_add on public.entries;
create policy consult_note_add on public.entries for insert to authenticated
  with check (public.can_consult(patient_id) and data ->> 'type' = 'note' and data ->> 'uid' = auth.uid()::text);
drop policy if exists consult_note_edit on public.entries;
create policy consult_note_edit on public.entries for update to authenticated
  using (public.can_consult(patient_id) and data ->> 'type' = 'note' and data ->> 'uid' = auth.uid()::text)
  with check (public.can_consult(patient_id) and data ->> 'type' = 'note' and data ->> 'uid' = auth.uid()::text);

revoke all on public.patient_access from anon;
grant select, insert, delete on public.patient_access to authenticated;
grant execute on function public.is_consultant(uuid), public.can_consult(text) to authenticated;
do $$ begin
  alter publication supabase_realtime add table public.patient_access;
exception when others then null; end $$;

commit;
select 'Consultant accounts are ready' as result;

-- ===== notifications.sql =====
-- Safeer ICU: phone notifications + consultants see only their own notes.
-- Run once, after schema.sql and consultants.sql: Supabase dashboard > SQL Editor > New query > paste all > Run. Safe to run again.
begin;

-- A consultant reads the record, but of the notes only their own answers (team notes, events and rounds stay with the team).
drop policy if exists consult_entries on public.entries;
create policy consult_entries on public.entries for select to authenticated
  using (public.can_consult(patient_id) and (coalesce(data ->> 'type','') <> 'note' or data ->> 'uid' = auth.uid()::text));

-- Messages. user_id null = the whole ICU team; otherwise one consultant. Only the triggers below write here.
create table if not exists public.notifications (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  patient_id text references public.patients(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete cascade,
  actor uuid,
  title text not null,
  body text not null default ''
);
alter table public.notifications enable row level security;
drop policy if exists notif_read on public.notifications;
create policy notif_read on public.notifications for select to authenticated
  using ((user_id is null and public.is_approved()) or (user_id = auth.uid() and public.can_consult(patient_id)));
revoke all on public.notifications from anon, authenticated;
grant select on public.notifications to authenticated;

create or replace function public.patient_label(d jsonb) returns text language sql immutable as $$
  select concat_ws(' · ', 'Bed ' || nullif(d ->> 'bed',''), nullif(d ->> 'name',''));
$$;

-- A problem inside a notification must never stop a patient record from being saved: hence "exception when others".
create or replace function public.notify_patient() returns trigger language plpgsql security definer set search_path = public as $$
declare t text; o text := old.data ->> 'status'; n text := new.data ->> 'status';
begin
  if tg_op = 'INSERT' then
    -- only real admissions, not a restored backup
    if n = 'active' and to_timestamp((new.data ->> 'createdAt')::numeric / 1000) > now() - interval '1 hour' then t := 'New admission'; end if;
  elsif o = 'active' and n is distinct from 'active' then t := coalesce(nullif(new.data ->> 'outcome',''),'Discharged');
  elsif o is distinct from 'active' and n = 'active' then t := 'Re-admitted'; end if;
  if t is not null then
    insert into notifications(patient_id, actor, title, body)
      values (new.id, auth.uid(), t, concat_ws(' · ', patient_label(new.data), case when t in ('New admission','Re-admitted') then nullif(new.data ->> 'dx','') end));
    delete from notifications where created_at < now() - interval '30 days';
  end if;
  return null;
exception when others then return null;
end $$;
drop trigger if exists notify_patient_ins on public.patients;
create trigger notify_patient_ins after insert on public.patients for each row execute function public.notify_patient();
drop trigger if exists notify_patient_upd on public.patients;
create trigger notify_patient_upd after update on public.patients for each row
  when (old.data ->> 'status' is distinct from new.data ->> 'status') execute function public.notify_patient();

create or replace function public.notify_consult() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into notifications(patient_id, user_id, actor, title, body)
    select new.patient_id, new.user_id, auth.uid(), 'Consultation request', concat_ws(E'\n', patient_label(data), left(new.question, 200)) from patients where id = new.patient_id;
  return null;
exception when others then return null;
end $$;
drop trigger if exists notify_consult on public.patient_access;
create trigger notify_consult after insert on public.patient_access for each row execute function public.notify_consult();

create or replace function public.notify_answer() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.is_consultant(auth.uid()) then
    insert into notifications(patient_id, actor, title, body)
      select new.patient_id, auth.uid(), 'Consultation answered', concat_ws(E'\n', patient_label(p.data), (select name from profiles where id = auth.uid())) from patients p where p.id = new.patient_id;
  end if;
  return null;
exception when others then return null;
end $$;
drop trigger if exists notify_answer on public.entries;
create trigger notify_answer after insert on public.entries for each row when (new.data ->> 'type' = 'note') execute function public.notify_answer();

-- Phones. Each app makes one long random code; only its fingerprint is stored. With it the phone can ask
-- "anything new?" while the app is closed, and gets nothing else from the server.
create table if not exists public.devices (
  code_hash text primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  last_id bigint not null default 0,
  seen_at timestamptz not null default now()
);
alter table public.devices enable row level security;   -- no policies: not readable from the app
revoke all on public.devices from anon, authenticated;
create or replace function public.code_fp(c text) returns text language sql immutable as $$ select encode(sha256(convert_to(c,'UTF8')),'hex') $$;

create or replace function public.register_device(code text) returns void language plpgsql security definer set search_path = public as $$
declare m bigint := coalesce((select max(id) from notifications), 0);
begin
  if auth.uid() is null or length(code) < 40 or not (is_approved() or is_consultant(auth.uid())) then raise exception 'not allowed'; end if;
  delete from devices where seen_at < now() - interval '90 days';
  insert into devices(code_hash, user_id, last_id) values (code_fp(code), auth.uid(), m)
    on conflict (code_hash) do update set last_id = case when devices.user_id = excluded.user_id then devices.last_id else excluded.last_id end, user_id = excluded.user_id, seen_at = now();
end $$;
create or replace function public.forget_device(code text) returns void language sql security definer set search_path = public as $$
  delete from devices where code_hash = code_fp(code);
$$;
create or replace function public.poll_device(code text) returns table(id bigint, patient_id text, title text, body text) language plpgsql security definer set search_path = public as $$
declare d devices; r text; m bigint;
begin
  select * into d from devices where code_hash = code_fp(code) for update;
  if not found then return; end if;
  select p.role into r from profiles p where p.id = d.user_id and (p.approved or p.role = 'admin');
  if r is null then return; end if;
  m := coalesce((select max(n.id) from notifications n), 0);
  update devices set last_id = greatest(last_id, m), seen_at = now() where code_hash = d.code_hash;
  return query select n.id, n.patient_id, n.title, n.body from notifications n
    where n.id > d.last_id and n.id <= m and n.created_at > now() - interval '3 days' and n.actor is distinct from d.user_id
      and ((n.user_id is null and r in ('doctor','admin'))
        or (n.user_id = d.user_id and r = 'consultant' and exists (select 1 from patient_access a join patients p on p.id = a.patient_id
              where a.patient_id = n.patient_id and a.user_id = d.user_id and p.data ->> 'status' = 'active')))
    order by n.id desc limit 10;
end $$;
revoke execute on function public.notify_patient(), public.notify_consult(), public.notify_answer(), public.register_device(text), public.forget_device(text), public.poll_device(text) from public, anon, authenticated;
grant execute on function public.register_device(text) to authenticated;
grant execute on function public.forget_device(text), public.poll_device(text) to anon, authenticated;

do $$ begin
  alter publication supabase_realtime add table public.notifications;
exception when others then null; end $$;

commit;
select 'Notifications are ready' as result;

-- ===== push.sql =====
-- Safeer ICU: notifications within seconds while the app is closed (Android).
-- Run once, after notifications.sql and after the Edge Function "push" is deployed. Safe to run again.
begin;
create extension if not exists pg_net;
alter table public.devices add column if not exists push_token text;
do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'notifications' and column_name = 'pushed_at') then
    alter table public.notifications add column pushed_at timestamptz;
    update public.notifications set pushed_at = now();
  end if;
end $$;

-- the phone gives its Firebase address; the phone's own random code proves which phone it is
create or replace function public.set_push_token(code text, token text) returns void language plpgsql security definer set search_path = public as $$
begin
  if token is null or length(token) not between 20 and 4096 or not exists (select 1 from devices where code_hash = code_fp(code)) then return; end if;
  update devices set push_token = null where push_token = token and code_hash <> code_fp(code);
  update devices set push_token = token where code_hash = code_fp(code);
end $$;

-- which phones to wake: the same audience as poll_device. Each message is claimed once.
create or replace function public.claim_push() returns table(token text) language sql security definer set search_path = public as $$
  with n as (update notifications set pushed_at = now() where pushed_at is null returning id, patient_id, user_id, actor, created_at)
  select distinct d.push_token from n join devices d on d.push_token is not null and n.actor is distinct from d.user_id
    join profiles p on p.id = d.user_id and (p.approved or p.role = 'admin')
  where n.created_at > now() - interval '1 hour'
    and ((n.user_id is null and p.role in ('doctor','admin'))
      or (n.user_id = d.user_id and p.role = 'consultant' and exists (select 1 from patient_access a join patients t on t.id = a.patient_id
            where a.patient_id = n.patient_id and a.user_id = d.user_id and t.data ->> 'status' = 'active')));
$$;
create or replace function public.drop_push(tokens text[]) returns void language sql security definer set search_path = public as $$
  update devices set push_token = null where push_token = any(tokens);
$$;
revoke execute on function public.set_push_token(text, text), public.claim_push(), public.drop_push(text[]) from public, anon, authenticated;
grant execute on function public.set_push_token(text, text) to anon, authenticated;
grant execute on function public.claim_push(), public.drop_push(text[]) to service_role;

-- The key below is the public "anon" key that the app already carries.
create or replace function public.send_push() returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform net.http_post(url := 'https://xjsroxuvfosgfqezcrnq.supabase.co/functions/v1/push', body := '{}'::jsonb,
    headers := jsonb_build_object('Content-Type','application/json','apikey','eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inhqc3JveHV2Zm9zZ2ZxZXpjcm5xIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc4ODIzMDYsImV4cCI6MjExMzQ1ODMwNn0.u4Pw6zKqLZI1KR1SncgJn47ERvLycjDUEVZS9tDw5Yo','Authorization','Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inhqc3JveHV2Zm9zZ2ZxZXpjcm5xIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc4ODIzMDYsImV4cCI6MjExMzQ1ODMwNn0.u4Pw6zKqLZI1KR1SncgJn47ERvLycjDUEVZS9tDw5Yo'), timeout_milliseconds := 15000);
  return null;
exception when others then return null;   -- never stop a patient record from being saved
end $$;
revoke execute on function public.send_push() from public, anon, authenticated;
drop trigger if exists send_push on public.notifications;
create trigger send_push after insert on public.notifications for each statement execute function public.send_push();
commit;
select 'Fast notifications are ready' as result;

-- ===== web-push.sql =====
-- Safeer ICU: notifications on iPhone (web app added to the Home Screen, iOS 16.4 or newer) and other browsers.
-- Run once, after push.sql. Safe to run again. Then deploy the updated "push" function.
-- The web-push key pair is made by the "push" function itself on first use and kept here, readable only by the server.
begin;
create table if not exists public.web_push_keys (
  id int primary key default 1 check (id = 1),
  public_key text not null,
  private_jwk jsonb not null,
  created_at timestamptz not null default now()
);
alter table public.web_push_keys enable row level security;   -- no policies: server only
revoke all on public.web_push_keys from anon, authenticated;

create or replace function public.vapid_public() returns text language sql stable security definer set search_path = public as $$
  select public_key from web_push_keys where id = 1;
$$;
create or replace function public.get_vapid() returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('pub', public_key, 'jwk', private_jwk) from web_push_keys where id = 1;
$$;
create or replace function public.set_vapid(pub text, jwk jsonb) returns void language sql security definer set search_path = public as $$
  insert into web_push_keys(id, public_key, private_jwk) values (1, pub, jwk) on conflict (id) do nothing;
$$;
revoke execute on function public.vapid_public(), public.get_vapid(), public.set_vapid(text, jsonb) from public, anon, authenticated;
grant execute on function public.vapid_public() to authenticated;
grant execute on function public.get_vapid(), public.set_vapid(text, jsonb) to service_role;
commit;
select 'iPhone notifications are ready' as result;
