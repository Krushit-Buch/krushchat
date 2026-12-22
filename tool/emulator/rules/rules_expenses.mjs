// Firestore rules test: expense ledger (step 5) against the local emulators.
// Run: firebase emulators:start --only auth,firestore --project krushchat-47a67
//      node tool/emulator/rules/rules_expenses.mjs   (exit code 1 on any failure)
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
const setMembers = (gid, list, { meta, admin } = {}) => {
  const data = { participants: list.map((m) => m.uid) };
  const mask = ["participants"];
  if (meta) { data.meta = meta; mask.push("meta"); }
  if (admin) { data.admin = admin.uid; mask.push("admin"); }
  return [upd(`chats/${gid}`, data, { mask })];
};

// ── Ledger helpers ────────────────────────────────────────────────────────
const OWNER = { token: "owner" };
const pubOf = {};
async function setPub(u, c) {
  pubOf[u.uid] = hex(64, c);
  return commit(OWNER, [upd(`users/${u.uid}`, { publicKey: pubOf[u.uid] }, { mask: ["publicKey"] })]);
}
const wrap = (writer, pk) => ({ k: hex(96), n: hex(24), pk, by: writer.uid, bk: hex(64, "e") });
const wrapsFor = (writer, members) => Object.fromEntries(members.map((m) => [m.uid, wrap(writer, pubOf[m.uid])]));
const stateCreate = (chat, by, { epoch = 1, cur = "INR", extra = {} } = {}) =>
  upd(`chats/${chat}/ledger/state`, { cur, epoch, createdBy: by.uid, ...extra }, { transforms: [ts("createdAt")], exists: false });
const keysCreate = (chat, epoch, writer, members, { w, extra = {} } = {}) =>
  upd(`chats/${chat}/ledgerKeys/${epoch}`, { c: hex(64, "f"), w: w ?? wrapsFor(writer, members), createdBy: writer.uid, ...extra }, { transforms: [ts("createdAt")], exists: false });
const rotate = (chat, epoch) => upd(`chats/${chat}/ledger/state`, { epoch }, { mask: ["epoch"] });
const ct = (n = 64) => hex(n, "a");
const entryCreate = (chat, id, by, e, extra = {}) =>
  upd(`chats/${chat}/expenses/${id}`, { by: by.uid, e, iv: hex(24), ct: ct(), ...extra }, { transforms: [ts("t")], exists: false });
const entryEdit = (chat, id, by, editor, e, { extra = {}, drop = [], mask } = {}) => {
  const data = { by: by.uid, e, iv: hex(24, "1"), ct: ct(80), ub: editor.uid, ...extra };
  for (const k of drop) delete data[k];
  return upd(`chats/${chat}/expenses/${id}`, data, { mask: mask ?? [...Object.keys(data), "u"].filter((k) => k !== "t"), transforms: [ts("u")] });
};
const tomb = (chat, id, by, editor, e) =>
  upd(`chats/${chat}/expenses/${id}`, { by: by.uid, e, ub: editor.uid, del: true }, { mask: ["by", "e", "ub", "del", "iv", "ct", "u"], transforms: [ts("u")] });
const rewrap = (chat, epoch, writer, member, pk, { lw = member.uid, extraW = {} } = {}) => {
  const data = { w: { [member.uid]: wrap(writer, pk), ...extraW }, lw };
  const mask = [...Object.keys(data.w).map((k) => "w.`" + k + "`"), "lw"];
  return upd(`chats/${chat}/ledgerKeys/${epoch}`, data, { mask });
};

const [A, B, C, D] = [await user(), await user(), await user(), await user()];
await setPub(A, "1"); await setPub(B, "2"); await setPub(C, "3"); await setPub(D, "4");
const g = "g-" + rid();
check("setup: group A (admin), B, C", await commit(A, [groupWrite(g, A, [A, B, C])]) === 200);

