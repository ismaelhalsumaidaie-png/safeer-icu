-- Safeer ICU: written records (resident round, intensivist review, hand-off, nursing notes, consultations)
-- can be edited only by their writer or the admin. Anyone approved may still change only:
-- planDone (order ticks), recv (hand-off "I received"), rev/revHist (intensivist sign-off on old rounds).
-- Meds, lines, cultures, labs, vitals and everything else are unchanged.
create or replace function public.guard_entry_owner() returns trigger
language plpgsql security definer set search_path = public as $$
declare k text; ok text[] := array['planDone','recv','rev','revHist'];
begin
  if coalesce(old.data->>'type','') not in ('round','iround','sbar','nnote','note') then return new; end if;
  if auth.uid() is null or public.is_admin() or (old.data->>'uid') = auth.uid()::text then return new; end if;
  if new.patient_id is distinct from old.patient_id then raise exception 'Only the writer or the admin can edit this record'; end if;
  for k in select jsonb_object_keys(old.data) union select jsonb_object_keys(new.data) loop
    if not (k = any(ok)) and (old.data->k) is distinct from (new.data->k) then
      raise exception 'Only the writer or the admin can edit this record';
    end if;
  end loop;
  return new;
end $$;
revoke execute on function public.guard_entry_owner() from public, anon, authenticated;
create trigger guard_entry_owner before update on public.entries for each row execute function public.guard_entry_owner();

-- Undo:
-- drop trigger guard_entry_owner on public.entries; drop function public.guard_entry_owner();
