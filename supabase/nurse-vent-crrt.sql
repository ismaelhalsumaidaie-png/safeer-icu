-- Safeer ICU: nurses may add and edit ventilator and CRRT records, and delete their own.
-- Applied 31 Dec 2026 on Ismael's word (call: "سويه قبل").
create or replace function public.guard_nurse_entries() returns trigger
language plpgsql security definer set search_path to 'public' as $function$
begin
  if not public.is_nurse() then return coalesce(new, old); end if;
  if tg_op = 'INSERT' then
    if new.data->>'type' in ('vitals', 'nnote', 'vent', 'crrt') then return new; end if;
    raise exception 'Nurses add vital signs, ventilator settings, CRRT records and nursing notes only.';
  elsif tg_op = 'UPDATE' then
    if old.data->>'type' in ('vitals', 'nnote', 'vent', 'crrt') and new.data->>'type' = old.data->>'type' then return new; end if;
    if old.data->>'type' = 'med' and new.data->>'type' = 'med' then return new; end if;
    if old.data->>'type' = 'device' and new.data->>'type' = 'device' and (old.data - 'dress') is not distinct from (new.data - 'dress') then return new; end if;
    raise exception 'Nurses can only record doses given and dressing changes on this record.';
  else
    if old.data->>'type' in ('vitals', 'nnote', 'vent', 'crrt') and old.data->>'uid' = auth.uid()::text then return old; end if;
    raise exception 'Nurses can delete only their own vital signs, ventilator, CRRT records and nursing notes.';
  end if;
end $function$;

-- UNDO (back to vitals and nursing notes only):
-- create or replace function public.guard_nurse_entries() returns trigger
-- language plpgsql security definer set search_path to 'public' as $function$
-- begin
--   if not public.is_nurse() then return coalesce(new, old); end if;
--   if tg_op = 'INSERT' then
--     if new.data->>'type' in ('vitals', 'nnote') then return new; end if;
--     raise exception 'Nurses add vital signs and nursing notes only.';
--   elsif tg_op = 'UPDATE' then
--     if old.data->>'type' in ('vitals', 'nnote') and new.data->>'type' = old.data->>'type' then return new; end if;
--     if old.data->>'type' = 'med' and new.data->>'type' = 'med' then return new; end if;
--     if old.data->>'type' = 'device' and new.data->>'type' = 'device' and (old.data - 'dress') is not distinct from (new.data - 'dress') then return new; end if;
--     raise exception 'Nurses can only record doses given and dressing changes on this record.';
--   else
--     if old.data->>'type' in ('vitals', 'nnote') and old.data->>'uid' = auth.uid()::text then return old; end if;
--     raise exception 'Nurses can delete only their own vital signs and nursing notes.';
--   end if;
-- end $function$;