// ── Create ledger ─────────────────────────────────────────────────────────
check("outsider can't create a ledger", await commit(D, [stateCreate(g, D), keysCreate(g, 1, D, [D])]) === 403);
check("state without key doc denied", await commit(A, [stateCreate(g, A)]) === 403);
check("unknown currency denied", await commit(A, [stateCreate(g, A, { cur: "XYZ" }), keysCreate(g, 1, A, [A, B, C])]) === 403);
check("JPY (0 decimals) denied", await commit(A, [stateCreate(g, A, { cur: "JPY" }), keysCreate(g, 1, A, [A, B, C])]) === 403);
check("start at epoch 2 denied", await commit(A, [stateCreate(g, A, { epoch: 2 }), keysCreate(g, 2, A, [A, B, C])]) === 403);
check("createdBy someone else denied", await commit(A, [stateCreate(g, B), keysCreate(g, 1, A, [A, B, C])]) === 403);
check("wrap for a non-member denied", await commit(A, [stateCreate(g, A), keysCreate(g, 1, A, [A, B, C, D])]) === 403);
check("key doc without own wrap denied", await commit(A, [stateCreate(g, A), keysCreate(g, 1, A, [B, C])]) === 403);
check("own wrap written by someone else denied", await commit(A, [stateCreate(g, A), keysCreate(g, 1, A, [A, B], { w: { [A.uid]: wrap(B, pubOf[A.uid]) } })]) === 403);
check("bad commitment denied", await commit(A, [stateCreate(g, A), keysCreate(g, 1, A, [A, B, C], { extra: { c: "zz" } })]) === 403);
check("extra state field denied", await commit(A, [stateCreate(g, A, { extra: { x: 1 } }), keysCreate(g, 1, A, [A, B, C])]) === 403);
check("create ledger (state + epoch 1)", await commit(B, [stateCreate(g, B), keysCreate(g, 1, B, [A, B, C])]) === 200);

// ── Read ──────────────────────────────────────────────────────────────────
check("member reads state", await getS(C, `chats/${g}/ledger/state`) === 200);
check("member reads keys", await getS(C, `chats/${g}/ledgerKeys/1`) === 200);
check("member lists expenses", await listS(C, `chats/${g}/expenses`) === 200);
check("outsider can't read state", await getS(D, `chats/${g}/ledger/state`) === 403);
check("outsider can't read keys", await getS(D, `chats/${g}/ledgerKeys/1`) === 403);
check("outsider can't list expenses", await listS(D, `chats/${g}/expenses`) === 403);

// ── State changes ─────────────────────────────────────────────────────────
check("change currency denied", await commit(A, [upd(`chats/${g}/ledger/state`, { cur: "USD" }, { mask: ["cur"] })]) === 403);
check("rotation while every wrap is a member denied", await commit(A, [rotate(g, 2), keysCreate(g, 2, A, [A, B, C])]) === 403);
check("state delete denied", await delS(A, `chats/${g}/ledger/state`) === 403);
check("key doc delete denied", await delS(A, `chats/${g}/ledgerKeys/1`) === 403);

// ── Entries ───────────────────────────────────────────────────────────────
const e1 = rid();
check("member adds an entry", await commit(B, [entryCreate(g, e1, B, 1)]) === 200);
check("entry as someone else denied", await commit(B, [entryCreate(g, rid(), A, 1)]) === 403);
check("entry with wrong epoch denied", await commit(B, [entryCreate(g, rid(), B, 2)]) === 403);
check("entry with extra field denied", await commit(B, [entryCreate(g, rid(), B, 1, { amount: 100 })]) === 403);
check("non-hex ciphertext denied", await commit(B, [entryCreate(g, rid(), B, 1, { ct: "zz".repeat(20) })]) === 403);
check("oversized ciphertext denied", await commit(B, [entryCreate(g, rid(), B, 1, { ct: hex(16386) })]) === 403);
check("bad iv denied", await commit(B, [entryCreate(g, rid(), B, 1, { iv: "123" })]) === 403);
check("outsider adds entry denied", await commit(D, [entryCreate(g, rid(), D, 1)]) === 403);
check("creator edits", await commit(B, [entryEdit(g, e1, B, B, 1)]) === 200);
check("other member edits denied", await commit(C, [entryEdit(g, e1, B, C, 1)]) === 403);
check("admin edits someone's entry", await commit(A, [entryEdit(g, e1, B, A, 1)]) === 200);
check("edit claiming another editor denied", await commit(B, [entryEdit(g, e1, B, A, 1)]) === 403);
check("edit changing the creator denied", await commit(A, [entryEdit(g, e1, A, A, 1)]) === 403);
check("edit to a wrong epoch denied", await commit(B, [entryEdit(g, e1, B, B, 2)]) === 403);
check("edit changing t denied", await commit(B, [entryEdit(g, e1, B, B, 1, { mask: ["by", "e", "iv", "ct", "ub", "u", "t"] })]) === 403);
check("entry hard delete denied", await delS(B, `chats/${g}/expenses/${e1}`) === 403);
check("other member tombstones denied", await commit(C, [tomb(g, e1, B, C, 1)]) === 403);
check("creator tombstones", await commit(B, [tomb(g, e1, B, B, 1)]) === 200);
check("edit after tombstone denied", await commit(B, [entryEdit(g, e1, B, B, 1)]) === 403);
const e2 = rid();
await commit(C, [entryCreate(g, e2, C, 1)]);
check("tombstone keeping ciphertext denied", await commit(C, [upd(`chats/${g}/expenses/${e2}`, { by: C.uid, e: 1, ub: C.uid, del: true }, { mask: ["by", "e", "ub", "del", "u"], transforms: [ts("u")] })]) === 403);
check("admin tombstones someone's entry", await commit(A, [tomb(g, e2, C, A, 1)]) === 200);

