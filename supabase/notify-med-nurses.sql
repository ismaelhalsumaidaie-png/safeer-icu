-- Safeer ICU (NOT applied yet; needs Ismael's yes): when a doctor adds a medicine (regular or PRN),
-- every approved nurse gets a notification "New medication – <drug>" with the patient's name. Nurses only.
create or replace function public.notify_med_nurses() returns trigger
language plpgsql security definer set search_path to 'public' as $function$
begin
  if new.data->>'type' = 'med' and not public.is_nurse() then
    insert into notifications(patient_id, user_id, actor, title, body)
    select new.patient_id, pr.id, auth.uid(), 'New medication – ' || coalesce(nullif(new.data->>'name',''),'medicine'), patient_label(p.data)
    from patients p cross join profiles pr
    where p.id = new.patient_id and pr.grade = 'Nurse' and pr.approved and not coalesce(pr.suspended,false) and coalesce(pr.role,'') <> 'admin';
  end if;
  return null;
exception when others then return null;
end $function$;
create trigger notify_med_nurses after insert on public.entries for each row execute function public.notify_med_nurses();

-- nurses read and get pushed their own notifications
drop policy if exists notif_read on public.notifications;
create policy notif_read on public.notifications for select using (((user_id is null) and is_approved()) or ((user_id = auth.uid()) and (can_consult(patient_id) or is_nurse())));
-- claim_push and poll_device: add the branch "(n.user_id = d.user_id and p.grade = 'Nurse')" (full text in the applied migration)

-- UNDO:
-- drop trigger notify_med_nurses on public.entries; drop function public.notify_med_nurses();
-- drop policy notif_read on public.notifications;
-- create policy notif_read on public.notifications for select using (((user_id is null) and is_approved()) or ((user_id = auth.uid()) and can_consult(patient_id)));
-- and restore claim_push / poll_device without the nurse branch.
