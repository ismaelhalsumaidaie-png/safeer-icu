-- Safeer ICU, 31 Dec 2026 (applied on Ismael's word "سوي ... واطلقوا وياه"): when a doctor adds a medicine (regular or PRN),
-- every approved nurse gets a notification "New medication – <drug>" with the patient's name. Nurses only; tap opens Meds.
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
drop trigger if exists notify_med_nurses on public.entries;
create trigger notify_med_nurses after insert on public.entries for each row execute function public.notify_med_nurses();
drop policy if exists notif_read on public.notifications;
create policy notif_read on public.notifications for select using (((user_id is null) and is_approved()) or ((user_id = auth.uid()) and (can_consult(patient_id) or is_nurse())));
-- claim_push and poll_device each got one extra branch: or (n.user_id = d.user_id and role = 'doctor' and grade = 'Nurse')

-- UNDO
-- drop trigger notify_med_nurses on public.entries; drop function public.notify_med_nurses();
-- drop policy notif_read on public.notifications;
-- create policy notif_read on public.notifications for select using (((user_id is null) and is_approved()) or ((user_id = auth.uid()) and can_consult(patient_id)));
-- create or replace function public.claim_push() returns table(token text) language sql security definer set search_path to 'public' as $f$
--   with n as (update notifications set pushed_at = now() where pushed_at is null returning id, patient_id, user_id, actor, created_at)
--   select distinct d.push_token from n join devices d on d.push_token is not null and n.actor is distinct from d.user_id
--     join profiles p on p.id = d.user_id and (p.approved or p.role = 'admin')
--     where n.created_at > now() - interval '1 hour'
--       and ((n.user_id is null and p.role in ('doctor','admin'))
--         or (n.user_id = d.user_id and p.role = 'consultant' and exists (select 1 from patient_access a join patients t on t.id = a.patient_id
--               where a.patient_id = n.patient_id and a.user_id = d.user_id and t.data ->> 'status' = 'active')));
-- $f$;
-- create or replace function public.poll_device(code text) returns table(id bigint, patient_id text, title text, body text)
-- language plpgsql security definer set search_path to 'public' as $f$
-- declare d devices; r text; m bigint;
-- begin
--   select * into d from devices where code_hash = code_fp(code) for update;
--   if not found then return; end if;
--   select p.role into r from profiles p where p.id = d.user_id and (p.approved or p.role = 'admin');
--   if r is null then return; end if;
--   m := coalesce((select max(n.id) from notifications n), 0);
--   update devices set last_id = greatest(last_id, m), seen_at = now() where code_hash = d.code_hash;
--   return query select n.id, n.patient_id, n.title, n.body from notifications n
--     where n.id > d.last_id and n.id <= m and n.created_at > now() - interval '3 days' and n.actor is distinct from d.user_id
--       and ((n.user_id is null and r in ('doctor','admin'))
--         or (n.user_id = d.user_id and r = 'consultant' and exists (select 1 from patient_access a join patients p on p.id = a.patient_id
--               where a.patient_id = n.patient_id and a.user_id = d.user_id and p.data ->> 'status' = 'active')))
--     order by n.id desc limit 10;
-- end $f$;
