// Safeer ICU — configuration
// ---------------------------------------------------------------
// supabase: null -> DEMO mode: data is saved only on this device.
// Team server: put the Supabase project URL and its public "anon" key here
// (never the service_role / secret key), and set adminEmail to the doctor
// who approves new accounts. The database is set up with supabase/schema.sql.
// site: the web address of the app, used in confirmation / password emails
// opened from the Android app.
window.ICU_CONFIG = {
  supabase: null,   // e.g. { url: "https://xxxx.supabase.co", anonKey: "eyJ...", site: "https://ismaelhalsumaidaie-png.github.io/safeer-icu/icu/" }
  firebase: null,
  adminEmail: ""
};
