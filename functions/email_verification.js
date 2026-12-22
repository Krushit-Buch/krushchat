/**
 * Email verification by 6-digit code (v0.2 step 1). See docs/architecture.md.
 *
 * Email/password accounts must verify their address before the app creates a
 * profile, and firestore.rules require `email_verified` for profiles, search
 * and messaging. Google accounts are already verified.
 *
 * Server-only data (default-deny rules):
 *   emailVerifications/{uid}       codeHash, expiresAt, attempts, lastSentAt,
 *                                  hourWindowStart, hourCount
 *   emailSendLimits/{sha256(email)} dayWindowStart, count  (canonical email:
 *                                  Gmail dots / +tags removed)
 *   emailSendLimits/_global         dayWindowStart, count  (all addresses)
 *
 * Setup (once): set the SMTP password as a secret, e.g. a Gmail app password
 * for the sender account:
 *   firebase functions:secrets:set SMTP_PASS
 */

const crypto = require("node:crypto");
const { getAuth } = require("firebase-admin/auth");
const {
  getFirestore,
  Timestamp,
  FieldValue,
} = require("firebase-admin/firestore");
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const {
  defineSecret,
  defineString,
  defineInt,
  defineBoolean,
} = require("firebase-functions/params");
const logger = require("firebase-functions/logger");
const nodemailer = require("nodemailer");

const SMTP_PASS = defineSecret("SMTP_PASS");
const SMTP_USER = defineString("SMTP_USER", {
  default: "krushchat.support@gmail.com",
});
const SMTP_HOST = defineString("SMTP_HOST", { default: "smtp.gmail.com" });
const SMTP_PORT = defineInt("SMTP_PORT", { default: 465 });
// App Check: only the genuine app on a genuine device may call these.
// On by default. Turn off (ENFORCE_APP_CHECK=false in functions/.env.<project>)
// only until App Check is registered in the Firebase Console; the emulator
// turns it off in functions/.env.local. See docs/security.md → App Check.
const ENFORCE_APP_CHECK = defineBoolean("ENFORCE_APP_CHECK", { default: true });

const REGION = "asia-south1";
const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;
const CODE_TTL_MS = 10 * 60 * 1000;
const RESEND_COOLDOWN_MS = 60 * 1000;
const MAX_SENDS_PER_HOUR = 5;
const MAX_SENDS_PER_ADDRESS_PER_DAY = 10;
const MAX_ATTEMPTS = 5;
// Below Gmail's ~500/day SMTP limit, so abuse can't get the sender suspended.
const MAX_SENDS_GLOBAL_PER_DAY = 300;
const UNVERIFIED_TTL_DAYS = 7;

const sha256 = (s) => crypto.createHash("sha256").update(s).digest("hex");
const hashCode = (uid, code) => sha256(`${uid}:${code}`);

/** One key per real inbox: Gmail ignores dots and +tags. */
function canonicalEmail(email) {
  const e = email.trim().toLowerCase();
  const at = e.lastIndexOf("@");
  let local = e.slice(0, at);
  let domain = e.slice(at + 1);
  if (domain === "gmail.com" || domain === "googlemail.com") {
    local = local.split("+")[0].replace(/\./g, "");
    domain = "gmail.com";
  }
  return `${local}@${domain}`;
}

/** Remaining count in a rolling window doc, and the window start to keep. */
function windowState(data, now, windowMs) {
  const start = data.dayWindowStart?.toMillis() ?? 0;
  const inWindow = now - start < windowMs;
  return {
    count: inWindow ? data.count ?? 0 : 0,
    start: inWindow ? start : now,
  };
}

function sameHex(a, b) {
  const x = Buffer.from(String(a), "hex");
  const y = Buffer.from(String(b), "hex");
  return x.length === y.length && x.length > 0 && crypto.timingSafeEqual(x, y);
}

/**
 * Loads the caller from Auth (not the ID token, which may be stale).
 * Only email/password accounts go through code verification.
 */
