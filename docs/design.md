# Design

Base design system: `theme/` (AppColors extension, light/dark themes, ThemeController). `UI_UX_AND_DESIGN.md` describes the older look and is partly outdated.

## Decisions (2026-12-08, via ui-ux-pro-max)
- **Error states over silent failure.** Send failure: floating snackbar "Message not sent. <reason>" + Retry; input text restored.
- **Undecryptable messages**: lock icon + italic explanation in the bubble, with a Semantics label. No raw ciphertext shown.
- **Key-change banner**: below the app bar. Error tint, `gpp_maybe_rounded` icon, live region, "OK" to acknowledge. Sending is blocked until acknowledged.
- **Search**: 350 ms debounce; loading, error and empty states; no email shown in results.
- **Delete chat**: confirm dialog; the item is removed immediately (optimistic) and restored on failure.
- **Inputs**: display name max 50 chars with counter; message max 4000.
- **Lock screen**: notifications use private visibility and a generic body.
- **About**: card between Account and Danger zone with "Privacy Policy" (shield icon, subtitle, open-in-new trailing icon = leaves the app). Opens the browser; snackbar with the URL if no browser can open it.
- **Delete account**: own "Danger zone" card below Account, apart from Sign Out. The full screen doubles as the confirmation: warning icon, plain list of what's deleted (icon + text, not color alone), what's kept, password field with show/hide + autofill (or Google note), red full-width button with spinner and live step text, Cancel. Back is disabled while deleting. No extra "type DELETE" step (Play: no undue obstacles).