// ── Wraps ─────────────────────────────────────────────────────────────────
check("overwrite a valid wrap denied", await commit(C, [rewrap(g, 1, C, B, pubOf[B.uid])]) === 403);
await setPub(B, "5"); // B on a new phone
check("re-wrap with a key that isn't B's denied", await commit(C, [rewrap(g, 1, C, B, hex(64, "9"))]) === 403);
check("re-wrap without lw denied", await commit(C, [upd(`chats/${g}/ledgerKeys/1`, { w: { [B.uid]: wrap(C, pubOf[B.uid]) } }, { mask: ["w.`" + B.uid + "`"] })]) === 403);
check("re-wrap with lw naming someone else denied", await commit(C, [rewrap(g, 1, C, B, pubOf[B.uid], { lw: A.uid })]) === 403);
check("re-wrap two members at once denied", await commit(C, [rewrap(g, 1, C, B, pubOf[B.uid], { extraW: { [A.uid]: wrap(C, pubOf[A.uid]) } })]) === 403);
check("re-wrap written as someone else denied", await commit(C, [rewrap(g, 1, A, B, pubOf[B.uid])]) === 403);
check("outsider re-wraps denied", await commit(D, [rewrap(g, 1, D, B, pubOf[B.uid])]) === 403);
check("re-wrap a stale wrap with the member's new key", await commit(C, [rewrap(g, 1, C, B, pubOf[B.uid])]) === 200);
check("now valid again: overwrite denied", await commit(A, [rewrap(g, 1, A, B, pubOf[B.uid])]) === 403);
check("wrap for a non-member denied", await commit(C, [rewrap(g, 1, C, D, pubOf[D.uid])]) === 403);
check("remove a wrap denied", await commit(C, [upd(`chats/${g}/ledgerKeys/1`, { lw: A.uid }, { mask: ["w.`" + A.uid + "`", "lw"] })]) === 403);
check("change commitment denied", await commit(C, [upd(`chats/${g}/ledgerKeys/1`, { c: hex(64, "0") }, { mask: ["c"] })]) === 403);

// ── Removal and rotation ──────────────────────────────────────────────────
check("admin removes C", await commit(A, setMembers(g, [A, B])) === 200);
check("removed member can't read state", await getS(C, `chats/${g}/ledger/state`) === 403);
check("removed member can't list expenses", await listS(C, `chats/${g}/expenses`) === 403);
check("removed member can't add entries", await commit(C, [entryCreate(g, rid(), C, 1)]) === 403);
check("rotation wrapping the removed member denied", await commit(A, [rotate(g, 2), keysCreate(g, 2, A, [A, B, C])]) === 403);
check("rotation skipping an epoch denied", await commit(A, [rotate(g, 3), keysCreate(g, 3, A, [A, B])]) === 403);
check("rotation without key doc denied", await commit(A, [rotate(g, 2)]) === 403);
const e3 = rid();
check("rotate + add an entry in one batch", await commit(B, [rotate(g, 2), keysCreate(g, 2, B, [A, B]), entryCreate(g, e3, B, 2)]) === 200);
check("entry under the old epoch denied", await commit(B, [entryCreate(g, rid(), B, 1)]) === 403);
check("rotation again (no non-member) denied", await commit(A, [rotate(g, 3), keysCreate(g, 3, A, [A, B])]) === 403);

// ── Direct chat ───────────────────────────────────────────────────────────
const dm = [A.uid, B.uid].sort().join("_");
check("outsider can't create a 1:1 ledger", await commit(D, [stateCreate(dm, D), keysCreate(dm, 1, D, [D])]) === 403);
check("create 1:1 ledger", await commit(A, [stateCreate(dm, A, { cur: "USD" }), keysCreate(dm, 1, A, [A, B])]) === 200);
const d1 = rid();
check("1:1 entry", await commit(A, [entryCreate(dm, d1, A, 1)]) === 200);
check("1:1 peer edits someone's entry denied (no admin)", await commit(B, [entryEdit(dm, d1, A, B, 1)]) === 403);
check("1:1 rotation denied", await commit(A, [rotate(dm, 2), keysCreate(dm, 2, A, [A, B])]) === 403);
check("outsider can't read 1:1 ledger", await getS(D, `chats/${dm}/ledger/state`) === 403);

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
