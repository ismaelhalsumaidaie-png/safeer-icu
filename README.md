# Safeer ICU

ICU patient follow-up app for the ICU team: admission, vitals, labs, cultures, medications, lines, fluids, notes and handover.
Developed by **Dr. Ismail Hassan**.

- Web app (iPhone: open in Safari, then Share > Add to Home Screen): `docs/icu/`
- Android app: `icu/` (packs `docs/icu` into the APK). Every push that changes it builds a signed APK and publishes it as the latest release, file `Safeer-ICU.apk`.

Patient data is stored on each device until the team server is connected: a Supabase project set up with `supabase/schema.sql` (row-level security: only approved accounts see patients), with its URL and public anon key in `docs/icu/config.js`. Never put the service_role key in this repository. `docs/icu/supabase.js` is the official supabase-js 2.121.0 browser build (MIT licence). Never commit patient data or backup files to this repository.

Visiting consultants (role `consultant`) see only the patients linked to them in `patient_access`, read-only, plus their own notes: run `supabase/consultants.sql` once after `schema.sql`, then `supabase/notifications.sql` (phone notifications; consultants see only their own notes).

New work goes to the `beta` branch, which builds a test version for admins; the "Approve test version for the team" workflow releases it.

The older CRRT Simulator code (`app/`, `docs/crrt/`) is kept here but no longer built.
