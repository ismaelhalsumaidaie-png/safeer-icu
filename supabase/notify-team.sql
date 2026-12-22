-- Safeer ICU: notify the team about admissions, discharges, deaths and consultations
-- (run after notifications.sql and after deploying the notify-team function).
create table if not exists public.notify_log (key text primary key, at timestamptz not null default now());
alter table public.notify_log enable row level security;   -- server only
revoke all on public.notify_log from anon, authenticated;

create or replace function public.notify_event() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare k text; pid text; eid text;
begin
  if TG_TABLE_NAME = 'patients' then
    pid := new.id;
    if TG_OP = 'INSERT' then
      k := 'admit';
    elsif coalesce(old.data ->> 'status', '') <> 'out' and new.data ->> 'status' = 'out' then
      k := case when new.data ->> 'outcome' = 'Died' then 'death' else 'discharge' end;
    end if;
  elsif TG_TABLE_NAME = 'entries' and new.data ->> 'type' = 'note' and new.data ->> 'kind' = 'Consultation' then
    k := 'consult'; pid := new.patient_id; eid := new.id;
  end if;
  if k is not null then
    begin
      perform net.http_post(
        url := 'https://xjsroxuvfosgfqezcrnq.supabase.co/functions/v1/notify-team',
        body := jsonb_build_object('kind', k, 'pid', pid, 'eid', eid, 'actor', auth.uid()),
        headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inhqc3JveHV2Zm9zZ2ZxZXpjcm5xIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc4ODIzMDYsImV4cCI6MjExMzQ1ODMwNn0.u4Pw6zKqLZI1KR1SncgJn47ERvLycjDUEVZS9tDw5Yo'));
    exception when others then null;   -- a failed notification never blocks saving
    end;
  end if;
  return new;
end $$;
drop trigger if exists patients_notify on public.patients;
create trigger patients_notify after insert or update on public.patients
  for each row execute function public.notify_event();
drop trigger if exists entries_notify on public.entries;
create trigger entries_notify after insert on public.entries
  for each row execute function public.notify_event();
