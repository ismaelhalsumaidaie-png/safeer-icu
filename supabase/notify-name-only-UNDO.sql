-- Undo of notify-name-only.sql: puts back the old texts (bed + name, diagnosis on admission, consult question, drug and consultant name).
create or replace function public.patient_label(d jsonb) returns text language sql immutable set search_path to 'public' as $f$
  select concat_ws(' · ', 'Bed ' || nullif(d->>'bed',''), nullif(d->>'name',''));
$f$;
create or replace function public.notify_patient() returns trigger language plpgsql security definer set search_path to 'public' as $f$
declare t text; o text := old.data->>'status'; n text := new.data->>'status';
begin
  if tg_op = 'INSERT' then
    if n = 'active' and to_timestamp((new.data->>'createdAt')::numeric / 1000) > now() - interval '1 hour' then t := 'New admission'; end if;
  elsif o = 'active' and n is distinct from 'active' then t := coalesce(nullif(new.data->>'outcome',''),'Discharged');
  elsif o is distinct from 'active' and n = 'active' then t := 'Re-admitted'; end if;
  if t is not null then
    insert into notifications(patient_id, actor, title, body) values (new.id, auth.uid(), t, concat_ws(' · ', patient_label(new.data), case when t in ('New admission','Re-admitted') then nullif(new.data->>'dx','') end));
    delete from notifications where created_at < now() - interval '30 days';
  end if;
  return null;
exception when others then return null;
end $f$;
create or replace function public.notify_consult() returns trigger language plpgsql security definer set search_path to 'public' as $f$
begin
  insert into notifications(patient_id, user_id, actor, title, body)
  select new.patient_id, new.user_id, auth.uid(), 'Consultation request', concat_ws(E'\n', patient_label(data), left(new.question, 200)) from patients where id = new.patient_id;
  return null;
exception when others then return null;
end $f$;
create or replace function public.notify_answer() returns trigger language plpgsql security definer set search_path to 'public' as $f$
begin
  if public.is_consultant(auth.uid()) then
    insert into notifications(patient_id, actor, title, body)
    select new.patient_id, auth.uid(), 'Consultation answered', concat_ws(E'\n', patient_label(p.data), (select name from profiles where id = auth.uid())) from patients p where p.id = new.patient_id;
  end if;
  return null;
exception when others then return null;
end $f$;
create or replace function public.notify_consult_med() returns trigger language plpgsql security definer set search_path to 'public' as $f$
declare h jsonb := new.data->'hist'->-1;
begin
  if public.is_consultant(auth.uid()) then
    insert into notifications(patient_id, actor, title, body)
    select new.patient_id, auth.uid(), case when tg_op='INSERT' then 'Medication added by consultant' else 'Medication changed by consultant' end,
      concat_ws(E'\n', patient_label(p.data), concat_ws(' · ', new.data->>'name', h->>'a', nullif(concat_ws(' → ', h->>'from', h->>'to'),'')), (select name from profiles where id = auth.uid()))
    from patients p where p.id = new.patient_id;
  end if;
  return null;
exception when others then return null;
end $f$;
