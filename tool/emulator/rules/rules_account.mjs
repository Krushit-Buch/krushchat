// Firestore rules test: accounts (v0.2 step 1 email verification gate, public
// and private profile, step 2 encrypted key backup) against the local emulators.
// Run: firebase emulators:start --only auth,firestore --project krushchat-47a67
//      node tool/emulator/rules/rules_account.mjs    (exit code 1 on any failure)
// Emulator only: creates throwaway @example.test users on 127.0.0.1; never point it at production.
const P = "krushchat-47a67";
const AUTH = "http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1";
const DB = `projects/${P}/databases/(default)/documents`;
const FS = `http://127.0.0.1:8080/v1/${DB}`;
let pass = 0, fail = 0;
const check = (n, ok, x = "") => { ok ? pass++ : fail++; console.log(`${ok ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const post = async (url, body, token) => {
  const r = await fetch(url, { method: "POST", headers: { "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}) }, body: JSON.stringify(body) });
  return { status: r.status, json: await r.json().catch(() => ({})) };
};
async function user(verified = true) {
  const email = `g-${Date.now()}-${Math.random().toString(36).slice(2)}@example.test`;
  const su = await post(`${AUTH}/accounts:signUp?key=fake`, { email, password: "TestOnly-pass-123", returnSecureToken: true });
  if (verified) {
    await post(`${AUTH}/accounts:update?key=fake`, { localId: su.json.localId, emailVerified: true }, "owner");
    const si = await post(`${AUTH}/accounts:signInWithPassword?key=fake`, { email, password: "TestOnly-pass-123", returnSecureToken: true });
    return { uid: si.json.localId, token: si.json.idToken };
  }
  return { uid: su.json.localId, token: su.json.idToken };
}
const hex = (n, c = "a") => c.repeat(n);
const rid = (n = 20) => Array.from({ length: n }, () => "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"[Math.floor(Math.random() * 62)]).join("");
const val = (v) => v === null ? { nullValue: null }
  : Array.isArray(v) ? { arrayValue: { values: v.map(val) } }
  : typeof v === "boolean" ? { booleanValue: v }
  : typeof v === "number" ? { integerValue: String(v) }
  : typeof v === "string" ? { stringValue: v }
  : { mapValue: { fields: Object.fromEntries(Object.entries(v).map(([k, x]) => [k, val(x)])) } };
const fields = (o) => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, val(v)]));
function upd(path, data, { mask, transforms = [], exists } = {}) {
  const w = { update: { name: `${DB}/${path}`, fields: fields(data) } };
  if (mask) w.updateMask = { fieldPaths: mask };
  if (transforms.length) w.updateTransforms = transforms;
  if (exists !== undefined) w.currentDocument = { exists };
  return w;
}
const ts = (f) => ({ fieldPath: f, setToServerValue: "REQUEST_TIME" });
const inc = (f, n = 1) => ({ fieldPath: f, increment: { integerValue: String(n) } });
const commit = async (u, writes) => (await post(`${FS}:commit`, { writes }, u.token)).status;
const hdr = (u) => ({ headers: { authorization: `Bearer ${u.token}` } });
const getS = async (u, path) => (await fetch(`${FS}/${path}`, hdr(u))).status;
const delS = async (u, path) => (await fetch(`${FS}/${path}`, { method: "DELETE", ...hdr(u) })).status;
const listS = async (u, path) => (await fetch(`${FS}/${path}`, hdr(u))).status;

const enc = (sender, members, extra = {}) => ({
  v: 3, senderId: sender.uid, senderKey: hex(64, "c"), iv: Array.from({ length: 24 }, () => "0123456789abcdef"[Math.floor(Math.random() * 16)]).join(""), content: hex(96, "b"),
  wraps: Object.fromEntries(members.map((m) => [m.uid, { k: hex(96), n: hex(24), pk: hex(64, "d") }])),
  ...extra,
});
const groupWrite = (gid, admin, members, { extra = {}, drop = [], metaFor } = {}) => {
  const data = { type: "group", participants: members.map((m) => m.uid), admin: admin.uid, meta: enc(admin, metaFor ?? members), ...extra };
  for (const k of drop) delete data[k];
  return upd(`chats/${gid}`, data, { transforms: [ts("createdAt"), ts("lastTimestamp")], exists: false });
};
const msgData = (sender, wrapsFor, extra = {}) => ({ ...enc(sender, wrapsFor), type: "text", encrypted: true, status: { read: false }, ...extra });
function send(chatId, sender, wrapsFor, { bump = [], msgId = rid(), lastId, msgExtra = {}, noMsg = false, chatExtra = {}, chatMask = [] } = {}) {
  const writes = [];
  if (!noMsg) writes.push(upd(`chats/${chatId}/messages/${msgId}`, msgData(sender, wrapsFor, msgExtra), { transforms: [ts("timestamp")], exists: false }));
  writes.push(upd(`chats/${chatId}`, { lastMsg: { ...enc(sender, wrapsFor), id: lastId ?? msgId }, ...chatExtra },
    { mask: ["lastMsg", ...chatMask], transforms: [ts("lastTimestamp"), ...bump.map((o) => inc("unread.`" + o.uid + "`"))] }));
  return { writes, msgId };
}
const setMembers = (gid, list, { meta, admin } = {}) => {
  const data = { participants: list.map((m) => m.uid) };
  const mask = ["participants"];
  if (meta) { data.meta = meta; mask.push("meta"); }
  if (admin) { data.admin = admin.uid; mask.push("admin"); }
  return [upd(`chats/${gid}`, data, { mask })];
};

const tsVal = (d) => ({ timestampValue: d.toISOString() });
const profile = (u, extra = {}) => ({ uid: u.uid, username: "Test", usernameLower: "test", publicKey: hex(64, "1"), ...extra });
const createProfile = (u, data, { createdAt = true } = {}) =>
  commit(u, [upd(`users/${u.uid}`, data, { transforms: createdAt ? [ts("createdAt")] : [], exists: false })]);
const listUsers = async (u, limit) => (await post(`${FS}:runQuery`, {
  structuredQuery: { from: [{ collectionId: "users" }], ...(limit ? { limit } : {}) },
}, u.token)).status;
const backup = (extra = {}, drop = []) => {
  const d = {
    v: 1, method: "passphrase", salt: hex(32, "2"), kdf: { m: 19456, t: 2, p: 1 },
    nonce: hex(24, "3"), ciphertext: hex(96, "4"), publicKey: hex(64, "5"), ...extra,
  };
  for (const k of drop) delete d[k];
  return d;
};
const writeBackup = (u, data, { serverTime = true, owner = u } = {}) =>
  commit(u, [upd(`users/${owner.uid}/private/keyBackup`, data, { transforms: serverTime ? [ts("updatedAt")] : [] })]);

const V = await user(true);      // verified
const W = await user(true);      // another verified user
const N = await user(false);     // email/password, not verified yet

// ── Step 1: the verification gate ─────────────────────────────────────────
check("unverified can't create a profile", await createProfile(N, profile(N)) === 403);
check("unverified can't search users", await listUsers(N, 5) === 403);
check("unverified can't write a key backup", await writeBackup(N, backup(), { owner: N }) === 403);
check("unverified can't start a direct chat", await commit(N, send([N.uid, V.uid].sort().join("_"), N, [N, V],
  { chatExtra: { participants: [N.uid, V.uid].sort() }, chatMask: ["participants"] }).writes) === 403);
check("unverified can't create a group", await commit(N, [groupWrite("g-" + rid(), N, [N, V])]) === 403);
check("unverified may write own private account doc", await commit(N, [upd(`users/${N.uid}/private/account`, { email: "n@example.test" })]) === 200);
check("unverified may read own private account doc", await getS(N, `users/${N.uid}/private/account`) === 200);
check("unverified may delete own private account doc", await delS(N, `users/${N.uid}/private/account`) === 200);
check("verification codes collection closed (unverified)", await getS(N, `emailVerifications/${N.uid}`) === 403);
check("verification codes collection closed (write)", await commit(N, [upd(`emailVerifications/${N.uid}`, { code: "123456" })]) === 403);
check("send limits collection closed", await getS(V, "emailSendLimits/_global") === 403);
check("signed-out read denied", await (await fetch(`${FS}/users/${V.uid}`)).status === 403);

// ── Public profile ────────────────────────────────────────────────────────
check("verified creates own profile", await createProfile(V, profile(V)) === 200);
await createProfile(W, profile(W));
check("unverified can get its own profile path", await getS(N, `users/${N.uid}`) !== 403);
check("unverified can't read someone else's profile", await getS(N, `users/${V.uid}`) === 403);
check("verified reads another profile", await getS(W, `users/${V.uid}`) === 200);
check("search with limit 20", await listUsers(V, 20) === 200);
check("search with limit 21 denied", await listUsers(V, 21) === 403);
check("search without limit denied", await listUsers(V) === 403);
check("profile for someone else denied", await commit(V, [upd(`users/${W.uid}`, profile(W, { username: "Hacked" }))]) === 403);
check("unknown profile field denied", await commit(V, [upd(`users/${V.uid}`, profile(V, { email: "x@example.test" }))]) === 403);
check("uid mismatch denied", await commit(V, [upd(`users/${V.uid}`, profile(V, { uid: W.uid }))]) === 403);
check("bad public key denied", await commit(V, [upd(`users/${V.uid}`, profile(V, { publicKey: "XYZ" }))]) === 403);
check("username over 50 chars denied", await commit(V, [upd(`users/${V.uid}`, profile(V, { username: "a".repeat(51) }))]) === 403);
check("non-Google photo URL denied", await commit(V, [upd(`users/${V.uid}`, { photoUrl: "https://evil.example/x.png" }, { mask: ["photoUrl"] })]) === 403);
check("Google photo URL allowed", await commit(V, [upd(`users/${V.uid}`, { photoUrl: "https://lh3.googleusercontent.com/a/abc" }, { mask: ["photoUrl"] })]) === 200);
check("inline JPEG photo allowed", await commit(V, [upd(`users/${V.uid}`, { photoUrl: "data:image/jpeg;base64,AAAA" }, { mask: ["photoUrl"] })]) === 200);
check("SVG data photo denied", await commit(V, [upd(`users/${V.uid}`, { photoUrl: "data:image/svg+xml;base64,AAAA" }, { mask: ["photoUrl"] })]) === 403);
const U2 = await user(true);
check("client-chosen createdAt denied", await commit(U2, [{ update: { name: `${DB}/users/${U2.uid}`,
  fields: { ...fields(profile(U2)), createdAt: tsVal(new Date(2020, 0, 1)) } }, currentDocument: { exists: false } }]) === 403);
check("createdAt can't change later", await commit(V, [{ update: { name: `${DB}/users/${V.uid}`,
  fields: { ...fields(profile(V)), createdAt: tsVal(new Date(2020, 0, 1)) } } }]) === 403);
check("overwrite dropping createdAt denied", await commit(V, [upd(`users/${V.uid}`, profile(V))]) === 403);
check("someone else can't delete my profile", await delS(W, `users/${V.uid}`) === 403);

// ── Private account doc ───────────────────────────────────────────────────
const acct = (u, d) => commit(u, [upd(`users/${u.uid}/private/account`, d)]);
check("private account doc: allowed fields", await acct(V, { email: "v@example.test", fcmToken: "t".repeat(100), currentSessionId: "s".repeat(32), onboardingDone: true }) === 200);
check("private: unknown field denied", await acct(V, { isAdmin: true }) === 403);
check("private: onboardingDone must be bool", await acct(V, { onboardingDone: "yes" }) === 403);
check("private: session id over 64 chars denied", await acct(V, { currentSessionId: "s".repeat(65) }) === 403);
check("private: email over 320 chars denied", await acct(V, { email: "e".repeat(321) }) === 403);
check("private: other doc id denied", await commit(V, [upd(`users/${V.uid}/private/notes`, { email: "x" })]) === 403);
check("private: someone else can't read it", await getS(W, `users/${V.uid}/private/account`) === 403);
check("private: someone else can't write it", await commit(W, [upd(`users/${V.uid}/private/account`, { currentSessionId: "x" })]) === 403);
check("private: someone else can't list it", await listS(W, `users/${V.uid}/private`) === 403);

// ── Step 2: encrypted key backup ──────────────────────────────────────────
check("backup: passphrase backup accepted", await writeBackup(V, backup()) === 200);
check("backup: recovery-key backup (no kdf) accepted", await writeBackup(V, backup({ method: "recoveryKey" }, ["kdf"])) === 200);
check("backup: recovery key with kdf denied", await writeBackup(V, backup({ method: "recoveryKey" })) === 403);
check("backup: passphrase without kdf denied", await writeBackup(V, backup({}, ["kdf"])) === 403);
check("backup: unknown method denied", await writeBackup(V, backup({ method: "plain" })) === 403);
check("backup: weak KDF memory denied", await writeBackup(V, backup({ kdf: { m: 1024, t: 2, p: 1 } })) === 403);
check("backup: KDF extra field denied", await writeBackup(V, backup({ kdf: { m: 19456, t: 2, p: 1, x: 1 } })) === 403);
check("backup: short salt denied", await writeBackup(V, backup({ salt: hex(30, "2") })) === 403);
check("backup: bad nonce denied", await writeBackup(V, backup({ nonce: hex(24, "Z") })) === 403);
check("backup: non-hex ciphertext denied", await writeBackup(V, backup({ ciphertext: "g".repeat(96) })) === 403);
check("backup: ciphertext over 8192 denied", await writeBackup(V, backup({ ciphertext: hex(8194, "4") })) === 403);
check("backup: tiny ciphertext denied", await writeBackup(V, backup({ ciphertext: hex(30, "4") })) === 403);
check("backup: missing public key denied", await writeBackup(V, backup({}, ["publicKey"])) === 403);
check("backup: version 2 denied", await writeBackup(V, backup({ v: 2 })) === 403);
check("backup: extra field denied", await writeBackup(V, backup({ plaintextKey: hex(64) })) === 403);
check("backup: client updatedAt denied", await commit(V, [{ update: { name: `${DB}/users/${V.uid}/private/keyBackup`,
  fields: { ...fields(backup()), updatedAt: tsVal(new Date()) } } }]) === 403);
check("backup: someone else's backup can't be written", await writeBackup(W, backup(), { owner: V }) === 403);
check("backup: someone else can't read it", await getS(W, `users/${V.uid}/private/keyBackup`) === 403);
check("backup: owner reads it", await getS(V, `users/${V.uid}/private/keyBackup`) === 200);
check("backup: owner deletes it", await delS(V, `users/${V.uid}/private/keyBackup`) === 200);

// ── Account deletion: own data only ───────────────────────────────────────
check("owner deletes own private doc", await delS(V, `users/${V.uid}/private/account`) === 200);
check("owner deletes own profile", await delS(V, `users/${V.uid}`) === 200);

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
