# CRRT Simulator – Android app

Prismaflex-style CRRT training simulator for ICU trainees.
Developed by **Dr. Ismail Hassan**. For education only – not a medical device.

The app runs fully offline: the simulator page lives in `app/src/main/assets/index.html`.

## Get the APK (no computer setup needed)
1. Create a free account at github.com and make a **new repository** (private is fine).
2. Upload **all files and folders** from this zip into it (unzip first; keep the `.github` folder).
   *On a phone, the GitHub website upload works; on a PC drag-and-drop the whole folder.*
3. Open the **Actions** tab. The workflow "Build CRRT Simulator APK" runs automatically (~3–5 min).
   If it doesn't start, click it and press **Run workflow**.
4. When it shows a green tick, open the run and download **CRRT-Simulator-APK** (a zip containing `CRRT-Simulator.apk`).
5. Copy the APK to the phone, tap it, and allow "Install unknown apps" when asked.

New builds are signed with the same key (`app/crrt-sim.keystore`), so updates install over the old version.

## Updating the simulator
Edit `app/src/main/assets/index.html`, raise `versionCode` / `versionName` in `app/build.gradle`, push – GitHub builds a new APK.

## Android Studio (alternative)
Open the folder in Android Studio → Build → Build APK(s).

## Play Store (optional, later)
Play Store needs an App Bundle (`./gradlew bundleRelease`) and its own private upload key – keep that key out of public repositories.

Requires Android 8.0 or newer.