async function loadCaller(request) {
  const uid = request.auth?.uid;
  if (!uid) {
    throw new HttpsError("unauthenticated", "Sign in first.", {
      reason: "signed-out",
    });
  }
  const user = await getAuth().getUser(uid);
  if (user.emailVerified) return { user, verified: true };
  const usesPassword = user.providerData.some(
    (p) => p.providerId === "password"
  );
  if (!usesPassword || !user.email) {
    throw new HttpsError(
      "failed-precondition",
      "This account doesn't use email sign-in."
    );
  }
  return { user, verified: false };
}

let mailer;
function getMailer() {
  // Created on first use: secrets are only readable at runtime.
  mailer ??= nodemailer.createTransport({
    host: SMTP_HOST.value(),
    port: SMTP_PORT.value(),
    secure: SMTP_PORT.value() === 465, // implicit TLS; other ports use STARTTLS
    auth: { user: SMTP_USER.value(), pass: SMTP_PASS.value() },
  });
  return mailer;
}

function emailBody(code) {
  const text =
    `Your KrushChat verification code is ${code}.\n\n` +
    "It expires in 10 minutes. Don't share it with anyone.\n\n" +
    "If you didn't sign up for KrushChat, ignore this email.";
  const html = `<!doctype html><html><body style="margin:0;padding:24px;
font-family:Arial,Helvetica,sans-serif;color:#1c1b1f;background:#f8f9fa">
<div style="max-width:480px;margin:0 auto;background:#fff;border-radius:16px;
padding:24px;border:1px solid #dadce0">
<p style="margin:0 0 8px;font-weight:700;color:#075e54">KrushChat</p>
<p style="margin:0 0 16px">Your verification code is:</p>
<p style="margin:0 0 16px;font-size:32px;font-weight:700;letter-spacing:6px">${code}</p>
<p style="margin:0 0 8px;color:#5f6368">It expires in 10 minutes. Don't share it with anyone.</p>
<p style="margin:0;color:#5f6368">If you didn't sign up for KrushChat, ignore this email.</p>
</div></body></html>`;
  return { text, html };
}

