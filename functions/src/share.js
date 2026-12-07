'use strict';

// Share-link business logic. Every function takes its dependencies
// ({db, bucket, now}) as arguments so the logic is unit-testable
// against an in-memory fake without any Firebase SDK.

const tokens = require('./tokens');

const LINK_TTL_MS = 24 * 60 * 60 * 1000; // links live 24 hours
const MAX_PRODUCTS_PUBLISHED = 500;

// sharp is optional at TEST time; in production (Blaze + Node 20) it is
// always installed. When unavailable the already-downscaled JPEG from
// the product document is uploaded unchanged - still never a base64
// string in the catalog response.
let sharp = null;
try {
  sharp = require('sharp'); // eslint-disable-line import/no-unresolved
} catch (_) {
  sharp = null;
}

async function makeThumbnail(base64) {
  const buf = Buffer.from(String(base64), 'base64');
  if (sharp) {
    try {
      return await sharp(buf)
        .resize(320, 320, { fit: 'inside', withoutEnlargement: true })
        .jpeg({ quality: 60 })
        .toBuffer();
    } catch (_) {
      return buf;
    }
  }
  return buf;
}

/// Publishes small thumbnails to Storage under an unguessable path:
///   share/{salt}/{kind}_{docId}.jpg
/// One bad photo must never fail the whole link: failures are skipped.
async function publishPhotos(bucket, salt, photos) {
  for (const photo of photos) {
    try {
      const bytes = await makeThumbnail(photo.base64);
      await bucket.file(`share/${salt}/${photo.kind}_${photo.id}.jpg`)
        .save(bytes, { contentType: 'image/jpeg', resumable: false });
    } catch (_) {
      // Skip this one photo; the catalog simply renders without it.
    }
  }
}

function storageUrl(bucketName, salt, kind, id) {
  const objectPath = encodeURIComponent(`share/${salt}/${kind}_${id}.jpg`);
  return `https://firebasestorage.googleapis.com/v0/b/${bucketName}/o/${objectPath}?alt=media`;
}

/// Creates a new share link for a vendor. Requires the caller's
/// subscription to be verified (checked by the callable wrapper).
/// Returns {token, linkId, expiresAtMs} - the raw token goes ONLY to
/// the vendor's app, Firestore stores only tokenHash.
async function createLink({ db, bucket, uid, now }) {
  const token = tokens.generateShareToken();
  const salt = tokens.generateSalt();
  const linkId = tokens.generateLinkId();

  // Publish thumbnails BEFORE the link doc exists: a link that is
  // handed out always has its photos ready.
  const [cats, subs, prods] = await Promise.all([
    db.collection(`vendors/${uid}/categories`).where('deleted', '==', false).limit(200).get(),
    db.collection(`vendors/${uid}/subcategories`).where('deleted', '==', false).limit(300).get(),
    db.collection(`vendors/${uid}/products`).where('deleted', '==', false).limit(MAX_PRODUCTS_PUBLISHED).get(),
  ]);

  const photos = [];
  for (const d of cats.docs || []) {
    if (d.data().photoBase64) photos.push({ kind: 'cat', id: d.id, base64: d.data().photoBase64 });
  }
  for (const d of subs.docs || []) {
    if (d.data().photoBase64) photos.push({ kind: 'sub', id: d.id, base64: d.data().photoBase64 });
  }
  for (const d of prods.docs || []) {
    if (d.data().photoBase64) photos.push({ kind: 'prod', id: d.id, base64: d.data().photoBase64 });
  }
  await publishPhotos(bucket, salt, photos);

  const doc = {
    salt,
    tokenHash: tokens.hashToken(token),
    createdAt: now,
    expiresAt: now + LINK_TTL_MS,
    revokedAt: null,
    orderCount: 0,
  };
  await db.doc(`vendors/${uid}/shareLinks/${linkId}`).set(doc);
  return { token, linkId, expiresAtMs: doc.expiresAt };
}

/// Revokes a link. Only the owner may revoke (enforced by the callable
/// wrapper + the path check here).
///
/// Revocation is IMMEDIATE and must never fail because of Storage: the
/// link is marked revoked first (customers get 410 from that instant),
/// then the share/{salt}/ thumbnails are deleted best-effort. If the
/// delete throws, the hourly cleanupShareStorage sweep still catches the
/// files later, so nothing is orphaned.
async function revokeLink({ db, bucket, uid, linkId, now }) {
  const ref = db.doc(`vendors/${uid}/shareLinks/${linkId}`);
  const snap = await ref.get();
  if (!snap.exists) {
    const err = new Error('Link not found');
    err.code = 'not-found';
    throw err;
  }
  const data = snap.data();
  if (data.revokedAt == null) {
    await ref.update({ revokedAt: now });
  }
  // Best-effort immediate deletion (the salt exists even for an already-
  // revoked link, so a second revoke call also retries the cleanup).
  if (bucket && typeof data.salt === 'string' && data.salt) {
    await deleteShareFiles(bucket, data.salt);
  }
  return true;
}

/// Deletes every object under share/{salt}/ (the unguessable per-link
/// folder created by publishPhotos). Per-file failures are skipped:
/// one undeletable object must not block the rest of the cleanup.
async function deleteShareFiles(bucket, salt) {
  const prefix = `share/${salt}/`;
  const snap = await bucket.getFiles({ prefix });
  const files = (snap && snap[0]) || [];
  for (const f of files) {
    try {
      await f.delete();
    } catch (_) {
      // Skip; the next hourly sweep retries the whole folder.
    }
  }
  return files.length;
}

