// Safeer ICU — configuration
// ---------------------------------------------------------------
// supabase: null -> DEMO mode: data is saved only on this device.
// Team server: put the Supabase project URL and its public "anon" key here
// (never the service_role / secret key), and set adminEmail to the doctor
// who approves new accounts (optional: the server already knows the admin). The database is set up with supabase/schema.sql.
// site: the web address of the app, used in confirmation / password emails
// opened from the Android app.
window.ICU_CONFIG = {
  supabase: {
    url: "https://xjsroxuvfosgfqezcrnq.supabase.co",
    anonKey: "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Inhqc3JveHV2Zm9zZ2ZxZXpjcm5xIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTc4ODIzMDYsImV4cCI6MjExMzQ1ODMwNn0.u4Pw6zKqLZI1KR1SncgJn47ERvLycjDUEVZS9tDw5Yo",
    site: "https://ismaelhalsumaidaie-png.github.io/safeer-icu/icu/"
  },
  firebase: null,
  adminEmail: ""
};
