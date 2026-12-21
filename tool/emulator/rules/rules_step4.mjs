// Firestore rules test: message features (step 4: receipts incl. k/kr, typing, edit, delete, reactions)
// against the local emulators. Includes step 3 cases it depends on.
// Run: firebase emulators:start --only auth,firestore --project krushchat-47a67
//      node tool/emulator/rules/rules_step4.mjs    (exit code 1 on any failure)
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

// ── Step 4 helpers ────────────────────────────────────────────────────────
const valT = (v) => v instanceof Date ? { timestampValue: v.toISOString() } : val(v);
const fieldsT = (o) => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, v instanceof Date ? valT(v) : val(v)]));
function updT(path, data, opts = {}) { const w = upd(path, {}, opts); w.update.fields = fieldsT(data); return w; }
const OWNER = { token: "owner" };
const ago = (ms) => new Date(Date.now() - ms);
const q = (s) => "`" + s + "`";
const runQuery = async (u, coll, field, value) => (await post(`${FS}:runQuery`, {
  structuredQuery: { from: [{ collectionId: coll, allDescendants: true }],
    where: { fieldFilter: { field: { fieldPath: field }, op: "EQUAL", value: { stringValue: value } } }, limit: 400 },
}, u.token)).status;
const react = { n: hex(24, "1"), c: hex(40, "2") };
const CONTENT = ["content", "iv", "senderKey", "wraps", "f", "editedAt", "reactions"];
const tombMask = [...CONTENT, "deleted"];

const [A, B, C, D] = [await user(), await user(), await user(), await user()];
const g = "g-" + rid();
check("setup: group created", await commit(A, [groupWrite(g, A, [A, B, C])]) === 200);
const dId = [A.uid, B.uid].sort().join("_");
const direct = (sender, wrapsFor, opts = {}) =>
  send(dId, sender, wrapsFor, { ...opts, chatExtra: { participants: [A.uid, B.uid].sort() }, chatMask: ["participants"] });
check("setup: direct chat created", await commit(A, direct(A, [A, B], { bump: [B], msgExtra: { f: 1 } }).writes) === 200);

// ── New message shape ─────────────────────────────────────────────────────
const noStatus = (sender, wrapsFor, extra = {}) => {
  const s = send(g, sender, wrapsFor, { msgExtra: { f: 1, ...extra } });
  delete s.writes[0].update.fields.status;
  return s;
};
const m1 = noStatus(A, [A, B, C]);
check("v3 message without status, f:1", await commit(A, [...m1.writes.slice(0, 1), upd(`chats/${g}`, { lastMsg: { ...enc(A, [A, B, C]), id: m1.msgId, f: 1 } }, { mask: ["lastMsg"], transforms: [ts("lastTimestamp"), inc(`unread.${q(B.uid)}`), inc(`unread.${q(C.uid)}`)] })]) === 200);
check("f:2 denied", await commit(A, noStatus(A, [A, B, C], { f: 2 }).writes) === 403);
check("status read:true on create denied", await commit(A, send(g, A, [A, B, C], { msgExtra: { status: { read: true } } }).writes) === 403);
check("unread bump pointing at an old message denied", await commit(A, [upd(`chats/${g}`, { lastMsg: { ...enc(A, [A, B, C]), id: m1.msgId } }, { mask: ["lastMsg"], transforms: [inc(`unread.${q(B.uid)}`)] })]) === 403);
check("legacy status.read update now denied", await commit(B, [upd(`chats/${g}/messages/${m1.msgId}`, { status: { read: true } }, { mask: ["status"] })]) === 403);

