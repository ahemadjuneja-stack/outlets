'use strict';

// Pure fixed-window rate-limit decision. The Firestore documents that
// back it (shareRateLimits/{kind}_{hash}) are written by the functions
// (Admin SDK) - clients have no access to them at all.

const WINDOW_MS = 10 * 60 * 1000; // 10 minutes

/// Decides one request. `doc` is the stored counter
/// ({count, windowStart}) or null when none exists yet.
/// Returns {allowed, next} where next is the counter to persist.
function decide(doc, now, max, windowMs = WINDOW_MS) {
  if (!doc || typeof doc.windowStart !== 'number' || doc.windowStart + windowMs <= now) {
    return { allowed: true, next: { count: 1, windowStart: now } };
  }
  if ((doc.count || 0) >= max) {
    return { allowed: false, next: { count: doc.count, windowStart: doc.windowStart } };
  }
  return { allowed: true, next: { count: (doc.count || 0) + 1, windowStart: doc.windowStart } };
}

module.exports = { WINDOW_MS, decide };
