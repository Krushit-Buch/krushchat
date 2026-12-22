// Firestore rules test: chat v3 + groups (step 3) against the local emulators.
// Run: firebase emulators:start --only auth,firestore --project krushchat-47a67
//      node tool/emulator/rules/rules_groups.mjs   (exit code 1 on any failure)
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

const [A, B, C, D] = [await user(), await user(), await user(), await user()];
const U = await user(false);
const g = "g-" + rid();

// ── Create ────────────────────────────────────────────────────────────────
check("unverified can't create a group", await commit(U, [groupWrite("g-" + rid(), U, [U, A])]) === 403);
check("admin must be the creator", await commit(A, [groupWrite("g-" + rid(), B, [A, B])]) === 403);
check("meta must wrap for every member", await commit(A, [groupWrite("g-" + rid(), A, [A, B], { metaFor: [A] })]) === 403);
check("duplicate members denied", await commit(A, [groupWrite("g-" + rid(), A, [A, B, B])]) === 403);
check("single-member group denied", await commit(A, [groupWrite("g-" + rid(), A, [A])]) === 403);
const many = Array.from({ length: 33 }, (_, i) => ({ uid: i === 0 ? A.uid : "u" + rid(10) }));
check("33 members denied", await commit(A, [groupWrite("g-" + rid(), A, many)]) === 403);
check("creating with lastMsg denied", await commit(A, [groupWrite("g-" + rid(), A, [A, B], { extra: { lastMsg: enc(A, [A, B]) } })]) === 403);
check("bad group id format denied", await commit(A, [groupWrite("g-short", A, [A, B])]) === 403);
check("creator not a member denied", await commit(A, [groupWrite("g-" + rid(), A, [B, C])]) === 403);
check("valid group create", await commit(A, [groupWrite(g, A, [A, B])]) === 200);

// ── Read access ───────────────────────────────────────────────────────────
check("member reads the group", await getS(B, `chats/${g}`) === 200);
check("outsider can't read the group", await getS(D, `chats/${g}`) === 403);
check("outsider can't list messages", await listS(D, `chats/${g}/messages`) === 403);
check("member lists messages", await listS(B, `chats/${g}/messages`) === 200);

// ── Send ──────────────────────────────────────────────────────────────────
const s1 = send(g, B, [A, B], { bump: [A] });
check("member sends (message + preview + unread bump)", await commit(B, s1.writes) === 200);
check("outsider can't send", await commit(D, send(g, D, [D]).writes) === 403);
check("wrap for a non-member denied", await commit(B, send(g, B, [A, B, D]).writes) === 403);
check("message without own wrap denied", await commit(B, send(g, B, [A]).writes) === 403);
check("v2 message in a group denied", await commit(B, [upd(`chats/${g}/messages/${rid()}`, { senderId: B.uid, content: hex(64, "b"), iv: hex(24), v: 2, senderKey: hex(64, "c"), recipientKey: hex(64, "d"), type: "text", encrypted: true, status: { read: false } }, { transforms: [ts("timestamp")] })]) === 403);
check("plaintext flag denied", await commit(B, send(g, B, [A, B], { msgExtra: { encrypted: false } }).writes) === 403);
check("preview naming a missing message denied", await commit(B, send(g, B, [A, B], { noMsg: true, lastId: rid() }).writes) === 403);
check("preview by another sender id denied", await commit(B, [upd(`chats/${g}`, { lastMsg: { ...enc(A, [A, B]), id: s1.msgId } }, { mask: ["lastMsg"] })]) === 403);
check("bump unread without a message denied", await commit(B, [upd(`chats/${g}`, {}, { mask: [], transforms: [inc("unread.`" + A.uid + "`")] })]) === 403);
check("bump lastTimestamp without a message denied", await commit(B, [upd(`chats/${g}`, {}, { mask: [], transforms: [ts("lastTimestamp")] })]) === 403);
check("unread for a non-member denied", await commit(B, send(g, B, [A, B], { bump: [D] }).writes) === 403);
check("reset own unread", await commit(A, [upd(`chats/${g}`, { unread: { [A.uid]: 0 } }, { mask: ["unread.`" + A.uid + "`"] })]) === 200);
check("set own unread to 5 denied", await commit(A, [upd(`chats/${g}`, { unread: { [A.uid]: 5 } }, { mask: ["unread.`" + A.uid + "`"] })]) === 403);
check("clear chat for me", await commit(B, [upd(`chats/${g}`, {}, { mask: [], transforms: [ts("clearedAt.`" + B.uid + "`")] })]) === 200);
check("clear chat for someone else denied", await commit(B, [upd(`chats/${g}`, {}, { mask: [], transforms: [ts("clearedAt.`" + A.uid + "`")] })]) === 403);
check("delete own group message", await delS(B, `chats/${g}/messages/${s1.msgId}`) === 200);
const s2 = send(g, B, [A, B], { bump: [A] });
await commit(B, s2.writes);
check("delete someone else's message denied", await delS(A, `chats/${g}/messages/${s2.msgId}`) === 403);
check("group doc delete denied", await delS(A, `chats/${g}`) === 403);
check("change type denied", await commit(A, [upd(`chats/${g}`, { type: "direct" }, { mask: ["type"] })]) === 403);