// ── Receipts ──────────────────────────────────────────────────────────────
const rc = (chat, who) => `chats/${chat}/receipts/${who.uid}`;
check("own receipt (server time)", await commit(B, [upd(rc(dId, B), { u: B.uid }, { transforms: [ts("d"), ts("r")] })]) === 200);
check("receipt for someone else denied", await commit(B, [upd(rc(dId, A), { u: A.uid }, { transforms: [ts("d")] })]) === 403);
check("u mismatch denied", await commit(B, [upd(rc(g, B), { u: A.uid }, { transforms: [ts("d")] })]) === 403);
check("future watermark denied", await commit(B, [updT(rc(g, B), { u: B.uid, d: new Date(Date.now() + 3600e3) })]) === 403);
check("r > d denied", await commit(B, [updT(rc(g, B), { u: B.uid, d: ago(7200e3), r: ago(3600e3) })]) === 403);
check("group member receipt", await commit(B, [updT(rc(g, B), { u: B.uid, d: ago(3600e3), r: ago(7200e3) })]) === 200);
check("watermark moving back denied", await commit(B, [updT(rc(g, B), { u: B.uid, d: ago(9000e3), r: ago(9000e3) })]) === 403);
check("dropping r denied", await commit(B, [updT(rc(g, B), { u: B.uid, d: ago(60e3) })]) === 403);
check("extra field denied", await commit(B, [updT(rc(g, B), { u: B.uid, d: ago(60e3), r: ago(7000e3), x: 1 })]) === 403);
check("receipt with key + keyFrom", await commit(B, [updT(rc(g, B), { u: B.uid, d: ago(60e3), r: ago(7000e3), k: hex(64, "b"), kr: ago(7100e3) })]) === 200);
check("receipt key not hex denied", await commit(B, [updT(rc(g, B), { u: B.uid, d: ago(60e3), r: ago(7000e3), k: "xyz" })]) === 403);
check("receipt key uppercase denied", await commit(B, [updT(rc(g, B), { u: B.uid, d: ago(60e3), r: ago(7000e3), k: hex(64, "B") })]) === 403);
check("keyFrom after r denied", await commit(B, [updT(rc(g, B), { u: B.uid, d: ago(60e3), r: ago(7000e3), k: hex(64, "b"), kr: ago(30e3) })]) === 403);
check("keyFrom not a timestamp denied", await commit(B, [updT(rc(g, B), { u: B.uid, d: ago(60e3), r: ago(7000e3), kr: "x" })]) === 403);
check("delivered-only merge keeps key fields", await commit(B, [upd(rc(g, B), { u: B.uid }, { mask: ["u"], transforms: [ts("d")] })]) === 200);
check("non-member receipt denied", await commit(D, [upd(rc(g, D), { u: D.uid }, { transforms: [ts("d")] })]) === 403);
check("outsider can't read direct receipts", await getS(C, rc(dId, B)) === 403);
check("member reads receipts", await getS(A, rc(g, B)) === 200);
check("collection-group list of own receipts", await runQuery(B, "receipts", "u", B.uid) === 200);
check("collection-group list of others' receipts denied", await runQuery(B, "receipts", "u", A.uid) === 403);

// ── Typing ────────────────────────────────────────────────────────────────
const ty = (chat, who) => `chats/${chat}/typing/${who.uid}`;
check("own typing doc", await commit(B, [upd(ty(g, B), { u: B.uid }, { transforms: [ts("at")] })]) === 200);
check("typing with client time denied", await commit(B, [updT(ty(g, B), { u: B.uid, at: ago(1000) })]) === 403);
check("typing for someone else denied", await commit(B, [upd(ty(g, A), { u: A.uid }, { transforms: [ts("at")] })]) === 403);
check("typing extra field denied", await commit(B, [upd(ty(g, B), { u: B.uid, text: "hi" }, { transforms: [ts("at")] })]) === 403);
check("non-member typing denied", await commit(D, [upd(ty(g, D), { u: D.uid }, { transforms: [ts("at")] })]) === 403);
await commit(A, [upd(ty(g, A), { u: A.uid }, { transforms: [ts("at")] })]);
check("deleting someone else's typing denied", await delS(B, ty(g, A)) === 403);
check("delete own typing", await delS(B, ty(g, B)) === 200);
check("collection-group list of own typing", await runQuery(A, "typing", "u", A.uid) === 200);

