// Empty-group cleanup (functions/group_cleanup.js) against the local emulators.
// Run: firebase emulators:start --only auth,firestore,functions --project krushchat-47a67
//      node tool/emulator/functions/group_cleanup_test.mjs   (exit code 1 on any failure)
// Emulator only: talks to 127.0.0.1 and creates throwaway @example.test users.
// Never point it at production.
import { createRequire } from "node:module";

const P = "krushchat-47a67";
const HOST = "127.0.0.1";
process.env.FIRESTORE_EMULATOR_HOST = `${HOST}:8080`;
process.env.GCLOUD_PROJECT = P;
const AUTH = `http://${HOST}:9099/identitytoolkit.googleapis.com/v1`;
const DB = `projects/${P}/databases/(default)/documents`;
const FS = `http://${HOST}:8080/v1/${DB}`;

// firebase-admin and the module under test come from functions/.
const require = createRequire(new URL("../../../functions/package.json", import.meta.url));
const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");
const { _test } = require("./group_cleanup.js");
initializeApp({ projectId: P });
const db = getFirestore();

let pass = 0, fail = 0;
const check = (n, ok, x = "") => { ok ? pass++ : fail++; console.log(`${ok ? "PASS" : "FAIL"}  ${n}${x ? "  — " + x : ""}`); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const post = async (url, body, token) => {
  const r = await fetch(url, { method: "POST", headers: { "content-type": "application/json", ...(token ? { authorization: `Bearer ${token}` } : {}) }, body: JSON.stringify(body) });
  return { status: r.status, json: await r.json().catch(() => ({})) };
};
async function user() {
  const email = `gc-${Date.now()}-${Math.random().toString(36).slice(2)}@example.test`;
  const su = await post(`${AUTH}/accounts:signUp?key=fake`, { email, password: "TestOnly-pass-123", returnSecureToken: true });
  await post(`${AUTH}/accounts:update?key=fake`, { localId: su.json.localId, emailVerified: true }, "owner");
  const si = await post(`${AUTH}/accounts:signInWithPassword?key=fake`, { email, password: "TestOnly-pass-123", returnSecureToken: true });
  return { uid: si.json.localId, token: si.json.idToken };
}
const rid = (n = 20) => Array.from({ length: n }, () => "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"[Math.floor(Math.random() * 62)]).join("");

// The user's own leave, as GroupService.leave writes it (rules-checked).
async function leave(u, gid, rest, admin) {
  const fields = { participants: { arrayValue: { values: rest.map((x) => ({ stringValue: x.uid })) } } };
  const mask = ["participants"];
  if (admin) { fields.admin = { stringValue: admin }; mask.push("admin"); }
  const r = await post(`${FS}:commit`, { writes: [{ update: { name: `${DB}/chats/${gid}`, fields }, updateMask: { fieldPaths: mask } }] }, u.token);
  return r.status;
}

const SUBS = ["messages", "receipts", "typing", "ledger", "ledgerKeys", "expenses"];
// Seeds a group with docs in every subcollection (admin SDK, bypasses rules).
async function seedGroup(gid, members, admin) {
  const ref = db.collection("chats").doc(gid);
  await ref.set({ type: "group", participants: members.map((m) => m.uid), admin, createdAt: new Date(), lastTimestamp: new Date() });
  const b = db.batch();
  for (let i = 0; i < 3; i++) b.set(ref.collection("messages").doc(rid()), { v: 3, senderId: "x", content: "ab".repeat(48) });
  b.set(ref.collection("receipts").doc("x"), { u: "x", d: new Date(), r: new Date() });
  b.set(ref.collection("typing").doc("x"), { u: "x", at: new Date() });
  b.set(ref.collection("ledger").doc("state"), { cur: "INR", epoch: 1 });
  b.set(ref.collection("ledgerKeys").doc("1"), { c: "ab".repeat(32), w: {} });
  for (let i = 0; i < 2; i++) b.set(ref.collection("expenses").doc(rid()), { by: "x", e: 1, iv: "ab".repeat(12), ct: "cd".repeat(20) });
  await b.commit();
  return ref;
}
async function counts(ref) {
  const out = { doc: (await ref.get()).exists };
  for (const s of SUBS) out[s] = (await ref.collection(s).get()).size;
  return out;
}
const allGone = (c) => !c.doc && SUBS.every((s) => c[s] === 0);
async function waitFor(fn, ms = 20000) {
  const end = Date.now() + ms;
  for (;;) {
    const v = await fn();
    if (v.ok || Date.now() > end) return v;
    await sleep(500);
  }
}

// ── Pure check ──────────────────────────────────────────────────────────────
const G = "g-" + rid();
const { becameEmpty, deleteIfEmpty, deleteEmptyGroups } = _test;
check("becameEmpty: [a] → [] in a group", becameEmpty(G, { participants: ["a"] }, { participants: [] }));
check("becameEmpty: [a,b] → [a] is not", !becameEmpty(G, { participants: ["a", "b"] }, { participants: ["a"] }));
check("becameEmpty: [] → [] is not (already empty)", !becameEmpty(G, { participants: [] }, { participants: [] }));
check("becameEmpty: direct chat id never", !becameEmpty("a_b", { participants: ["a"] }, { participants: [] }));
check("becameEmpty: lookalike id never", !becameEmpty("g-short", { participants: ["a"] }, { participants: [] }));
check("becameEmpty: missing before/after", !becameEmpty(G, undefined, { participants: [] }) && !becameEmpty(G, { participants: ["a"] }, undefined));
check("becameEmpty: participants field removed is not", !becameEmpty(G, { participants: ["a"] }, {}));

// ── Trigger, through the real leave path ────────────────────────────────────
const [A, B] = [await user(), await user()];
const g1 = "g-" + rid();
const r1 = await seedGroup(g1, [A, B], A.uid);
const seeded = await counts(r1);
check("seeded group has a doc in every subcollection", seeded.doc && SUBS.every((s) => seeded[s] > 0), JSON.stringify(seeded));

check("B leaves (rules allow)", (await leave(B, g1, [A])) === 200);
await sleep(4000);
const after1 = await counts(r1);
check("one member left: group and data kept", after1.doc && after1.messages === 3 && after1.expenses === 2, JSON.stringify(after1));

check("A, the last member and admin, leaves (rules allow)", (await leave(A, g1, [], A.uid)) === 200);
const gone = await waitFor(async () => { const c = await counts(r1); return { ok: allGone(c), c }; });
check("last member left: group doc deleted", !gone.c.doc, JSON.stringify(gone.c));
for (const s of SUBS) check(`last member left: ${s} deleted`, gone.c[s] === 0, `${gone.c[s]} left`);

// A direct chat can't lose members in the app; the trigger must never touch one.
const direct = db.collection("chats").doc(`${A.uid}_${B.uid}`);
await direct.set({ participants: [A.uid, B.uid] });
await direct.collection("messages").doc("m1").set({ v: 3 });
await direct.update({ participants: [] }); // admin write, impossible from the app
await sleep(4000);
check("direct chat with no participants is never deleted", (await direct.get()).exists && (await direct.collection("messages").get()).size === 1);

// ── deleteIfEmpty guards ────────────────────────────────────────────────────
const live = "g-" + rid();
const rLive = await seedGroup(live, [A], A.uid);
check("deleteIfEmpty: live group refused", (await deleteIfEmpty(db, live)) === false && (await rLive.get()).exists);
check("deleteIfEmpty: missing group is a no-op", (await deleteIfEmpty(db, "g-" + rid())) === false);
check("deleteIfEmpty: direct id refused", (await deleteIfEmpty(db, direct.id)) === false && (await direct.get()).exists);

// ── Daily sweep ─────────────────────────────────────────────────────────────
// Groups created already empty never fire the update trigger: the sweep's job.
const orphans = [];
for (let i = 0; i < 5; i++) orphans.push(await seedGroup("g-" + rid(), [], "gone"));
const n = await deleteEmptyGroups(db, { pageSize: 2 });
check("sweep deletes every empty group (5, over 3 pages)", n === 5, `deleted ${n}`);
let orphansGone = true;
for (const r of orphans) orphansGone &&= allGone(await counts(r));
check("sweep removes their subcollections too", orphansGone);
check("sweep keeps a live group", (await rLive.get()).exists && (await rLive.collection("messages").get()).size === 3);
check("sweep keeps a non-group doc with no participants", (await direct.get()).exists);
check("sweep again finds nothing", (await deleteEmptyGroups(db, { pageSize: 2 })) === 0);

// Tidy up what the test left.
await db.recursiveDelete(direct);
await db.recursiveDelete(rLive);

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
