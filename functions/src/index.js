'use strict';

// Entry point of the deployed Cloud Functions. Thin wiring only - all
// business logic lives in src/share.js, src/orders.js, src/callables.js,
// src/http.js and src/catalog-page.js, which are unit-tested without
// any Firebase SDK.

const { onRequest } = require('firebase-functions/v2/https');
const admin = require('firebase-admin');
const logger = require('firebase-functions/logger');

admin.initializeApp();
const db = admin.firestore();
const bucket = admin.storage().bucket();
const bucketName = bucket.name;
const now = () => Date.now();

const callables = require('./callables');
const http = require('./http');
const share = require('./share');
const catalogPage = require('./catalog-page');
const photo = require('./photo');
const { onSchedule } = require('firebase-functions/v2/scheduler');

// Vendor-app callables (create-or-reuse / revoke the single share link).
callables.register(exports, { db, bucket, now });

// Hourly Storage sweep: retries share/{salt}/ folder deletions that
// failed at revoke time (queued in shareCleanupQueue by revokeLink -
// see src/share.js). A plain collection get, no composite index.
exports.cleanupShareStorage = onSchedule('every 60 minutes', async () => {
  const result = await share.cleanupShareStorage({
    db, bucket, now: now(),
  });
  if (result.cleaned > 0) {
    logger.info(
      `cleanupShareStorage: deleted files for ${result.cleaned} revoked link(s)`
      + ` (scanned ${result.scanned})`,
    );
  }
});

// Customer-web HTTP endpoints (read catalog / submit order). The web
// app calls them through SAME-ORIGIN Hosting rewrites (/api/getCatalog
// and /api/submitOrder - see firebase.json), so there is no CORS, no
// per-project URL config in customer-web/, and custom domains work
// unchanged. The *.cloudfunctions.net URLs keep working too.
exports.getCatalog = onRequest(http.makeGetCatalogHandler({ db, bucketName, now }));
exports.submitOrder = onRequest(http.makeSubmitOrderHandler({ db, now }));

// Same-origin thumbnail proxy for the customer web catalog (the
// photoUrl values returned by getCatalog point here - see
// src/photo.js for why this beats direct Storage URLs). The db is used
// for the Firestore photoBase64 fallback (instant links upload nothing).
exports.catalogPhoto = onRequest(photo.makeCatalogPhotoHandler({ bucket, db }));

// /c/<token> page serving with per-link Open Graph tags so WhatsApp
// shows a consistent OUTLET-branded preview (never a vendor shop name).
// The hostingBase is the project's default Hosting domain
// (<project-id>.web.app); override with SHARE_CATALOG_BASE_URL when a
// custom domain serves the catalog.
const hostingBase = (process.env.SHARE_CATALOG_BASE_URL || '')
  .replace(/\/+$/, '') || `https://${process.env.GCLOUD_PROJECT}.web.app`;

exports.catalogPage = onRequest(
  catalogPage.makeCatalogPageHandler({ db, bucketName, hostingBase }),
);

// Periodic cleanup of expired rate-limit counters (windows close
// within 10 minutes; delete anything idle for 1 hour). Cheap, and it
// keeps the shareRateLimits collection tiny.
exports.cleanupRateLimits = onSchedule('every 60 minutes', async () => {
  const cutoff = Date.now() - 60 * 60 * 1000;
  const snap = await db.collection('shareRateLimits').get();
  let deleted = 0;
  for (const d of snap.docs) {
    const data = d.data();
    if (!data || typeof data.windowStart !== 'number' || data.windowStart < cutoff) {
      await d.ref.delete();
      deleted++;
    }
  }
  if (deleted > 0) logger.info(`cleanupRateLimits removed ${deleted} counters`);
});
