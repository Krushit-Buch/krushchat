/**
 * Empty-group cleanup. See docs/architecture.md → Groups.
 *
 * A group whose last member leaves (or deletes their account) keeps
 * `participants: []`. Rules then let nobody read or write it, so it is dead
 * data: the chat doc plus every subcollection (messages, receipts, typing,
 * ledger, ledgerKeys, expenses). It is all ciphertext, but we shouldn't keep
 * data nobody can use.
 *
 *   onGroupEmptied     Firestore trigger: participants went from some to none
 *                      → delete the group and all its subcollections.
 *   sweepEmptyGroups   daily catch-up for groups the trigger missed (failed
 *                      run, or emptied before this function was deployed).
 *
 * Only ids that look like group ids (`g-` + 20 alphanumerics) are touched;
 * direct chats always have two participants and are never deleted here.
 * Logs carry the chat id and counts only, never content.
 */

const { getFirestore, FieldPath } = require("firebase-admin/firestore");
const { onDocumentUpdated } = require("firebase-functions/v2/firestore");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const logger = require("firebase-functions/logger");

const REGION = "asia-south1";
const GROUP_ID = /^g-[A-Za-z0-9]{20}$/;
const SWEEP_PAGE = 100;

/** True when this update took a group from some members to none. */
function becameEmpty(chatId, before, after) {
  if (!GROUP_ID.test(chatId) || !before || !after) return false;
  const was = before.participants;
  const now = after.participants;
  return Array.isArray(was) && was.length > 0 &&
    Array.isArray(now) && now.length === 0;
}

/**
 * Deletes the group and all its subcollections if it is still an empty
 * group. Re-reads first, so a stale or replayed event can never delete a
 * live group. Returns true if it deleted something.
 */
async function deleteIfEmpty(db, chatId) {
  if (!GROUP_ID.test(chatId)) return false;
  const ref = db.collection("chats").doc(chatId);
  const snap = await ref.get();
  if (!snap.exists) return false;
  const members = snap.get("participants");
  if (!Array.isArray(members) || members.length !== 0) return false;
  await db.recursiveDelete(ref);
  return true;
}

/** Deletes every empty group, a page at a time. Returns how many. */
async function deleteEmptyGroups(db, { pageSize = SWEEP_PAGE } = {}) {
  let deleted = 0;
  let last = null;
  for (;;) {
    let q = db.collection("chats")
        .where("participants", "==", [])
        .orderBy(FieldPath.documentId())
        .limit(pageSize);
    if (last) q = q.startAfter(last);
    const page = await q.get();
    for (const doc of page.docs) {
      if (await deleteIfEmpty(db, doc.id)) deleted++;
    }
    if (page.size < pageSize) break;
    last = page.docs[page.size - 1].id;
  }
  return deleted;
}

const onGroupEmptied = onDocumentUpdated(
    {
      document: "chats/{chatId}",
      region: REGION,
      timeoutSeconds: 540,
      memory: "512MiB",
    },
    async (event) => {
      const chatId = event.params.chatId;
      const before = event.data?.before?.data();
      const after = event.data?.after?.data();
      if (!becameEmpty(chatId, before, after)) return;
      if (await deleteIfEmpty(getFirestore(), chatId)) {
        logger.info("Deleted empty group", { chatId });
      }
    },
);

const sweepEmptyGroups = onSchedule(
    {
      schedule: "every day 04:00",
      timeZone: "Asia/Kolkata",
      region: REGION,
      timeoutSeconds: 540,
      memory: "512MiB",
    },
    async () => {
      const deleted = await deleteEmptyGroups(getFirestore());
      if (deleted) logger.info("Swept empty groups", { deleted });
    },
);

module.exports = {
  onGroupEmptied,
  sweepEmptyGroups,
  // Not deployed (index.js exports only the two functions above). Used by
  // tool/emulator/functions/group_cleanup_test.mjs.
  _test: { becameEmpty, deleteIfEmpty, deleteEmptyGroups },
};