// ── Edit ──────────────────────────────────────────────────────────────────
const mpath = (chat, id) => `chats/${chat}/messages/${id}`;
const editW = (chat, id, sender, wrapsFor, extra = {}) =>
  upd(mpath(chat, id), { ...enc(sender, wrapsFor), iv: hex(24, "e"), f: 1, ...extra }, { mask: ["content", "iv", "senderKey", "wraps", "f", "editedAt", ...Object.keys(extra)], transforms: [ts("editedAt")] });
check("sender edits within 15 min", await commit(A, [editW(g, m1.msgId, A, [A, B, C])]) === 200);
check("edit + lastMsg update", await commit(A, [editW(g, m1.msgId, A, [A, B, C]), upd(`chats/${g}`, { lastMsg: { ...enc(A, [A, B, C]), id: m1.msgId, f: 1 } }, { mask: ["lastMsg"] })]) === 200);
check("edit + unread bump denied", await commit(A, [editW(g, m1.msgId, A, [A, B, C]), upd(`chats/${g}`, { lastMsg: { ...enc(A, [A, B, C]), id: m1.msgId, f: 1 } }, { mask: ["lastMsg"], transforms: [inc(`unread.${q(B.uid)}`)] })]) === 403);
check("edit + lastTimestamp bump denied", await commit(A, [editW(g, m1.msgId, A, [A, B, C]), upd(`chats/${g}`, {}, { mask: [], transforms: [ts("lastTimestamp")] })]) === 403);
check("someone else's edit denied", await commit(B, [editW(g, m1.msgId, B, [A, B, C])]) === 403);
check("edit shrinking readers allowed", await commit(A, [editW(g, m1.msgId, A, [A, B])]) === 200);
check("edit adding a reader denied", await commit(A, [editW(g, m1.msgId, A, [A, B, C])]) === 403);
check("edit touching type denied", await commit(A, [editW(g, m1.msgId, A, [A, B], { type: "image" })]) === 403);
const dm = direct(A, [A, B], { msgExtra: { f: 1 } });
await commit(A, dm.writes);
check("direct edit", await commit(A, [editW(dId, dm.msgId, A, [A, B])]) === 200);
check("direct edit dropping the peer denied", await commit(A, [editW(dId, dm.msgId, A, [A])]) === 403);
// Seed old messages directly (rules bypassed) to test the windows.
const seed = async (chat, wrapsFor, age, extra = {}) => {
  const id = rid();
  const st = await commit(OWNER, [updT(mpath(chat, id), { ...msgData(A, wrapsFor), f: 1, timestamp: ago(age), ...extra })]);
  if (st !== 200) console.log("seed failed", st);
  return id;
};
check("edit at 10 min", await commit(A, [editW(g, await seed(g, [A, B, C], 10 * 60e3), A, [A, B, C])]) === 200);
check("edit at 16 min denied", await commit(A, [editW(g, await seed(g, [A, B, C], 16 * 60e3), A, [A, B, C])]) === 403);
const v2id = rid();
await commit(OWNER, [updT(mpath(dId, v2id), { senderId: A.uid, content: hex(64, "b"), iv: hex(24), v: 2, senderKey: hex(64, "c"), recipientKey: hex(64, "d"), type: "text", encrypted: true, status: { read: false }, timestamp: ago(1000) })]);
check("editing a v2 message denied", await commit(A, [editW(dId, v2id, A, [A, B])]) === 403);

