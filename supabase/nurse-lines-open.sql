-- Safeer ICU, 31 Dec 2026 (applied on Ismael's word "أوكي، سويها"): nurses add/edit lines (device records), CRRT,
-- vitals and nursing notes; ventilator records view-only; medicines: doses given only (guard_nurse_meds).
create or replace function public.guard_nurse_entries() returns trigger
language plpgsql security definer set search_path to 'public' as $function$
begin
  if not public.is_nurse() then return coalesce(new, old); end if;
  if tg_op = 'INSERT' then
    if new.data->>'type' in ('vitals', 'nnote', 'crrt', 'device') then return new; end if;
    raise exception 'Nurses add vital signs, CRRT records, lines and nursing notes only.';
  elsif tg_op = 'UPDATE' then
    if old.data->>'type' in ('vitals', 'nnote', 'crrt', 'device') and new.data->>'type' = old.data->>'type' then return new; end if;
    if old.data->>'type' = 'med' and new.data->>'type' = 'med' then return new; end if;
    raise exception 'Nurses can only record doses given on this record.';
  else
    if old.data->>'type' in ('vitals', 'nnote', 'crrt', 'device') and old.data->>'uid' = auth.uid()::text then return old; end if;
    raise exception 'Nurses can delete only their own vital signs, CRRT records, lines and nursing notes.';
  end if;
end $function$;
-- UNDO: run supabase/nurse-crrt-only.sql again (lines back to dressing changes only).