exports.sendEmailCode = onCall(
  {
    region: REGION,
    secrets: [SMTP_PASS],
    maxInstances: 10,
    enforceAppCheck: ENFORCE_APP_CHECK,
    // Replay protection: each send needs a fresh, single-use App Check
    // token, so a captured token can't be reused to send mail.
    consumeAppCheckToken: ENFORCE_APP_CHECK,
  },
  async (request) => {
    if (request.app?.alreadyConsumed) {
      throw new HttpsError(
        "permission-denied",
        "Couldn't verify this app. Try again.",
        { reason: "replayed" }
      );
    }
    const { user, verified } = await loadCaller(request);
    if (verified) return { status: "already-verified" };

    const db = getFirestore();
    const codeRef = db.collection("emailVerifications").doc(user.uid);
    const limitRef = db
      .collection("emailSendLimits")
      .doc(sha256(canonicalEmail(user.email)));
    const globalRef = db.collection("emailSendLimits").doc("_global");
    const code = crypto.randomInt(0, 1000000).toString().padStart(6, "0");
    const now = Date.now();

    // Reserve the send in a transaction so parallel calls can't skip limits.
    await db.runTransaction(async (tx) => {
      const [codeSnap, limitSnap, globalSnap] = await Promise.all([
        tx.get(codeRef),
        tx.get(limitRef),
        tx.get(globalRef),
      ]);
      const c = codeSnap.data() ?? {};
      const day = windowState(limitSnap.data() ?? {}, now, DAY_MS);
      const all = windowState(globalSnap.data() ?? {}, now, DAY_MS);

      const sinceLast = now - (c.lastSentAt?.toMillis() ?? 0);
      if (sinceLast < RESEND_COOLDOWN_MS) {
        throw new HttpsError(
          "resource-exhausted",
          "Wait a minute before asking for a new code.",
          {
            reason: "cooldown",
            retryAfterSeconds: Math.ceil((RESEND_COOLDOWN_MS - sinceLast) / 1000),
          }
        );
      }

      const hourStart = c.hourWindowStart?.toMillis() ?? 0;
      const inHour = now - hourStart < HOUR_MS;
      const hourCount = inHour ? c.hourCount ?? 0 : 0;
      if (hourCount >= MAX_SENDS_PER_HOUR) {
        throw new HttpsError(
          "resource-exhausted",
          "Too many codes requested. Try again in an hour.",
          {
            reason: "hourly-limit",
            retryAfterSeconds: Math.ceil((HOUR_MS - (now - hourStart)) / 1000),
          }
        );
      }

      if (day.count >= MAX_SENDS_PER_ADDRESS_PER_DAY) {
        throw new HttpsError(
          "resource-exhausted",
          "Too many codes sent to this address today. Try again tomorrow.",
          { reason: "daily-limit" }
        );
      }

      if (all.count >= MAX_SENDS_GLOBAL_PER_DAY) {
        logger.warn("Global verification email cap reached");
        throw new HttpsError(
          "resource-exhausted",
          "We can't send codes right now. Try again in a few hours.",
          { reason: "global-limit" }
        );
      }

      tx.set(codeRef, {
        codeHash: hashCode(user.uid, code),
        expiresAt: Timestamp.fromMillis(now + CODE_TTL_MS),
        attempts: 0,
        lastSentAt: Timestamp.fromMillis(now),
        hourWindowStart: Timestamp.fromMillis(inHour ? hourStart : now),
        hourCount: hourCount + 1,
      });
      tx.set(limitRef, {
        dayWindowStart: Timestamp.fromMillis(day.start),
        count: day.count + 1,
      });
      tx.set(globalRef, {
        dayWindowStart: Timestamp.fromMillis(all.start),
        count: all.count + 1,
      });
    });

    try {
      const { text, html } = emailBody(code);
      await getMailer().sendMail({
        from: `"KrushChat" <${SMTP_USER.value()}>`,
        to: user.email,
        subject: `${code} is your KrushChat verification code`,
        text,
        html,
      });
    } catch (error) {
      // No addresses or codes in logs.
      logger.error("Verification email failed", {
        code: error?.code,
        responseCode: error?.responseCode,
      });
      // Let the user retry at once; the hourly counter still applies.
      await codeRef
        .update({ lastSentAt: Timestamp.fromMillis(0) })
        .catch(() => {});
      throw new HttpsError(
        "unavailable",
        "Couldn't send the email. Try again.",
        { reason: "send-failed" }
      );
    }

    return {
      status: "sent",
      expiresInSeconds: CODE_TTL_MS / 1000,
      resendInSeconds: RESEND_COOLDOWN_MS / 1000,
    };
  }
);

exports.verifyEmailCode = onCall(
  { region: REGION, maxInstances: 10, enforceAppCheck: ENFORCE_APP_CHECK },
  async (request) => {
    const { user, verified } = await loadCaller(request);
    if (verified) return { status: "verified" };

    const code = String(request.data?.code ?? "");
    if (!/^\d{6}$/.test(code)) {
      throw new HttpsError("invalid-argument", "Enter the 6-digit code.", {
        reason: "format",
      });
    }

    const db = getFirestore();
    const ref = db.collection("emailVerifications").doc(user.uid);

    // Returns the outcome instead of throwing, so a wrong attempt is counted.
    const outcome = await db.runTransaction(async (tx) => {
      const d = (await tx.get(ref)).data();
      if (!d?.codeHash) return { reason: "no-code" };
      if ((d.expiresAt?.toMillis() ?? 0) < Date.now()) return { reason: "expired" };
      const attempts = d.attempts ?? 0;
      if (attempts >= MAX_ATTEMPTS) return { reason: "locked" };
      if (!sameHex(d.codeHash, hashCode(user.uid, code))) {
        tx.update(ref, { attempts: FieldValue.increment(1) });
        return { reason: "wrong", attemptsLeft: MAX_ATTEMPTS - attempts - 1 };
      }
      return { ok: true };
    });

    if (!outcome.ok) {
      switch (outcome.reason) {
        case "wrong":
          throw new HttpsError(
            "invalid-argument",
            outcome.attemptsLeft > 0
              ? "That code isn't right."
              : "That code isn't right. Ask for a new one.",
            outcome
          );
        case "expired":
          throw new HttpsError(
            "failed-precondition",
            "This code has expired. Ask for a new one.",
            outcome
          );
        case "locked":
          throw new HttpsError(
            "resource-exhausted",
            "Too many wrong tries. Ask for a new code.",
            outcome
          );
        default:
          throw new HttpsError(
            "failed-precondition",
            "Ask for a new code first.",
            outcome
          );
      }
    }

    await getAuth().updateUser(user.uid, { emailVerified: true });
    await ref.delete();
    return { status: "verified" };
  }
);

