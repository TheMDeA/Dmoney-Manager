# Dmoney Manager sync — Supabase setup (Encrypted Sync)

All synced financial rows and receipt photos are automatically encrypted
client-side with **AES-256-GCM** before leaving the device. The 256-bit
encryption key is stored in the user's hidden Google Drive `appDataFolder`
(separate from Supabase) and cached in OS secure storage (Android Keystore /
iOS Keychain). Supabase only ever stores ciphertext and sync metadata.

## 1. Create (or reset) the project

1. Go to [supabase.com](https://supabase.com) and open your project (or create
   a new one on the **Free** plan).
2. If you are resetting an existing project, drop any old `public.*` sync
   tables and clear the `receipts` Storage bucket first.

## 2. Create the tables and Storage bucket

1. In the project dashboard, open the **SQL Editor** (left sidebar).
2. Open **New query**, paste the entire contents of
   `supabase/migrations/0001_init.sql` from this repo, and press **Run**.
3. It should finish with no errors (it is idempotent and safe to run twice).
4. Quick check: open the **Table Editor** — you should see exactly 3 tables
   (`sync_records`, `devices`, `sync_prefs`), each with Row Level Security
   enabled, and a private `receipts` bucket in **Storage** restricted to
   `application/octet-stream` (encrypted blobs, 10 MiB max).

## 3. Enable Google sign-in

1. Open **Authentication → Providers**, find **Google**, and enable it.
2. **Client ID** — paste your Web OAuth Client ID (same client used for Google
   Drive backup).
3. **Client Secret** — copy from Google Cloud Console (**APIs & Services →
   Credentials**).
4. Add `https://<project-ref>.supabase.co/auth/v1/callback` to **Authorized
   redirect URIs** on that Web OAuth client in Google Cloud Console.
5. **Save** the Google provider in Supabase.

## 4. App configuration

Copy **Project URL** and **anon `public` key** from **Project Settings → API**
into `lib/core/services/supabase_config.dart`. Never ship the `service_role`
key in the app.
