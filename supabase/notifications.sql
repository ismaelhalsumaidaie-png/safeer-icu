-- Safeer ICU: notify admins when a new colleague signs up (run after schema.sql and after deploying the notify-signup function).
create extension if not exists pg_net with schema extensions;

create table if not exists public.push_tokens (
  token text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  platform text not null default 'android',
  updated_at timestamptz not null default now()
);
alter table public.push_tokens enable row level security;   -- no policies: only the functions below and the server use it
revoke all on public.push_tokens from anon, authenticated;

create or replace function public.register_push(tok text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or coalesce(tok,'') = '' then return; end if;
  insert into push_tokens(token, user_id) values (tok, auth.uid())
    on conflict (token) do update set user_id = auth.uid(), updated_at = now();
end $$;
create or replace function public.unregister_push(tok text) returns void
language sql security definer set search_path = public as $$
  delete from push_tokens where token = tok and user_id = auth.uid();
$$;
revoke all on function public.register_push(text), public.unregister_push(text) from anon;
grant execute on function public.register_push(text), public.unregister_push(text) to authenticated;

create or replace function public.notify_signup() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not new.approved then
    begin
      perform net.http_post(
        url := 'https://xjsroxuvfosgfqezcrnq.supabase.co/functions/v1/notify-signup',
        body := jsonb_build_object('id', new.id),
        headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inhqc3JveHV2Zm9zZ2ZxZXpjcm5xIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc4ODIzMDYsImV4cCI6MjExMzQ1ODMwNn0.u4Pw6zKqLZI1KR1SncgJn47ERvLycjDUEVZS9tDw5Yo'));
    exception when others then null;   -- a failed notification never blocks a sign-up
    end;
  end if;
  return new;
end $$;
drop trigger if exists profiles_notify_signup on public.profiles;
create trigger profiles_notify_signup after insert on public.profiles
  for each row execute function public.notify_signup();