// ── Reactions ─────────────────────────────────────────────────────────────
const rx = (chat, id, who, value) => upd(mpath(chat, id), value === undefined ? {} : { reactions: { [who.uid]: value } }, { mask: [`reactions.${q(who.uid)}`] });
const m2 = noStatus(A, [A, B, C]);
await commit(A, m2.writes);
check("reader reacts", await commit(B, [rx(g, m2.msgId, B, react)]) === 200);
check("sender reacts to own", await commit(A, [rx(g, m2.msgId, A, react)]) === 200);
check("reaction in someone else's slot denied", await commit(B, [rx(g, m2.msgId, C, react)]) === 403);
check("non-member reaction denied", await commit(D, [rx(g, m2.msgId, D, react)]) === 403);
check("oversized reaction denied", await commit(B, [rx(g, m2.msgId, B, { n: hex(24), c: hex(98) })]) === 403);
check("reaction with extra key denied", await commit(B, [rx(g, m2.msgId, B, { ...react, x: "1" })]) === 403);
check("reaction on v2 message denied", await commit(B, [rx(dId, v2id, B, react)]) === 403);
const notReader = await seed(g, [A, B], 1000);
check("reaction by member without a wrap denied", await commit(C, [rx(g, notReader, C, react)]) === 403);
check("remove own reaction", await commit(B, [rx(g, m2.msgId, B)]) === 200);
check("removing another's reaction denied", await commit(B, [rx(g, m2.msgId, A)]) === 403);
check("reaction + content change denied", await commit(B, [upd(mpath(g, m2.msgId), { reactions: { [B.uid]: react }, content: hex(96, "f") }, { mask: [`reactions.${q(B.uid)}`, "content"] })]) === 403);

// ── Delete for everyone ───────────────────────────────────────────────────
const tomb = (chat, id) => upd(mpath(chat, id), { deleted: true }, { mask: tombMask });
check("someone else's delete-for-everyone denied", await commit(B, [tomb(g, m2.msgId)]) === 403);
check("tombstone keeping content denied", await commit(A, [upd(mpath(g, m2.msgId), { deleted: true }, { mask: ["deleted"] })]) === 403);
check("delete at 47 h", await commit(A, [tomb(g, await seed(g, [A, B, C], 47 * 3600e3))]) === 200);
check("delete at 49 h denied", await commit(A, [tomb(g, await seed(g, [A, B, C], 49 * 3600e3))]) === 403);
// Tombstone preview (m3 is the latest message).
const m3 = noStatus(A, [A, B, C]);
await commit(A, m3.writes);
const tombLast = (id, extra = {}, transforms = []) => upd(`chats/${g}`, { lastMsg: { senderId: A.uid, id, deleted: true }, ...extra }, { mask: ["lastMsg", ...Object.keys(extra)], transforms });
check("tomb preview pointing at a live message denied", await commit(A, [tombLast(m3.msgId)]) === 403);
check("tomb preview + unread bump denied", await commit(A, [tomb(g, m3.msgId), tombLast(m3.msgId, {}, [inc(`unread.${q(B.uid)}`)])]) === 403);
check("tomb preview + lastTimestamp denied", await commit(A, [tomb(g, m3.msgId), tombLast(m3.msgId, {}, [ts("lastTimestamp")])]) === 403);
check("tomb preview for a different message denied", await commit(A, [tomb(g, m2.msgId), tombLast(m2.msgId)]) === 403);
check("delete + tomb preview (group)", await commit(A, [tomb(g, m3.msgId), tombLast(m3.msgId)]) === 200);
check("tombstone can't be edited back", await commit(A, [editW(g, m3.msgId, A, [A, B, C])]) === 403);
check("tombstone can't be re-deleted", await commit(A, [tomb(g, m3.msgId)]) === 403);
check("reaction on tombstone denied", await commit(B, [rx(g, m3.msgId, B, react)]) === 403);
const dm2 = direct(A, [A, B], { msgExtra: { f: 1 } });
await commit(A, dm2.writes);
check("delete + tomb preview (direct)", await commit(A, [tomb(dId, dm2.msgId), upd(`chats/${dId}`, { lastMsg: { senderId: A.uid, id: dm2.msgId, deleted: true } }, { mask: ["lastMsg"] })]) === 200);
check("hard delete own message still allowed", await delS(A, mpath(g, m2.msgId)) === 200);

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
