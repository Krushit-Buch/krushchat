# Play Store checklist

Last updated: 2026-12-08. Policy items are **not verified against current Play Console policy**. Re-check via web search before any release work.

| Item | Status | Notes |
|---|---|---|
| In-app account deletion | ✅ Built | Profile → Danger zone → Delete account. Re-auth (password / Google), then deletes sent messages, own chat previews, private + public profile, Auth user, local keys/prefs, FCM token, Google grant. Policy re-checked 2026-12-08 (support.google.com answer 13327111 / 10144311). |
| Web deletion link | ✅ Live (2026-12-08) | `https://krushchat-47a67.web.app/delete-account` — enter this in Play Console → App content → Data safety → Data deletion. Self-service sign in → delete; email fallback `krushchat.support@gmail.com` (manual, ≤30 days). Real sign-in/delete not yet tested end-to-end. |
| Release signing | ⚠️ Wired, key not created | `build.gradle.kts` reads `android/key.properties`; `bundleRelease` refuses to build without it. You create the upload key (see `release.md`). Register upload + Play app-signing SHA-1/256 in Firebase or Google Sign-In breaks in release. |
| Version code | ✅ | From `pubspec.yaml` (`0.1.0+1`); was hardcoded to 1. |
| Firebase Analytics SDK | ✅ Removed | Unused native `firebase-analytics` dependency removed (2026-12-08). Release classpath has no analytics/measurement SDK; only `firebase-measurement-connector` (interface, pulled by FCM, collects nothing). |
| Target API level | ⚠️ Verify | `targetSdk = 36`, `compileSdk = 36`. Check the current Play requirement. |
| Permissions | ✅ | Declared: INTERNET, ACCESS_NETWORK_STATE, WAKE_LOCK, VIBRATE, POST_NOTIFICATIONS — all used. Merged in by libraries (verified in merged manifest 2026-12-08): USE_BIOMETRIC + USE_FINGERPRINT (`firebase_auth` → `androidx.biometric`), c2dm RECEIVE + READ_GSERVICES (FCM / reCAPTCHA). All normal (no runtime prompt), none in Play's sensitive list. `url_launcher` adds none. RECEIVE_BOOT_COMPLETED removed. |
| Data safety form | ⚠️ Answers ready, not submitted | Collects/shares: Yes. Encrypted in transit: Yes. Accounts: username+password, OAuth (Google). Deletion: in-app + `https://krushchat-47a67.web.app/delete-account`. Shared: none (Firebase = service provider). Collected (not ephemeral): Email address (required; account mgmt, app functionality), Name = username (required; app functionality), User IDs = Firebase uid (required; app functionality, account mgmt), Photos = profile photo (optional; app functionality), Device or other IDs = FCM token (required; app functionality). **Not declared:** message content — E2EE exemption in Play's Data safety guidance (checked 2026-12-08). No location, contacts, analytics, crash logs, ad ID. |
| Backups | ✅ | `allowBackup=false`, data extraction rules exclude everything. |
| Cleartext traffic | ✅ | Disabled. |
| Target audience | ⚠️ Set in Console | 16+ (policy says so). In Play Console → App content → Target audience select only 16–17 and 18+. No age check in app; India DPDP treats 16–17 as children needing verifiable parental consent — legal gap, not handled. |
| Privacy policy URL | ✅ Live (2026-12-08) | `https://krushchat-47a67.web.app/privacy` — enter in Play Console → App content → Privacy policy. In-app link: Profile → About → Privacy Policy (opens browser). Deletion section anchor `#data-deletion`. Names Krushit Buch as developer (must match Play Console). Not legal advice. |
| Ads / tracking disclosure | ✅ | None in the app. |
| Email verification (v0.2) | ⚠️ Not deployed | Sign-up code emails are sent via Gmail. Data safety: no new data type (email address is already declared; code hashes + send counters are account management/security). Privacy policy text updated locally (verification records, Gmail delivery, 7-day deletion of unverified sign-ups); **redeploy hosting together with the functions**. |
| Chat key backup (v0.2) | ⚠️ Not deployed | Optional, user-enabled. Stores only an encrypted copy of the user's encryption keys (`users/{uid}/private/keyBackup`); KrushChat can't decrypt it. Data safety: no new user-visible data type (E2EE material, like message content). Deleted with the account (app, web page). Privacy policy updated locally — **redeploy hosting with the rules**. No new permissions (clipboard write needs none). |

