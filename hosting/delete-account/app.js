// KrushChat web account deletion (Google Play account-deletion requirement).
//
// Mirrors lib/Services/account_deletion_service.dart: deletes every message
// the user sent, chat previews they wrote, users/{uid}/private/account,
// users/{uid}, then the Firebase Auth user. Enforced by firestore.rules
// (sender-only message delete, owner-only profile delete).
//
// The Firebase web config is public by design; access is controlled by the
// security rules. No analytics is loaded.

import { initializeApp } from 'https://www.gstatic.com/firebasejs/13.4.0/firebase-app.js';
import {
  initializeAuth,
  inMemoryPersistence,
  browserPopupRedirectResolver,
  GoogleAuthProvider,
  signInWithPopup,
  signInWithEmailAndPassword,
  signOut,
  deleteUser,
} from 'https://www.gstatic.com/firebasejs/13.4.0/firebase-auth.js';
import {
  getFirestore,
  collection,
  doc,
  getDoc,
  getDocs,
  query,
  where,
  limit,
  writeBatch,
  updateDoc,
  runTransaction,
  collectionGroup,
  FieldPath,
  deleteDoc,
  deleteField,
  setDoc,
  serverTimestamp,
} from 'https://www.gstatic.com/firebasejs/13.4.0/firebase-firestore-lite.js';

const app = initializeApp({
  apiKey: 'AIzaSyBU8onjSpIFiOopXHBWWKp2oyFPTjrC_ag',
  authDomain: 'krushchat-47a67.firebaseapp.com',
  projectId: 'krushchat-47a67',
  appId: '1:369090394196:web:66a9a0cf880083885ed5c1',
  messagingSenderId: '369090394196',
});

// In-memory session: every visit signs in fresh, so deleteUser() never
// fails with "requires recent login" and nothing stays signed in afterwards.
const auth = initializeAuth(app, {
  persistence: inMemoryPersistence,
  popupRedirectResolver: browserPopupRedirectResolver,
});
const db = getFirestore(app);

const $ = (id) => document.getElementById(id);
const els = {
  signin: $('signin'),
  confirm: $('confirm'),
  done: $('done'),
  googleBtn: $('google-btn'),
  form: $('email-form'),
  email: $('email'),
  password: $('password'),
  togglePassword: $('toggle-password'),
  signinBtn: $('signin-btn'),
  signinError: $('signin-error'),
  signedInAs: $('signed-in-as'),
  deleteBtn: $('delete-btn'),
  cancelBtn: $('cancel-btn'),
  status: $('status'),
  deleteError: $('delete-error'),
};

// ── UI helpers ───────────────────────────────────────────────────────────────

function setBusy(button, busy) {
  button.disabled = busy;
  button.setAttribute('aria-busy', busy ? 'true' : 'false');
}

function showError(el, message) {
  el.textContent = message;
  el.hidden = !message;
}

function show(section) {
  for (const s of [els.signin, els.confirm, els.done]) s.hidden = s !== section;
  const heading = section.querySelector('h2');
  if (section === els.done) section.focus();
  else if (heading) heading.setAttribute('tabindex', '-1'), heading.focus();
}

const authMessages = {
  'auth/invalid-credential': 'Email or password is incorrect.',
  'auth/invalid-login-credentials': 'Email or password is incorrect.',
  'auth/wrong-password': 'Email or password is incorrect.',
  'auth/user-not-found': 'Email or password is incorrect.',
  'auth/invalid-email': 'Enter a valid email address.',
  'auth/too-many-requests': 'Too many attempts. Wait a few minutes and try again.',
  'auth/network-request-failed': 'No connection. Check your internet and try again.',
  'auth/popup-blocked': 'Your browser blocked the Google window. Allow pop-ups for this site and try again.',
  'auth/popup-closed-by-user': 'Google sign-in was closed before finishing.',
  'auth/cancelled-popup-request': 'Google sign-in was closed before finishing.',
  'auth/user-disabled': 'This account is disabled. Use the email option below to contact us.',
  'auth/account-exists-with-different-credential':
    'This email uses a different sign-in method. Try the other option.',
};

function messageFor(error, fallback) {
  return authMessages[error?.code] ?? fallback;
}

// ── Sign in ──────────────────────────────────────────────────────────────────

