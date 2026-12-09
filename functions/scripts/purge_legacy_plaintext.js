#!/usr/bin/env node
/**
 * One-off admin cleanup: remove legacy plaintext chat data written by
 * pre-E2EE builds. See docs/security.md (2026-12-09 open item).
 *
 * Targets
 *   1. chats/{chatId}/messages/{id} with `encrypted == false`  → doc deleted.
 *   2. chats/{chatId} plaintext previews → field deleted:
 *        - `lastMessage`            (legacy plaintext preview string)
 *        - `lastMsg` when `lastMsg.encrypted == false`
 *      v1 ciphertext previews (`lastMessageCipher`/`lastMessageIv`) are kept.
 *
 * Privacy: queries use `select()` so message content is never downloaded,
 * and nothing but chat ids and counts is printed.
 *
 * Dry run by default. Writes need BOTH `--apply` and `--confirm <projectId>`.
 *
 * Usage (from functions/):
 *   # emulator
 *   FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 \
 *     node scripts/purge_legacy_plaintext.js --project krushchat-47a67
 *   # production dry run (needs Application Default Credentials)
 *   node scripts/purge_legacy_plaintext.js --project krushchat-47a67
 *   # production delete
 *   node scripts/purge_legacy_plaintext.js --project krushchat-47a67 \
 *     --apply --confirm krushchat-47a67
 *
 * Options
 *   --project <id>    required. Firebase project id.
 *   --apply           perform deletes (default: dry run).
 *   --confirm <id>    must equal --project when --apply is set.
 *   --scan <mode>     auto (default) | group | per-chat.
 *                     `group` = one collection-group query; needs a
 *                     COLLECTION_GROUP index on messages.encrypted in
 *                     production. `auto` falls back to `per-chat` (one
 *                     collection-scope query per chat, auto-indexed) when
 *                     that index is missing.
 *   --deep            also scan every message and report (never delete)
 *                     docs whose `encrypted` field is missing or not boolean.
 *
 * Exit codes: 0 ok, 1 error / leftovers after apply, 2 usage error.
 */

"use strict";

const {initializeApp} = require("firebase-admin/app");
const {getFirestore, FieldValue} = require("firebase-admin/firestore");

const FAILED_PRECONDITION = 9;

function usage(msg) {
  if (msg) console.error(`Error: ${msg}`);
  console.error(
      "Usage: node scripts/purge_legacy_plaintext.js --project <id> " +
      "[--apply --confirm <id>] [--scan auto|group|per-chat] [--deep]");
  process.exit(2);
}

function parseArgs(argv) {
  const opts = {apply: false, deep: false, scan: "auto"};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => {
      const v = argv[++i];
      if (v === undefined || v.startsWith("--")) usage(`${a} needs a value`);
      return v;
    };
    switch (a) {
      case "--project": opts.project = next(); break;
      case "--confirm": opts.confirm = next(); break;
      case "--scan": opts.scan = next(); break;
      case "--apply": opts.apply = true; break;
      case "--deep": opts.deep = true; break;
      case "-h": case "--help": usage(); break;
      default: usage(`unknown argument ${a}`);
    }
  }
  if (!opts.project) usage("--project is required");
  if (!["auto", "group", "per-chat"].includes(opts.scan)) {
    usage("--scan must be auto, group or per-chat");
  }
  if (opts.apply && opts.confirm !== opts.project) {
    usage("--apply requires --confirm <projectId> matching --project");
  }
  return opts;
}

/** chats/{chatId}/messages/{id} → chatId, anything else → null. */
function chatIdOf(ref) {
  const s = ref.path.split("/");
  return s.length === 4 && s[0] === "chats" && s[2] === "messages" ?
    s[1] : null;
}

async function findByGroup(db) {
  const snap = await db.collectionGroup("messages")
      .where("encrypted", "==", false)
      .select("status.read")
      .get();
  return snap.docs.filter((d) => chatIdOf(d.ref) !== null);
}

async function findPerChat(db) {
  // listDocuments() also returns chat ids that only exist as a parent path
  // (messages without a chat doc).
  const chats = await db.collection("chats").listDocuments();
  const out = [];
  for (const chat of chats) {
    const snap = await chat.collection("messages")
        .where("encrypted", "==", false)
        .select("status.read")
        .get();
    out.push(...snap.docs);
  }
  return out;
}

async function findMessages(db, scan) {
  if (scan === "per-chat") return {docs: await findPerChat(db), used: scan};
  try {
    return {docs: await findByGroup(db), used: "group"};
  } catch (e) {
    if (scan === "auto" && e.code === FAILED_PRECONDITION) {
      console.log("Note: collection-group index on messages.encrypted is " +
          "missing; falling back to per-chat queries.");
      return {docs: await findPerChat(db), used: "per-chat"};
    }
    throw e;
  }
}

/** Chat docs holding a plaintext preview. Map chatId → Set(field). */
async function findPreviews(db) {
  const found = new Map();
  const add = (snap, field) => {
    for (const d of snap.docs) {
      if (!found.has(d.id)) found.set(d.id, new Set());
      found.get(d.id).add(field);
    }
  };
  const chats = db.collection("chats");
  // `!= null` matches docs where the field exists and is non-null.
  add(await chats.where("lastMessage", "!=", null).select().get(),
      "lastMessage");
  add(await chats.where("lastMsg.encrypted", "==", false).select().get(),
      "lastMsg");
  return found;
}

