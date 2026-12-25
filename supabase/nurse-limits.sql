-- Safeer ICU: a nurse account changes only what a nurse records.
-- Applied on Ismael's yes (25 Dec 2026, call).
-- Nurse (grade 'Nurse', not admin) may: add vital signs and nursing notes; edit vital signs and nursing notes;
-- delete her own vital signs and nursing notes; record doses given (guard_nurse_meds) and dressing changes.
-- Nurse may not: add or change any other record, change the patient file (admission, discharge, problems),
-- send consultations, or add or change photos. Doctors, admins and visiting consultants are not affected.

create or replace function public.is_nurse() returns boolean language sql stable security definer set search_path = public as $$
  select not public.is_admin() and exists (select 1 from public.profiles where id = auth.uid() and grade = 'Nurse' and coalesce(role, '') <> 'admin');
$$;

create or replace function public.guard_nurse_entries() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not public.is_nurse() then return coalesce(new, old); end if;
  if tg_op = 'INSERT' then
    if new.data->>'type' in ('vitals', 'nnote') then return new; end if;
    raise exception 'Nurses add vital signs and nursing notes only.';
  elsif tg_op = 'UPDATE' then
    if old.data->>'type' in ('vitals', 'nnote') and new.data->>'type' = old.data->>'type' then return new; end if;
    if old.data->>'type' = 'med' and new.data->>'type' = 'med' then return new; end if; -- guard_nurse_meds allows only 'given'
    if old.data->>'type' = 'device' and new.data->>'type' = 'device' and (old.data - 'dress') is not distinct from (new.data - 'dress') then return new; end if;
    raise exception 'Nurses can only record doses given and dressing changes on this record.';
  else
    if old.data->>'type' in ('vitals', 'nnote') and old.data->>'uid' = auth.uid()::text then return old; end if;
    raise exception 'Nurses can delete only their own vital signs and nursing notes.';
  end if;
end $$;
create trigger guard_nurse_entries before insert or update or delete on public.entries for each row execute function public.guard_nurse_entries();

create or replace function public.guard_nurse_rows() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.is_nurse() then raise exception 'Only a doctor can change this.'; end if;
  return coalesce(new, old);
end $$;
create trigger guard_nurse_patients before insert or update or delete on public.patients for each row execute function public.guard_nurse_rows();
create trigger guard_nurse_access before insert or update or delete on public.patient_access for each row execute function public.guard_nurse_rows();
create trigger guard_nurse_photos before insert or update or delete on public.photos for each row execute function public.guard_nurse_rows();

-- Undo:
-- drop trigger guard_nurse_entries on public.entries; drop trigger guard_nurse_patients on public.patients; drop trigger guard_nurse_access on public.patient_access; drop trigger guard_nurse_photos on public.photos;
-- drop function public.guard_nurse_entries(); drop function public.guard_nurse_rows(); drop function public.is_nurse();
