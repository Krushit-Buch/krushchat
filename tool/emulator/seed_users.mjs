// Creates verified test accounts in the LOCAL Auth emulator, so the app can
// sign in without the email-code step (the emulator sends no email).
//
//   firebase emulators:start --only auth,firestore --project krushchat-47a67
//   node tool/emulator/seed_users.mjs            (Alice, Bob, Carol)
//   SEED_SET=store node tool/emulator/seed_users.mjs   (store screenshots)
//
// Emulator only: refuses any host other than localhost. Safe to re-run.
// These are throwaway test values, never real credentials.

const HOST = process.env.FIREBASE_AUTH_EMULATOR_HOST || 'localhost:9099';
if (!/^(localhost|127\.0\.0\.1):\d+$/.test(HOST)) {
  console.error(`Refusing to seed ${HOST}: emulator on localhost only.`);
  process.exit(2);
}

const PASSWORD = 'emulator-only-pass-1';
// SEED_SET=store seeds the accounts used for Play Store screenshots
// (see docs/play-store-checklist.md → Screenshots).
const USERS = process.env.SEED_SET === 'store'
  ? [
      { email: 'rohan@example.test', displayName: 'Rohan Mehta' },
      { email: 'maya@example.test', displayName: 'Maya Iyer' },
      { email: 'arjun@example.test', displayName: 'Arjun Rao' },
    ]
  : [
      { email: 'alice@example.test', displayName: 'Alice' },
      { email: 'bob@example.test', displayName: 'Bob' },
      { email: 'carol@example.test', displayName: 'Carol' },
    ];

const BASE = `http://${HOST}/identitytoolkit.googleapis.com/v1`;
const post = async (path, body, admin = false) => {
  const res = await fetch(`${BASE}/${path}?key=emulator`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      // The Auth emulator treats "Bearer owner" as an admin.
      ...(admin ? { Authorization: 'Bearer owner' } : {}),
    },
    body: JSON.stringify(body),
  });
  return { ok: res.ok, json: await res.json() };
};

for (const u of USERS) {
  let r = await post('accounts:signUp', {
    email: u.email,
    password: PASSWORD,
    returnSecureToken: true,
  });
  if (!r.ok && r.json?.error?.message === 'EMAIL_EXISTS') {
    r = await post('accounts:signInWithPassword', {
      email: u.email,
      password: PASSWORD,
      returnSecureToken: true,
    });
  }
  if (!r.ok) {
    console.error(`${u.email}: ${r.json?.error?.message ?? 'failed'}`);
    process.exitCode = 1;
    continue;
  }
  const upd = await post(
    'accounts:update',
    { localId: r.json.localId, emailVerified: true, displayName: u.displayName },
    true,
  );
  console.log(`${u.email}: ${upd.ok ? 'ready (verified)' : 'verify failed'}`);
  if (!upd.ok) process.exitCode = 1;
}
console.log('Password for all test accounts: PASSWORD in tool/emulator/seed_users.mjs');
