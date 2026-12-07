'use strict';

// Callable wrappers for the VENDOR APP (Flutter, cloud_functions
// package). Thin: auth + email-verified + active-subscription checks,
// then the business logic from share.js.
//
// The subscription check mirrors firestore.rules canWriteVendorData():
// sharing the catalog is a catalog write in spirit - an expired vendor
// must not publish their catalog.

const { onCall } = require('firebase-functions/v2/https');
const admin = require('firebase-admin');

const share = require('./share');

function makeCreateShareLink({ db, bucket, now }) {
  return async (request) => {
    const uid = request.auth && request.auth.uid;
    if (!uid) {
      throw new admin.https.HttpsError('unauthenticated', 'Sign in to share your catalog.');
    }
    if (!(request.auth.token && request.auth.token.email_verified === true)) {
      throw new admin.https.HttpsError('permission-denied', 'Verify your email first.');
    }
    const account = await db.doc(`vendors/${uid}/account/main`).get();
    const acc = account.exists ? account.data() : null;
    const t = now();
    if (!acc || acc.isActive !== true || !(acc.expiryDate > t)) {
      throw new admin.https.HttpsError(
        'permission-denied',
        'Your subscription is inactive. Renew it to share your catalog.',
      );
    }
    // data.regenerate == true -> revoke the old link first and create a
    // fresh one ("Create new link"). Without it an active link is
    // REUSED - the vendor always gets the SAME URL back.
    const regenerate = request.data && request.data.regenerate === true;
    return share.createOrGetLink({ db, bucket, uid, now: t, regenerate });
  };
}

function makeRevokeShareLink({ db, bucket, now }) {
  return async (request) => {
    const uid = request.auth && request.auth.uid;
    if (!uid) {
      throw new admin.https.HttpsError('unauthenticated', 'Sign in first.');
    }
    // Single-link model: no link id needed - the vendor's ONE link at
    // vendors/{uid}/shareLink/main is revoked. (A stale linkId argument
    // from an old app build is ignored.)
    try {
      const res = await share.revokeLink({ db, bucket, uid, now: now() });
      return res;
    } catch (err) {
      if (err.code === 'not-found') {
        throw new admin.https.HttpsError('not-found', 'Link not found.');
      }
      throw err;
    }
  };
}

/// Wires the real Admin SDK dependencies and exports the deployed
/// functions. Kept separate from the logic for testability.
function register(exports_, { db, bucket, now } = {}) {
  const deps = {
    db: db || admin.firestore(),
    bucket: bucket || admin.storage().bucket(),
    now: now || (() => Date.now()),
  };
  exports_.createShareLink = onCall(makeCreateShareLink(deps));
  exports_.revokeShareLink = onCall(makeRevokeShareLink(deps));
}

module.exports = { makeCreateShareLink, makeRevokeShareLink, register };
