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
