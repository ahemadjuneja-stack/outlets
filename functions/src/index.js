'use strict';

// Entry point of the deployed Cloud Functions. Thin wiring only - all
// business logic lives in src/share.js, src/orders.js, src/callables.js
// and src/http.js, which are unit-tested without any Firebase SDK.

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

// Vendor-app callables (create / revoke a share link).
callables.register(exports, { db, bucket, now });

// Customer-web HTTP endpoints (read catalog / submit order).
// Region: default (us-central1); CORS is handled inside the handlers.
exports.getCatalog = onRequest(http.makeGetCatalogHandler({ db, bucketName, now }));
exports.submitOrder = onRequest(http.makeSubmitOrderHandler({ db, now }));

// Periodic cleanup of expired rate-limit counters (windows close
// within 10 minutes; delete anything idle for 1 hour). Cheap, and it
// keeps the shareRateLimits collection tiny.
exports.cleanupRateLimits = require('firebase-functions/v2/scheduler')
  .onSchedule('every 60 minutes', async () => {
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
