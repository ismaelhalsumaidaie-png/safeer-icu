-- Safeer ICU: "Remove access" suspends a member instead of sending them back to "waiting for approval".
-- A suspended member cannot see or add anything, is not in the approval list, and everything they wrote stays under their name.
-- The admin restores access with one tap. Run once: Supabase > SQL Editor > New query > paste all > Run. Safe to run again.
begin;
alter table public.profiles add column if not exists suspended boolean not null default false;

-- A suspended admin is not an admin any more (the main admin email can never be suspended by the app).
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'admin' and not suspended)
      or coalesce(lower(auth.jwt() ->> 'email') = (select value from app_settings where key = 'admin_email'), false);
$$;

-- Members may change their own name/grade, never their role, approval, suspension or email.
create or replace function public.guard_profile() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then
    new.role := old.role; new.approved := old.approved; new.suspended := old.suspended; new.email := old.email; new.id := old.id;
  end if;
  if new.suspended then new.approved := false; end if;   -- suspended always means no access
  return new;
end $$;
commit;
select 'Suspend is ready' as result;