els.togglePassword.addEventListener('click', () => {
  const showing = els.password.type === 'text';
  els.password.type = showing ? 'password' : 'text';
  els.togglePassword.setAttribute('aria-pressed', String(!showing));
  els.togglePassword.setAttribute('aria-label', showing ? 'Show password' : 'Hide password');
});

function onSignedIn(user) {
  els.password.value = '';
  els.signedInAs.textContent = user.email || 'your Google account';
  showError(els.deleteError, '');
  els.status.textContent = '';
  show(els.confirm);
}

els.googleBtn.addEventListener('click', async () => {
  showError(els.signinError, '');
  setBusy(els.googleBtn, true);
  try {
    const { user } = await signInWithPopup(auth, new GoogleAuthProvider());
    onSignedIn(user);
  } catch (e) {
    showError(els.signinError, messageFor(e, 'Google sign-in failed. Try again.'));
  } finally {
    setBusy(els.googleBtn, false);
  }
});

els.form.addEventListener('submit', async (event) => {
  event.preventDefault();
  showError(els.signinError, '');
  const email = els.email.value.trim();
  const password = els.password.value;
  els.email.setAttribute('aria-invalid', String(!email));
  els.password.setAttribute('aria-invalid', String(!password));
  if (!email || !password) {
    showError(els.signinError, 'Enter your email and password.');
    (email ? els.password : els.email).focus();
    return;
  }
  setBusy(els.signinBtn, true);
  try {
    const { user } = await signInWithEmailAndPassword(auth, email, password);
    els.email.removeAttribute('aria-invalid');
    els.password.removeAttribute('aria-invalid');
    onSignedIn(user);
  } catch (e) {
    showError(els.signinError, messageFor(e, 'Sign-in failed. Try again.'));
    els.password.focus();
  } finally {
    setBusy(els.signinBtn, false);
  }
});

els.cancelBtn.addEventListener('click', async () => {
  await signOut(auth).catch(() => {});
  show(els.signin);
});

// ── Deletion ─────────────────────────────────────────────────────────────────

async function deleteChatData(uid) {
  const chats = await getDocs(
    query(collection(db, 'chats'), where('participants', 'array-contains', uid)),
  );
  for (const chat of chats.docs) {
    try {
      await cleanChat(chat, uid);
    } catch (e) {
      // Removed from a group during the sweep: no access any more. Its
      // messages are reached by the collection-group pass below.
      if (!chat.id.startsWith('g-') || e?.code !== 'permission-denied') throw e;
    }
  }

  // Messages in groups already left or removed from: not reachable through
  // the chats above. Collection-group query, own messages only.
  for (;;) {
    const rest = await getDocs(
      query(collectionGroup(db, 'messages'), where('senderId', '==', uid), limit(400)),
    );
    if (rest.empty) break;
    const batch = writeBatch(db);
    rest.docs.forEach((m) => batch.delete(m.ref));
    await batch.commit();
    if (rest.size < 400) break;
  }

  // My receipt and typing docs anywhere (also in groups I left).
  for (const group of ['receipts', 'typing']) {
    for (;;) {
      const rest = await getDocs(
        query(collectionGroup(db, group), where('u', '==', uid), limit(400)),
      );
      if (rest.empty) break;
      const batch = writeBatch(db);
      rest.docs.forEach((d) => batch.delete(d.ref));
      await batch.commit();
      if (rest.size < 400) break;
    }
  }
}