/// Hourly Storage sweep for EXPIRED links. The immediate cleanup happens
/// in revokeLink (revoked links never reach this sweep - Firestore range
/// queries cannot compare against null, so there is no cheap "revokedAt
/// != null" index query); this sweep is the safety net for links that
/// simply expired and for revoke-time deletions that failed.
///
/// GRACE_MS: a freshly expired link keeps its files for one more hour.
/// getCatalog already answers 410 from the exact expiry instant, so no
/// customer can browse; the grace only avoids racing photo fetches that
/// started seconds before expiry, and keeps the sweep idempotent.
const STORAGE_GRACE_MS = 60 * 60 * 1000;

async function cleanupExpiredShareStorage({ db, bucket, now }) {
  const cutoff = now - STORAGE_GRACE_MS;
  const snap = await db.collectionGroup('shareLinks')
    .where('expiresAt', '<=', cutoff)
    .get();

  let cleaned = 0;
  for (const d of snap.docs || []) {
    const data = d.data() || {};
    // Idempotency marker: after a successful sweep the link doc records
    // storageCleanedAt, so later runs (and any other vendor's hourly
    // sweep) skip the folder without a Storage round-trip.
    if (data.storageCleanedAt != null) continue;
    if (typeof data.salt !== 'string' || !data.salt) continue;
    try {
      await deleteShareFiles(bucket, data.salt);
      await d.ref.update({ storageCleanedAt: now });
      cleaned++;
    } catch (_) {
      // One bad link must not block the sweep; retried next hour.
    }
  }
  return { scanned: (snap.docs || []).length, cleaned };
}

/// Resolves a raw token to its link document (collection-group query
/// on tokenHash - a single-field index, auto-created). Returns
/// {uid, linkId, data} or null.
async function findLinkByToken(db, token) {
  const snap = await db.collectionGroup('shareLinks')
    .where('tokenHash', '==', tokens.hashToken(token))
    .limit(1)
    .get();
  for (const d of snap.docs || []) {
    // Path: vendors/{uid}/shareLinks/{linkId}
    // (Admin SDK: d.ref.path; the test fake provides the same shape.)
    const refPath = (d.ref && d.ref.path) || '';
    const parts = refPath.split('/');
    if (parts.length === 4 && parts[2] === 'shareLinks') {
      return { uid: parts[1], linkId: parts[3], data: d.data() };
    }
  }
  return null;
}

/// 'active' | 'expired' | 'revoked' - the REAL expiry check, always
/// done here (never by a client clock or a TTL policy alone).
function linkState(data, now) {
  if (data == null) return 'expired';
  if (data.revokedAt != null) return 'revoked';
  if (typeof data.expiresAt === 'number' && data.expiresAt <= now) return 'expired';
  return 'active';
}

function linkError(state) {
  if (state === 'revoked') {
    const err = new Error('This link has been revoked.');
    err.httpStatus = 410;
    err.code = 'link-revoked';
    return err;
  }
  const err = new Error('This link has expired.');
  err.httpStatus = 410;
  err.code = 'link-expired';
  return err;
}

/// Builds the PUBLIC catalog for an ACTIVE link: only public fields
/// (no photoBase64 in the response, no cost/stock internals beyond
/// what the app catalog itself shows). Photos come as Storage URLs.
async function buildCatalog({ db, bucketName, uid, link }) {
  const [accountSnap, cats, subs, prods] = await Promise.all([
    db.doc(`vendors/${uid}/account/main`).get(),
    db.collection(`vendors/${uid}/categories`).where('deleted', '==', false).limit(200).get(),
    db.collection(`vendors/${uid}/subcategories`).where('deleted', '==', false).limit(300).get(),
    db.collection(`vendors/${uid}/products`).where('deleted', '==', false).limit(MAX_PRODUCTS_PUBLISHED).get(),
  ]);

  const account = accountSnap.exists ? accountSnap.data() : {};
  const salt = link.data.salt;

  return {
    business: {
      name: String(account.name || ''),
      city: String(account.city || ''),
    },
    expiresAt: link.data.expiresAt,
    categories: (cats.docs || []).map((d) => ({
      id: d.id,
      name: String(d.data().name || ''),
      photoUrl: d.data().photoBase64
        ? storageUrl(bucketName, salt, 'cat', d.id) : null,
    })),
    subcategories: (subs.docs || []).map((d) => ({
      id: d.id,
      categoryId: String(d.data().categoryId || ''),
      name: String(d.data().name || ''),
      photoUrl: d.data().photoBase64
        ? storageUrl(bucketName, salt, 'sub', d.id) : null,
    })),
    products: (prods.docs || []).map((d) => ({
      id: d.id,
      subcategoryId: String(d.data().subcategoryId || ''),
      name: String(d.data().name || ''),
      rate: Number(d.data().rate) || 0,
      sizes: Array.isArray(d.data().sizes) ? d.data().sizes : [],
      variants: Array.isArray(d.data().variants) ? d.data().variants : [],
      variantQty: d.data().variantQty && typeof d.data().variantQty === 'object'
        ? d.data().variantQty : {},
      stockOutVariants: Array.isArray(d.data().stockOutVariants)
        ? d.data().stockOutVariants : [],
      stockOut: d.data().stockOut === true,
      photoUrl: d.data().photoBase64
        ? storageUrl(bucketName, salt, 'prod', d.id) : null,
    })),
  };
}

module.exports = {
  LINK_TTL_MS,
  STORAGE_GRACE_MS,
  createLink,
  revokeLink,
  deleteShareFiles,
  cleanupExpiredShareStorage,
  findLinkByToken,
  linkState,
  linkError,
  buildCatalog,
};
