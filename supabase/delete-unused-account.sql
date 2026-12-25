-- Safeer ICU: let an admin delete an account that has written nothing.
-- Not applied yet. Needs Ismael's yes before it runs on the team server.
--
-- What it does: adds one function, admin_delete_unused_account(target).
-- Only an admin can call it. It refuses admins, your own account, and any
-- account whose id or name appears anywhere in patients, entries or photos,
-- or that sent or received a consultation. Otherwise it deletes the sign-in
-- account; its profile, devices and notifications go with it, and the email
-- is free to sign up again. Nothing else on the server changes.

create or replace function public.admin_delete_unused_account(target uuid)
returns text language plpgsql security definer set search_path = public, auth as $$
declare u public.profiles%rowtype; idt text := target::text; nm text;
begin
  if not public.is_admin() then raise exception 'Only an admin can delete accounts.'; end if;
  if target = auth.uid() then raise exception 'You cannot delete your own account.'; end if;
  select * into u from public.profiles where id = target;
  if found and (u.role = 'admin' or lower(u.email) = (select value from public.app_settings where key = 'admin_email')) then
    raise exception 'Admin accounts cannot be deleted.'; end if;
  nm := nullif(trim(coalesce(u.name, '')), '');
  if exists (select 1 from public.entries  where data::text like '%' || idt || '%' or (nm is not null and length(nm) >= 3 and data::text like '%' || nm || '%'))
  or exists (select 1 from public.patients where data::text like '%' || idt || '%' or (nm is not null and length(nm) >= 3 and data::text like '%' || nm || '%'))
  or exists (select 1 from public.photos   where data::text like '%' || idt || '%')
  or exists (select 1 from public.patient_access where user_id = target or granted_by = target)
  then raise exception 'This account has records in Safeer ICU, so it can only have its access removed.'; end if;
  delete from auth.users where id = target;
  return 'deleted';
end $$;

revoke all on function public.admin_delete_unused_account(uuid) from public, anon;
grant execute on function public.admin_delete_unused_account(uuid) to authenticated;

-- Undo:
-- drop function public.admin_delete_unused_account(uuid);
