-- Applied 26 Dec on Ismael's yes: nurse-rule trigger functions can no longer be called directly (triggers still run).
revoke execute on function public.guard_nurse_entries(), public.guard_nurse_rows(), public.guard_nurse_meds() from public, anon, authenticated;
-- Undo:
-- grant execute on function public.guard_nurse_entries(), public.guard_nurse_rows(), public.guard_nurse_meds() to public;