async function cleanChat(chat, uid) {
  // Paged: 400 deletes per batch (Firestore limit is 500 writes).
  for (;;) {
    const mine = await getDocs(
      query(collection(chat.ref, 'messages'), where('senderId', '==', uid), limit(400)),
    );
    if (mine.empty) break;
    const batch = writeBatch(db);
    mine.docs.forEach((m) => batch.delete(m.ref));
    await batch.commit();
    if (mine.size < 400) break;
  }
  // My (encrypted) reactions on other people's messages. Best effort: the
  // rule needs a verified email; a failure must not block the deletion.
  const reactionField = new FieldPath('reactions', uid);
  try {
    for (;;) {
      const reacted = await getDocs(
        query(collection(chat.ref, 'messages'), where(reactionField, '!=', null), limit(400)),
      );
      if (reacted.empty) break;
      const batch = writeBatch(db);
      reacted.docs.forEach((m) => batch.update(m.ref, reactionField, deleteField()));
      await batch.commit();
      if (reacted.size < 400) break;
    }
  } catch (_) {
    // Left in place; see security.md.
  }
  const data = chat.data();
  const update = {};
  if (data.lastMsg && data.lastMsg.senderId === uid) update.lastMsg = deleteField();
  // Legacy previews have no sender; old app builds could store plaintext.
  for (const f of ['lastMessage', 'lastMessageCipher', 'lastMessageIv']) {
    if (f in data) update[f] = deleteField();
  }
  if (Object.keys(update).length) await updateDoc(chat.ref, update);

  // Groups: leave, handing the admin role on. Separate write (the rules
  // allow a leave to change only participants and admin), re-read in a
  // transaction so a membership change during the sweep can't make it fail.
  if (chat.id.startsWith('g-')) {
    await runTransaction(db, async (tx) => {
      const fresh = (await tx.get(chat.ref)).data() || {};
      const members = (Array.isArray(fresh.participants) ? fresh.participants : []).filter(
        (p) => typeof p === 'string',
      );
      if (!members.includes(uid)) return;
      const rest = members.filter((p) => p !== uid);
      const leave = { participants: rest };
      if (fresh.admin === uid && rest.length) leave.admin = rest[0];
      tx.update(chat.ref, leave);
    });
  }
}

async function restore(uid, pub, priv, keyBackup) {
  // A later step failed: put the profile back so the account keeps working.
  try {
    if (pub) {
      const { createdAt, ...rest } = pub; // rules: createdAt must be server time
      await setDoc(doc(db, 'users', uid), rest, { merge: true });
    }
    if (priv) await setDoc(doc(db, 'users', uid, 'private', 'account'), priv, { merge: true });
    if (keyBackup) {
      // rules: updatedAt must be server time
      await setDoc(doc(db, 'users', uid, 'private', 'keyBackup'),
        { ...keyBackup, updatedAt: serverTimestamp() });
    }
  } catch {
    /* best effort; the app repairs the profile on next sign-in */
  }
}

els.deleteBtn.addEventListener('click', async () => {
  const user = auth.currentUser;
  if (!user) return show(els.signin);
  const uid = user.uid;

  showError(els.deleteError, '');
  setBusy(els.deleteBtn, true);
  els.cancelBtn.disabled = true;

  const publicRef = doc(db, 'users', uid);
  const privateRef = doc(db, 'users', uid, 'private', 'account');
  const keyBackupRef = doc(db, 'users', uid, 'private', 'keyBackup');
  let pub = null;
  let priv = null;
  let keyBackup = null;
  let dataTouched = false;

  try {
    pub = (await getDoc(publicRef)).data() ?? null;
    priv = (await getDoc(privateRef)).data() ?? null;
    keyBackup = (await getDoc(keyBackupRef)).data() ?? null;

    dataTouched = true;
    els.status.textContent = 'Deleting your messages…';
    await deleteChatData(uid);

    els.status.textContent = 'Deleting your profile…';
    await deleteDoc(keyBackupRef);
    await deleteDoc(privateRef);
    await deleteDoc(publicRef);
    await deleteChatData(uid); // catch a message sent from a phone meanwhile

    els.status.textContent = 'Deleting your account…';
    // A phone that is open could re-create the private doc (push token
    // refresh) after the deletes above. Delete both again right before the
    // Auth user disappears; after that the rules reject its writes.
    await deleteDoc(keyBackupRef);
    await deleteDoc(privateRef);
    await deleteDoc(publicRef);
    await deleteUser(user);

    els.status.textContent = '';
    show(els.done);
  } catch (e) {
    const gone = ['auth/user-not-found', 'auth/user-token-expired', 'auth/invalid-user-token'];
    if (gone.includes(e?.code)) {
      // Already deleted (a previous attempt, or the response was lost).
      show(els.done);
      return;
    }
    if (dataTouched) await restore(uid, pub, priv, keyBackup);
    els.status.textContent = '';
    const offline = e?.code === 'unavailable' || e?.code === 'auth/network-request-failed';
    showError(
      els.deleteError,
      offline
        ? 'No connection. Check your internet and try again.'
        : dataTouched
          ? "Deletion didn't finish and your account is still active. Some messages may already be deleted. Try again to finish."
          : 'Something went wrong. Nothing was deleted. Try again.',
    );
  } finally {
    setBusy(els.deleteBtn, false);
    els.cancelBtn.disabled = false;
  }
});