/**
 * Daily: deletes email/password accounts that never verified within 7 days
 * and never got a profile. Frees addresses taken by typos or by someone who
 * doesn't own them. Accounts with a profile (created before verification
 * was required) are never touched.
 */
exports.cleanupUnverifiedAccounts = onSchedule(
  {
    schedule: "every day 03:30",
    timeZone: "Asia/Kolkata",
    region: REGION,
    timeoutSeconds: 540,
  },
  async () => {
    const auth = getAuth();
    const db = getFirestore();
    const cutoff = Date.now() - UNVERIFIED_TTL_DAYS * DAY_MS;
    let deleted = 0;
    let pageToken;
    do {
      const page = await auth.listUsers(1000, pageToken);
      const candidates = page.users.filter((u) => {
        if (u.emailVerified) return false;
        const providers = u.providerData.map((p) => p.providerId);
        if (providers.length !== 1 || providers[0] !== "password") return false;
        // Created AND last signed in more than 7 days ago. A missing or
        // unparsable time counts as recent, so the account is kept.
        const lastActive = Math.max(
          parseTime(u.metadata.creationTime),
          parseTime(u.metadata.lastSignInTime)
        );
        return lastActive <= cutoff;
      });
      for (let i = 0; i < candidates.length; i += 20) {
        const results = await Promise.all(
          candidates.slice(i, i + 20).map(deleteIfNoProfile)
        );
        deleted += results.filter(Boolean).length;
      }
      pageToken = page.pageToken;
    } while (pageToken);

    // Rate-limit and code records are only needed for a day: every window
    // they track (10 min code, 1 h, 24 h) has ended by then. Keeps hashed
    // addresses from piling up.
    const stale = Timestamp.fromMillis(Date.now() - DAY_MS);
    const purged = await Promise.all([
      purgeOlderThan(db.collection("emailSendLimits"), "dayWindowStart", stale),
      purgeOlderThan(db.collection("emailVerifications"), "lastSentAt", stale),
    ]);
    logger.info("Unverified accounts cleanup", {
      deleted,
      staleLimits: purged[0],
      staleCodes: purged[1],
    });
  }
);

function parseTime(s) {
  const t = Date.parse(s ?? "");
  return Number.isNaN(t) ? Number.MAX_SAFE_INTEGER : t;
}

async function deleteIfNoProfile(u) {
  const db = getFirestore();
  try {
    if ((await db.collection("users").doc(u.uid).get()).exists) return false;
    await getAuth().deleteUser(u.uid);
    await Promise.all([
      db.collection("emailVerifications").doc(u.uid).delete(),
      db.doc(`users/${u.uid}/private/account`).delete(),
      // Rules need a verified email to write it; deleted in case that changes.
      db.doc(`users/${u.uid}/private/keyBackup`).delete(),
    ]).catch(() => {});
    return true;
  } catch (error) {
    logger.error("Unverified account cleanup failed", { code: error?.code });
    return false;
  }
}

async function purgeOlderThan(collection, field, before) {
  let total = 0;
  for (;;) {
    const snap = await collection.where(field, "<", before).limit(400).get();
    if (snap.empty) return total;
    const batch = collection.firestore.batch();
    snap.docs.forEach((d) => batch.delete(d.ref));
    await batch.commit();
    total += snap.size;
  }
}
