#!/usr/bin/env node
/**
 * Checks that the stored SMTP_PASS secret lets the functions sign in to the
 * mail server. Sends no email.
 *
 * The password is read from Secret Manager through the Firebase CLI and
 * handed straight to nodemailer. It is never printed or written to disk.
 * Output is only "OK" or the failure code.
 *
 * Usage (from the repo root, signed in to the Firebase CLI):
 *   node functions/scripts/check_smtp.js
 *
 * Optional: FIREBASE_BIN (default: firebase on PATH, else Homebrew),
 * PROJECT (default krushchat-47a67), SMTP_USER / SMTP_HOST / SMTP_PORT
 * (defaults match functions/email_verification.js).
 */
const {execFileSync} = require("child_process");
const fs = require("fs");
const nodemailer = require("nodemailer");

const project = process.env.PROJECT || "krushchat-47a67";
const user = process.env.SMTP_USER || "krushchat.support@gmail.com";
const host = process.env.SMTP_HOST || "smtp.gmail.com";
const port = Number(process.env.SMTP_PORT || 465);
const firebaseBin = process.env.FIREBASE_BIN ||
  (fs.existsSync("/opt/homebrew/bin/firebase") ?
    "/opt/homebrew/bin/firebase" : "firebase");

async function main() {
  let pass;
  try {
    pass = execFileSync(firebaseBin,
        ["functions:secrets:access", "SMTP_PASS", "--project", project],
        {encoding: "utf8", stdio: ["ignore", "pipe", "ignore"]}).trim();
  } catch (e) {
    console.log("FAILED: could not read SMTP_PASS (signed in to the " +
      "Firebase CLI? secret set?)");
    process.exit(1);
  }
  if (!pass) {
    console.log("FAILED: SMTP_PASS is empty");
    process.exit(1);
  }
  if (/\s/.test(pass)) {
    console.log("WARNING: the stored password contains spaces; Gmail app " +
      "passwords are usually entered without them");
  }

  const transport = nodemailer.createTransport({
    host, port, secure: port === 465, auth: {user, pass},
  });
  try {
    await transport.verify();
    console.log(`OK: ${host} accepted the login for ${user}`);
  } catch (e) {
    const code = e.responseCode ? `${e.code} ${e.responseCode}` : e.code;
    console.log(`FAILED: ${code || e.name}`);
    if (e.responseCode === 535) {
      console.log("The mail server rejected the user name or password. " +
        "Create a new app password and set the secret again.");
    }
    process.exit(1);
  } finally {
    transport.close();
  }
}

main();