// ── Admin ─────────────────────────────────────────────────────────────────
check("non-admin rename denied", await commit(B, [upd(`chats/${g}`, { meta: enc(B, [A, B]) }, { mask: ["meta"] })]) === 403);
check("admin rename", await commit(A, [upd(`chats/${g}`, { meta: enc(A, [A, B]) }, { mask: ["meta"] })]) === 200);
check("rename with meta missing a member denied", await commit(A, [upd(`chats/${g}`, { meta: enc(A, [A]) }, { mask: ["meta"] })]) === 403);
check("add member without new meta denied", await commit(A, setMembers(g, [A, B, C])) === 403);
check("add member with meta not covering them denied", await commit(A, setMembers(g, [A, B, C], { meta: enc(A, [A, B]) })) === 403);
check("non-admin adds member denied", await commit(B, setMembers(g, [A, B, D], { meta: enc(B, [A, B, D]) })) === 403);
check("admin adds member", await commit(A, setMembers(g, [A, B, C], { meta: enc(A, [A, B, C]) })) === 200);
check("new member reads the group", await getS(C, `chats/${g}`) === 200);
check("admin edit can't also change lastMsg", await commit(A, [upd(`chats/${g}`, { participants: [A.uid, B.uid, C.uid], lastMsg: { ...enc(A, [A, B, C]), id: s2.msgId } }, { mask: ["participants", "lastMsg"] })]) === 403);
// Admin hand-over (make another member admin).
const setAdmin = (gid, who, extra = {}, mask = []) => [upd(`chats/${gid}`, { admin: who.uid, ...extra }, { mask: ["admin", ...mask] })];
check("non-admin can't make themself admin", await commit(B, setAdmin(g, B)) === 403);
check("non-admin can't make another member admin", await commit(B, setAdmin(g, C)) === 403);
check("admin can't hand admin to a non-member", await commit(A, setAdmin(g, D)) === 403);
check("admin hand-over can't also change members", await commit(A, setAdmin(g, B, { participants: [A.uid, B.uid] }, ["participants"])) === 403);
check("admin hand-over can't also rename", await commit(A, setAdmin(g, B, { meta: enc(A, [A, B, C]) }, ["meta"])) === 403);
check("admin hands admin to B", await commit(A, setAdmin(g, B)) === 200);
check("ex-admin can't take it back", await commit(A, setAdmin(g, A)) === 403);
check("ex-admin can't rename", await commit(A, [upd(`chats/${g}`, { meta: enc(A, [A, B, C]) }, { mask: ["meta"] })]) === 403);
check("ex-admin can't remove members", await commit(A, setMembers(g, [A, B])) === 403);
check("ex-admin is still a member", await getS(A, `chats/${g}`) === 200);
check("new admin hands it back to A", await commit(B, setAdmin(g, A)) === 200);
check("non-admin removes member denied", await commit(B, setMembers(g, [A, B])) === 403);
check("admin removes member", await commit(A, setMembers(g, [A, B])) === 200);
check("removed member can't read the group", await getS(C, `chats/${g}`) === 403);
check("removed member can't read messages", await listS(C, `chats/${g}/messages`) === 403);
check("removed member can't send", await commit(C, send(g, C, [C]).writes) === 403);
check("admin can't remove themself via edit", await commit(A, setMembers(g, [B])) === 403);

