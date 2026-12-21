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
