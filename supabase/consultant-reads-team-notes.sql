-- Applied 23 Dec 2026 on Ismael's yes: visiting consultant reads all records (team notes included) of patients they were consulted on. Read only.
alter policy consult_entries on public.entries using (public.can_consult(patient_id));

-- UNDO (back to: consultant sees no team notes, only their own):
-- alter policy consult_entries on public.entries using (public.can_consult(patient_id) and (coalesce(data->>'type','')<>'note' or data->>'uid'=auth.uid()::text));