/** --deep: messages whose `encrypted` flag is missing or not boolean. */
async function findUnflagged(db) {
  const chats = await db.collection("chats").listDocuments();
  const perChat = new Map();
  for (const chat of chats) {
    const snap = await chat.collection("messages").select("encrypted").get();
    const n = snap.docs.filter(
        (d) => typeof d.get("encrypted") !== "boolean").length;
    if (n > 0) perChat.set(chat.id, n);
  }
  return perChat;
}

function groupByChat(docs) {
  const perChat = new Map();
  for (const d of docs) {
    const id = chatIdOf(d.ref);
    const e = perChat.get(id) || {messages: 0, unread: 0};
    e.messages++;
    if (d.get("status.read") === false) e.unread++;
    perChat.set(id, e);
  }
  return new Map([...perChat].sort((a, b) => a[0].localeCompare(b[0])));
}

// gRPC codes that will not succeed on retry.
const PERMANENT = new Set([3, 5, 7]); // INVALID_ARGUMENT, NOT_FOUND, DENIED

async function applyDeletes(db, msgDocs, previews) {
  let failed = 0;

  const writer = db.bulkWriter();
  writer.onWriteError((err) => {
    if (!PERMANENT.has(err.code) && err.failedAttempts < 5) return true;
    failed++;
    console.error(`  write failed: ${err.documentRef.path} (code ${err.code})`);
    return false;
  });
  // Rejections are counted in onWriteError; swallow them here so one bad
  // write doesn't crash the run and abandon the rest of the queue.
  for (const d of msgDocs) writer.delete(d.ref).catch(() => {});
  await writer.close();

  // Previews: re-check inside a transaction so a v2 `lastMsg` written by a
  // client after the scan is never removed. Field values stay in memory.
  for (const chatId of previews.keys()) {
    const ref = db.collection("chats").doc(chatId);
    try {
      await db.runTransaction(async (tx) => {
        const snap = await tx.get(ref);
        if (!snap.exists) return;
        const update = {};
        if (snap.get("lastMessage") != null) {
          update.lastMessage = FieldValue.delete();
        }
        if (snap.get("lastMsg.encrypted") === false) {
          update.lastMsg = FieldValue.delete();
        }
        if (Object.keys(update).length) tx.update(ref, update);
      });
    } catch (e) {
      failed++;
      console.error(`  write failed: ${ref.path} (code ${e.code})`);
    }
  }
  return failed;
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  const emulator = process.env.FIRESTORE_EMULATOR_HOST;

  initializeApp({projectId: opts.project});
  const db = getFirestore();

  console.log("KrushChat legacy plaintext cleanup");
  console.log(`Target:  ${emulator ?
    `EMULATOR ${emulator}` : "PRODUCTION"} (project ${opts.project})`);
  console.log(`Mode:    ${opts.apply ? "APPLY (deletes)" : "DRY RUN (no writes)"}`);

  const {docs, used} = await findMessages(db, opts.scan);
  console.log(`Scan:    ${used === "group" ? "collection group" : "per chat"}`);
  const perChat = groupByChat(docs);
  const previews = await findPreviews(db);

  console.log("\nPlaintext messages (encrypted == false):");
  if (perChat.size === 0) console.log("  none");
  for (const [id, e] of perChat) {
    console.log(`  chat ${id}  messages: ${e.messages}  unread: ${e.unread}`);
  }
  console.log(`  total: ${docs.length} messages in ${perChat.size} chats`);

  console.log("\nPlaintext previews on chat docs:");
  if (previews.size === 0) console.log("  none");
  for (const [id, fields] of [...previews].sort()) {
    console.log(`  chat ${id}  fields: ${[...fields].sort().join(", ")}`);
  }
  console.log(`  total: ${previews.size} chat docs`);

  if (opts.deep) {
    const unflagged = await findUnflagged(db);
    let n = 0;
    console.log("\nMessages with missing/non-boolean `encrypted` " +
        "(report only, not deleted):");
    if (unflagged.size === 0) console.log("  none");
    for (const [id, c] of unflagged) {
      console.log(`  chat ${id}  messages: ${c}`);
      n += c;
    }
    console.log(`  total: ${n}`);
  }

  if (!opts.apply) {
    console.log("\nDry run only. Nothing was changed.");
    if (docs.length || previews.size) {
      console.log(`To delete: add --apply --confirm ${opts.project}`);
    }
    return 0;
  }

  if (docs.length === 0 && previews.size === 0) {
    console.log("\nNothing to delete.");
    return 0;
  }

  console.log(`\nDeleting ${docs.length} messages and ` +
      `${previews.size} chat preview(s)...`);
  const failed = await applyDeletes(db, docs, previews);

  // Verify with a fresh scan.
  const after = await findMessages(db, used);
  const afterPreviews = await findPreviews(db);
  console.log(`Write failures: ${failed}`);
  console.log(`Remaining: ${after.docs.length} messages, ` +
      `${afterPreviews.size} chat previews`);
  return failed === 0 && after.docs.length === 0 &&
    afterPreviews.size === 0 ? 0 : 1;
}

main().then((code) => process.exit(code)).catch((e) => {
  // Error messages from the SDK never include document data.
  console.error(`Failed: ${e.code !== undefined ? `code ${e.code}: ` : ""}` +
      `${e.message}`);
  process.exit(1);
});
