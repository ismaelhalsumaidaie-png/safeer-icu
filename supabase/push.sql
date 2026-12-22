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