// ── Leave ─────────────────────────────────────────────────────────────────
await commit(A, setMembers(g, [A, B, C], { meta: enc(A, [A, B, C]) }));
check("member leaves", await commit(C, setMembers(g, [A, B])) === 200);
await commit(A, setMembers(g, [A, B, C], { meta: enc(A, [A, B, C]) }));
check("leaving can't remove others too", await commit(C, setMembers(g, [A])) === 403);
check("non-admin leaving can't take admin", await commit(C, setMembers(g, [A, B], { admin: C })) === 403);
check("admin leaving must hand over to a member", await commit(A, setMembers(g, [B, C], { admin: D })) === 403);
check("admin leaving can't keep admin", await commit(A, setMembers(g, [B, C])) === 403);
check("admin leaves, B becomes admin", await commit(A, setMembers(g, [B, C], { admin: B })) === 200);
check("new admin renames", await commit(B, [upd(`chats/${g}`, { meta: enc(B, [B, C]) }, { mask: ["meta"] })]) === 200);
check("ex-admin can't rename", await commit(A, [upd(`chats/${g}`, { meta: enc(A, [B, C]) }, { mask: ["meta"] })]) === 403);

// Unverified member: added by admin, can't send, can leave.
const g2 = "g-" + rid();
await commit(A, [groupWrite(g2, A, [A, U])]);
check("unverified member can't send", await commit(U, send(g2, U, [A, U]).writes) === 403);
check("unverified member leaves", await commit(U, setMembers(g2, [A])) === 200);
check("last member (admin) leaves, group empty", await commit(A, setMembers(g2, [])) === 200);

// Preview removal by its sender (account deletion), and not by others.
const g3 = "g-" + rid();
await commit(A, [groupWrite(g3, A, [A, B])]);
await commit(B, send(g3, B, [A, B], { bump: [A] }).writes);
check("someone else's preview removal denied", await commit(A, [upd(`chats/${g3}`, {}, { mask: ["lastMsg"] })]) === 403);
check("own preview removal", await commit(B, [upd(`chats/${g3}`, {}, { mask: ["lastMsg"] })]) === 200);

// ── Direct chats on v3 ────────────────────────────────────────────────────
const dId = [A.uid, B.uid].sort().join("_");
const direct = (sender, wrapsFor, opts = {}) =>
  send(dId, sender, wrapsFor, { ...opts, chatExtra: { participants: [A.uid, B.uid].sort() }, chatMask: ["participants"] });
check("direct v3 message creates the chat", await commit(A, direct(A, [A, B], { bump: [B] }).writes) === 200);
check("direct v3 missing the peer's wrap denied", await commit(A, direct(A, [A]).writes) === 403);
check("direct v3 wrap for a third person denied", await commit(A, direct(A, [A, B, C]).writes) === 403);
check("direct v2 still accepted", await commit(A, [
  upd(`chats/${dId}/messages/${rid()}`, { senderId: A.uid, content: hex(64, "b"), iv: hex(24), v: 2, senderKey: hex(64, "c"), recipientKey: hex(64, "d"), type: "text", encrypted: true, status: { read: false } }, { transforms: [ts("timestamp")] }),
]) === 200);
check("outsider can't read the direct chat", await getS(C, `chats/${dId}`) === 403);
const d1 = direct(B, [A, B], { bump: [A] });
await commit(B, d1.writes);
check("direct status.read update denied (step 4)", await commit(A, [upd(`chats/${dId}/messages/${d1.msgId}`, { status: { read: true } }, { mask: ["status"] })]) === 403);
check("group read receipt denied (step 4)", await commit(A, [upd(`chats/${g}/messages/${s2.msgId}`, { status: { read: true } }, { mask: ["status"] })]) === 403);

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
