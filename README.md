# Safeer ICU

ICU patient follow-up app for the ICU team: admission, vitals, labs, cultures, medications, lines, fluids, notes and handover.
Developed by **Dr. Ismail Hassan**.

- Web app (iPhone: open in Safari, then Share > Add to Home Screen): `docs/icu/`
- Android app: `icu/` (packs `docs/icu` into the APK). Every push that changes it builds a signed APK and publishes it as the latest release, file `Safeer-ICU.apk`.

Patient data is stored on each device until a team server is configured in `docs/icu/config.js`. Never commit patient data or backup files to this repository.

The older CRRT Simulator code (`app/`, `docs/crrt/`) is kept here but no longer built.
