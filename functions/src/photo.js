'use strict';

// catalogPhoto - same-origin thumbnail proxy for the customer web
// catalog.
//
// WHY: catalog photoUrls used to point straight at
// firebasestorage.googleapis.com. That broke on real projects where
// either the Storage rules deny public reads or the (newer) project
// has no publicly addressable default bucket - the web catalog then
// rendered empty black boxes.
//
// v3 - TWO serving paths:
//   1. Storage object  share/{salt}/{file}   (published thumbnails)
//   2. Firestore FALLBACK: when the object is missing, the vendor's own
//      photoBase64 is read from Firestore and streamed. This is what
//      makes freshly created links (which no longer pre-upload anything)
//      render every photo instantly, and it covers sweep-cleaned salts
//      and partial publish failures too.
//
//   GET /api/photo?s=<32-hex-salt>&f=<kind>_<docId>.jpg
//
// - The salt is the same unguessable 128-bit value that used to sit in
//   the Storage URL. The fallback resolves salt -> uid through the
//   shareSalts/{salt} index written at link creation and ONLY serves
//   while the link is ACTIVE and the salt matches the link doc - a
//   revoked/regenerated link loses its photos immediately.
// - Strict input validation (no path traversal, no listing).
// - Firebase Hosting caches the response (Cache-Control: public) -
//   repeat views do not hit the function again. Fallback-served photos
//   use a shorter TTL (they come straight from a live document).

const SALT_RE = /^[0-9a-f]{32}$/;
const FILE_RE = /^(cat|sub|prod)_[A-Za-z0-9_-]{1,128}\.jpg$/;
// kind -> the vendor subcollection holding photoBase64.
const KIND_COLLECTION = {
  cat: 'categories',
  sub: 'subcategories',
  prod: 'products',
};

function notFound(res) {
  res.statusCode = 404;
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  return res.end('Not found');
}

/// Firestore fallback: resolves salt -> uid -> ACTIVE link -> document
/// photoBase64. Returns a Buffer or null (anything missing/revoked).
async function photoFromFirestore(db, salt, kind, docId) {
  try {
    const saltSnap = await db.doc(`shareSalts/${salt}`).get();
    if (!saltSnap.exists) return null;
    const uid = saltSnap.data().uid;
    if (typeof uid !== 'string' || !uid) return null;
    const link = await db.doc(`vendors/${uid}/shareLink/main`).get();
    if (!link.exists) return null;
    const linkData = link.data();
    // The salt must belong to THIS link and the link must be active -
    // a revoked link loses its photos immediately (same as a deleted
    // Storage folder).
    if (linkData.salt !== salt || linkData.revokedAt != null) return null;
    const doc = await db.doc(`vendors/${uid}/${KIND_COLLECTION[kind]}/${docId}`).get();
    if (!doc.exists) return null;
    const b64 = doc.data().photoBase64;
    if (typeof b64 !== 'string' || b64.length === 0) return null;
    return Buffer.from(b64, 'base64');
  } catch (_) {
    return null;
  }
}

function makeCatalogPhotoHandler({ bucket, db }) {
  return async (req, res) => {
    res.setHeader('Access-Control-Allow-Origin', '*');
    res.setHeader('Access-Control-Allow-Methods', 'GET, OPTIONS');
    res.setHeader('Access-Control-Max-Age', '3600');
    if (req.method === 'OPTIONS') {
      res.statusCode = 204;
      return res.end();
    }
    if (req.method !== 'GET') {
      res.statusCode = 405;
      res.setHeader('Allow', 'GET, OPTIONS');
      return res.end();
    }
    const q = req.query || {};
    const salt = String(q.s || '');
    const file = String(q.f || '');
    if (!SALT_RE.test(salt) || !FILE_RE.test(file)) {
      return notFound(res);
    }
    // The docId is the file name without the "kind_" prefix and ".jpg".
    // kind is "cat" | "sub" | "prod" (prod is 4 chars - split on '_').
    const kind = file.slice(0, file.indexOf('_'));
    const docId = file.slice(file.indexOf('_') + 1, -4);

    // 1. Published Storage thumbnail (fast path).
    try {
      const [exists] = await bucket.file(`share/${salt}/${file}`).exists();
      if (exists) {
        res.statusCode = 200;
        res.setHeader('Content-Type', 'image/jpeg');
        res.setHeader('Cache-Control', 'public, max-age=604800');
        // Published thumbnails are small (<= ~100 KB, 800px JPEG) - a
        // single buffered download is simpler and more portable than
        // piping.
        const [bytes] = await bucket.file(`share/${salt}/${file}`).download();
        return res.end(bytes);
      }
    } catch (_) {
      // fall through to the Firestore fallback
    }

    // 2. Firestore fallback - the vendor's own photoBase64.
    const bytes = db ? await photoFromFirestore(db, salt, kind, docId) : null;
    if (!bytes || bytes.length === 0) return notFound(res);
    res.statusCode = 200;
    res.setHeader('Content-Type', 'image/jpeg');
    // Shorter TTL than Storage objects: this content can change with
    // the product document while the salt stays the same.
    res.setHeader('Cache-Control', 'public, max-age=86400');
    return res.end(bytes);
  };
}

module.exports = { makeCatalogPhotoHandler, photoFromFirestore };
