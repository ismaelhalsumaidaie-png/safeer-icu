-- Safeer ICU, 31 Dec 2026 (applied on Ismael's word "اوكي ضيقها"): nurses add/edit CRRT, vitals and nursing notes;
-- ventilator records are view-only for nurses again. Replaces supabase/nurse-vent-crrt.sql.
create or replace function public.guard_nurse_entries() returns trigger
language plpgsql security definer set search_path to 'public' as $function$
begin
  if not public.is_nurse() then return coalesce(new, old); end if;
  if tg_op = 'INSERT' then
    if new.data->>'type' in ('vitals', 'nnote', 'crrt') then return new; end if;
    raise exception 'Nurses add vital signs, CRRT records and nursing notes only.';
  elsif tg_op = 'UPDATE' then
    if old.data->>'type' in ('vitals', 'nnote', 'crrt') and new.data->>'type' = old.data->>'type' then return new; end if;
    if old.data->>'type' = 'med' and new.data->>'type' = 'med' then return new; end if;
    if old.data->>'type' = 'device' and new.data->>'type' = 'device' and (old.data - 'dress') is not distinct from (new.data - 'dress') then return new; end if;
    raise exception 'Nurses can only record doses given and dressing changes on this record.';
  else
    if old.data->>'type' in ('vitals', 'nnote', 'crrt') and old.data->>'uid' = auth.uid()::text then return old; end if;
    raise exception 'Nurses can delete only their own vital signs, CRRT records and nursing notes.';
  end if;
end $function$;
-- UNDO: run supabase/nurse-vent-crrt.sql again (nurses may also save ventilator records).
