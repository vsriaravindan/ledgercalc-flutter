// Supabase connection for shared ledgers.
//
// The anonymous key is public by design (it is the same key the old Kotlin app
// shipped and it is protected by row-level security on the project). It is not
// a new secret: it is read from --dart-define at build time and only falls back
// to the value the previous app already shipped, so a release build stays
// reproducible without a secrets file.
//
//   flutter build apk --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
const String kSupabaseUrl = String.fromEnvironment(
  'SUPABASE_URL',
  defaultValue: 'https://iuhbtmfdvfuurtkszvar.supabase.co',
);

const String kSupabaseAnonKey = String.fromEnvironment(
  'SUPABASE_ANON_KEY',
  defaultValue: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Iml1aGJ0bWZkdmZ1dXJ0a3N6dmFyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODM2NzgwNTEsImV4cCI6MjA5OTI1NDA1MX0.anHXCRBktYo4tWRCRAkkE0yQwG_GSujfo8UWvdLedeU',
);
