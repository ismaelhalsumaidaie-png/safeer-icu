-- Safeer ICU: notifications on iPhone (web app added to the Home Screen, iOS 16.4 or newer) and other browsers.
-- Run once, after push.sql. Safe to run again. Then deploy the updated "push" function.
-- The web-push key pair is made by the "push" function itself on first use and kept here, readable only by the server.
begin;
create table if not exists public.web_push_keys (
  id int primary key default 1 check (id = 1),
  public_key text not null,
  private_jwk jsonb not null,
  created_at timestamptz not null default now()
);
alter table public.web_push_keys enable row level security;   -- no policies: server only
revoke all on public.web_push_keys from anon, authenticated;

create or replace function public.vapid_public() returns text language sql stable security definer set search_path = public as $$
  select public_key from web_push_keys where id = 1;
$$;
create or replace function public.get_vapid() returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('pub', public_key, 'jwk', private_jwk) from web_push_keys where id = 1;
$$;
create or replace function public.set_vapid(pub text, jwk jsonb) returns void language sql security definer set search_path = public as $$
  insert into web_push_keys(id, public_key, private_jwk) values (1, pub, jwk) on conflict (id) do nothing;
$$;
revoke execute on function public.vapid_public(), public.get_vapid(), public.set_vapid(text, jsonb) from public, anon, authenticated;
grant execute on function public.vapid_public() to authenticated;
grant execute on function public.get_vapid(), public.set_vapid(text, jsonb) to service_role;
commit;
select 'iPhone notifications are ready' as result;
