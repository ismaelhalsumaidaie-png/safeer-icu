-- Visiting consultant can add and change medications for the patient they were consulted on (only that patient).
-- Each change is stamped with their name in the app. The ICU team gets a notification when they do.
create policy consult_med_add on public.entries for insert to authenticated
  with check (public.can_consult(patient_id) and data->>'type'='med' and data->>'uid'=auth.uid()::text);
create policy consult_med_edit on public.entries for update to authenticated
  using (public.can_consult(patient_id) and data->>'type'='med')
  with check (public.can_consult(patient_id) and data->>'type'='med');

create or replace function public.notify_consult_med() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare h jsonb := new.data->'hist'->-1;
begin
  if public.is_consultant(auth.uid()) then
    insert into notifications(patient_id, actor, title, body)
    select new.patient_id, auth.uid(),
      case when tg_op='INSERT' then 'Medication added by consultant' else 'Medication changed by consultant' end,
      concat_ws(E'\n', patient_label(p.data),
        concat_ws(' · ', new.data->>'name', h->>'a', nullif(concat_ws(' → ', h->>'from', h->>'to'),'')),
        (select name from profiles where id = auth.uid()))
    from patients p where p.id = new.patient_id;
  end if;
  return null;
exception when others then return null;
end $$;
create trigger notify_consult_med after insert or update on public.entries
  for each row when ((new.data->>'type')='med') execute function public.notify_consult_med();

-- Undo (all of it):
-- drop trigger notify_consult_med on public.entries; drop function public.notify_consult_med();
-- drop policy consult_med_add on public.entries; drop policy consult_med_edit on public.entries;
