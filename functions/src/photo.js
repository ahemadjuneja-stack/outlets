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
// This proxy reads the published share/{salt}/{file} objects through
// the SAME Admin-SDK bucket object that WROTE them (functions bypass
// Storage rules), so every photo that was published with the link is
// guaranteed to be servable:
//   GET /api/photo?s=<32-hex-salt>&f=<kind>_<docId>.jpg
//
// - The salt is the same unguessable 128-bit value that used to sit in
//   the Storage URL - a revoked/regenerated link deletes its folder, so
//   its photos 404 immediately.
// - Strict input validation (no path traversal, no listing).
// - Firebase Hosting caches the response (Cache-Control: public,
//   max-age=7d) - repeat views do not hit the function again.

const SALT_RE = /^[0-9a-f]{32}$/;
const FILE_RE = /^(cat|sub|prod)_[A-Za-z0-9_-]{1,128}\.jpg$/;

function notFound(res) {
  res.statusCode = 404;
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  return res.end('Not found');
}

function makeCatalogPhotoHandler({ bucket }) {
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
    let exists = false;
    try {
      [exists] = await bucket.file(`share/${salt}/${file}`).exists();
    } catch (_) {
      exists = false;
    }
    if (!exists) return notFound(res);
    res.statusCode = 200;
    res.setHeader('Content-Type', 'image/jpeg');
    res.setHeader('Cache-Control', 'public, max-age=604800');
    // Published thumbnails are small (<= ~100 KB, 800px JPEG) - a single
    // buffered download is simpler and more portable than piping.
    const [bytes] = await bucket.file(`share/${salt}/${file}`).download();
    return res.end(bytes);
  };
}

module.exports = { makeCatalogPhotoHandler };
