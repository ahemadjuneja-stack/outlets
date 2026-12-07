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
    return share.createLink({ db, bucket, uid, now: t });
  };
}

function makeRevokeShareLink({ db, bucket, now }) {
  return async (request) => {
    const uid = request.auth && request.auth.uid;
    if (!uid) {
      throw new admin.https.HttpsError('unauthenticated', 'Sign in first.');
    }
    const linkId = request.data && request.data.linkId;
    if (!linkId || typeof linkId !== 'string' || linkId.length > 64) {
      throw new admin.https.HttpsError('invalid-argument', 'Missing link id.');
    }
    try {
      await share.revokeLink({ db, bucket, uid, linkId, now: now() });
      return { ok: true };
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
