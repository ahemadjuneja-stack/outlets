'use strict';

// Share-link business logic - SINGLE-LINK MODEL (v2).
//
// Every vendor has EXACTLY ONE active catalog link, stored at the fixed
// path vendors/{uid}/shareLink/main. There is no per-customer link and
// NO EXPIRY anywhere: a link works until the vendor revokes it (or
// regenerates it, which first revokes the old one).
//
// Why the raw token is stored in the link document: the vendor must be
// able to re-read their own link URL from any device (single-link reuse).
// The document is owner-only readable (firestore.rules); the PUBLIC
// lookup index shareTokens/{sha256(token)} still stores no raw secret -
// a customer URL can only be guessed by knowing the token itself.
//
// Root-cause fix for "No connection, could not reach the catalog": the
// old token lookup ran a collectionGroup('shareLinks') query that needs
// a collection-group index (FAILED_PRECONDITION code 9 on the live
// project). The v2 lookup is TWO PLAIN GETs (shareTokens/{hash} ->
// vendors/{uid}/shareLink/main) - no query, no index, nothing to break.
//
// Every function takes its dependencies ({db, bucket, now}) as arguments
// so the logic is unit-testable against an in-memory fake without any
// Firebase SDK.

const tokens = require('./tokens');

const MAX_PRODUCTS_PUBLISHED = 500;
const TOKEN_MAX_LEN = 120;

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
        .resize(800, 800, { fit: 'inside', withoutEnlargement: true })
        .jpeg({ quality: 82 })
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

/// Builds the public URL slug from the vendor's business name:
/// "Bansri Novelty" -> "bansri-novelty". Lowercase ASCII [a-z0-9] only,
/// hyphen-joined, capped at 40 chars; falls back to "outlet" so the URL
/// is ALWAYS professional-looking even with an empty/emoji name.
function slugifyBusinessName(name) {
  const s = String(name || '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 40)
    .replace(/-+$/g, '');
  return s || 'outlet';
}

/// The full customer token: "<shop-slug>-<32 hex chars>". The whole
/// string IS the token (its SHA-256 is the lookup key), so the customer
/// page and the server need no parsing and the URL reads like
///   https://<host>/c/bansri-novelty-3f9c1e77...
function buildToken(slug) {
  return `${slugifyBusinessName(slug)}-${tokens.generateShareToken()}`;
}

/// Collects every public photo (category / subcategory / product) of a
/// vendor for thumbnail publishing.
async function collectPhotos(db, uid) {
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
  return photos;
}

/// Returns the vendor's SINGLE share-link document snapshot
/// (vendors/{uid}/shareLink/main), or null.
async function getLinkDoc(db, uid) {
  const snap = await db.doc(`vendors/${uid}/shareLink/main`).get();
  return snap.exists ? snap : null;
}

/// Creates the vendor's single catalog link - or REUSES the active one.
///
/// Semantics (v2):
///   - No active link  -> create one (publish thumbnails first).
///   - Active link and !regenerate -> REUSE it (same URL). If a previous
///     sweep cleared its thumbnails (storageCleanedAt marker), they are
///     re-published under the SAME salt first.
///   - Active link and regenerate == true -> revoke semantics first
///     (old token index deleted, old share/{salt}/ folder deleted), then
///     a fresh link is created. This is the app's "Create new link".
///   - A revoked (inactive) link is always replaced by a fresh one.
///
/// Returns {token, slug, createdAt, reused, revokedAt}.
async function createOrGetLink({ db, bucket, uid, now, regenerate = false }) {
  const t = typeof now === 'function' ? now() : (now || 0);
  const existing = await getLinkDoc(db, uid);
  const data = existing ? existing.data() : null;

  // REUSE: an active link stays THE link unless regenerate is requested.
  if (data && data.revokedAt == null && !regenerate) {
    if (data.storageCleanedAt != null && bucket) {
      // Thumbnails were swept earlier - rebuild them under the same salt
      // so photo URLs in the catalog resolve again, then clear the
      // marker so later calls take the fast path.
      const photos = await collectPhotos(db, uid);
      await publishPhotos(bucket, data.salt, photos);
      await existing.ref.update({ storageCleanedAt: null });
    }
    return {
      token: data.token,
      slug: data.slug || '',
      createdAt: data.createdAt,
      reused: true,
      revokedAt: null,
    };
  }

  // REPLACE (fresh create / regenerate-after-revoke / explicit regenerate):
  // the old artifacts must disappear FIRST so no stale token keeps
  // working after the new one exists.
  if (data) {
    if (typeof data.tokenHash === 'string' && data.tokenHash) {
      try { await db.doc(`shareTokens/${data.tokenHash}`).delete(); } catch (_) {}
    }
    if (bucket && typeof data.salt === 'string' && data.salt) {
      await deleteShareFiles(bucket, data.salt);
    }
  }

  const accountSnap = await db.doc(`vendors/${uid}/account/main`).get();
  const businessName = accountSnap.exists ? String(accountSnap.data().name || '') : '';
  const slug = slugifyBusinessName(businessName);
  const token = buildToken(slug);
  const tokenHash = tokens.hashToken(token);
  const salt = tokens.generateSalt();

  // Publish thumbnails BEFORE the link doc exists: a link that is
  // handed out always has its photos ready.
  const photos = await collectPhotos(db, uid);
  await publishPhotos(bucket, salt, photos);

  const doc = {
    slug,
    token,
    tokenHash,
    salt,
    createdAt: t,
    revokedAt: null,
    // Kept from the previous link (lifetime orders placed via catalog).
    orderCount: (data && data.orderCount) || 0,
    storageCleanedAt: null,
  };
  await db.doc(`vendors/${uid}/shareLink/main`).set(doc);
  // Public lookup index: hash -> uid. TWO GETs resolve a customer URL;
  // no collection-group query, no index, nothing to break.
  await db.doc(`shareTokens/${tokenHash}`).set({ uid, createdAt: t });
  return {
    token,
    slug,
    createdAt: t,
    reused: false,
    revokedAt: null,
  };
}

/// Revokes the vendor's single link IMMEDIATELY. Customers then get a
/// clear HTTP 410 "link revoked" page (the token index entry STAYS so
/// the lookup resolves and linkState reports the revoke - unlike a 404
/// "not found" this tells the customer WHY). The share/{salt}/
/// thumbnails are deleted best-effort; a failed deletion is queued in
/// shareCleanupQueue/{salt} and retried by the hourly sweep.
/// Idempotent: a second revoke retries the cleanup.
async function revokeLink({ db, bucket, uid, now }) {
  const t = typeof now === 'function' ? now() : (now || 0);
  const existing = await getLinkDoc(db, uid);
  if (!existing) {
    const err = new Error('Link not found');
    err.code = 'not-found';
    throw err;
  }
  const data = existing.data();
  if (data.revokedAt == null) {
    await existing.ref.update({ revokedAt: t });
  }
  let storageDeleted = true;
  if (bucket && typeof data.salt === 'string' && data.salt) {
    try {
      await deleteShareFiles(bucket, data.salt);
      await existing.ref.update({ storageCleanedAt: t });
    } catch (_) {
      storageDeleted = false;
      // Queue for the hourly sweep (idempotent - the sweep deletes the
      // queue doc after a successful cleanup).
      try {
        await db.doc(`shareCleanupQueue/${data.salt}`).set({
          uid, salt: data.salt, queuedAt: t,
        });
      } catch (_) {}
    }
  }
  return { ok: true, storageDeleted };
}

/// Deletes every object under share/{salt}/ (the unguessable per-link
/// folder created by publishPhotos). One undeletable object must not
/// block the others - per-file failures are skipped - BUT the function
/// THROWS at the end when anything failed, so callers can queue a
/// retry (revokeLink -> shareCleanupQueue, hourly sweep). A silent
/// "success" that left files behind would orphan them forever.
async function deleteShareFiles(bucket, salt) {
  const prefix = `share/${salt}/`;
  const snap = await bucket.getFiles({ prefix });
  const files = (snap && snap[0]) || [];
  let failures = 0;
  for (const f of files) {
    try {
      await f.delete();
    } catch (_) {
      failures++;
    }
  }
  if (failures > 0) {
    const err = new Error(`${failures} of ${files.length} file(s) could not be deleted`);
    err.code = 'storage-partial-failure';
    throw err;
  }
  return files.length;
}

/// Hourly Storage sweep. v2 semantics: a revoke deletes its own folder
/// immediately; when THAT fails the salt lands in shareCleanupQueue and
/// this sweep retries it. A plain collection get - no composite index,
/// nothing to break (the old expiry sweep needed a collection-group
/// index that the live project never had).
async function cleanupShareStorage({ db, bucket, now }) {
  const t = typeof now === 'function' ? now() : (now || 0);
  const snap = await db.collection('shareCleanupQueue').get();
  let cleaned = 0;
  for (const d of snap.docs || []) {
    const data = d.data() || {};
    if (typeof data.salt !== 'string' || !data.salt) {
      try { await d.ref.delete(); } catch (_) {}
      continue;
    }
    try {
      await deleteShareFiles(bucket, data.salt);
      // Marker on the link doc (when it still exists - a deleted vendor
      // must never keep the queue entry alive forever).
      if (typeof data.uid === 'string' && data.uid) {
        try {
          await db.doc(`vendors/${data.uid}/shareLink/main`)
            .update({ storageCleanedAt: t });
        } catch (_) {}
      }
      await d.ref.delete();
      cleaned++;
    } catch (_) {
      // One bad entry must not block the sweep; retried next hour.
    }
  }
  return { scanned: (snap.docs || []).length, cleaned };
}

/// Resolves a raw customer token to the vendor's single link document.
/// TWO PLAIN GETs - the root-cause fix for the old collectionGroup
/// lookup (FAILED_PRECONDITION code 9 on the live project). Returns
/// {uid, linkId, data} or null.
///
/// The shareTokens doc is the unguessable index ({sha256(token)} -> uid);
/// the link doc's tokenHash is verified again so a stale/foreign index
/// row can never point at the wrong vendor's catalog.
async function findLinkByToken(db, token) {
  const tokenStr = String(token || '');
  if (!tokenStr || tokenStr.length > TOKEN_MAX_LEN) return null;
  const hash = tokens.hashToken(tokenStr);
  const idx = await db.doc(`shareTokens/${hash}`).get();
  if (!idx.exists) return null;
  const uid = idx.data().uid;
  if (typeof uid !== 'string' || !uid) return null;
  const link = await db.doc(`vendors/${uid}/shareLink/main`).get();
  if (!link.exists) return null;
  const data = link.data();
  if (data.tokenHash !== hash) return null;
  return { uid, linkId: 'main', data };
}

/// 'active' | 'revoked' - the ONLY invalidation is a revoke. There is
/// NO expiry anywhere in v2: the link works until the vendor revokes it.
function linkState(data, now) {
  if (data == null) return 'revoked';
  if (data.revokedAt != null) return 'revoked';
  return 'active';
}

function linkError(state) {
  const err = new Error('This link has been revoked by the vendor.');
  err.httpStatus = 410;
  err.code = 'link-revoked';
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

/// The first available photo URL for a link's Open Graph preview
/// (WhatsApp / chat apps show it as the link thumbnail). Returns null
/// when the vendor has no category photo.
function ogImageFor(catalog, bucketName, link) {
  const salt = link.data.salt;
  for (const c of catalog.categories || []) {
    if (c.photoUrl) return c.photoUrl;
  }
  void bucketName; void salt;
  return null;
}

module.exports = {
  MAX_PRODUCTS_PUBLISHED,
  TOKEN_MAX_LEN,
  createOrGetLink,
  revokeLink,
  deleteShareFiles,
  cleanupShareStorage,
  findLinkByToken,
  linkState,
  linkError,
  buildCatalog,
  slugifyBusinessName,
  buildToken,
  ogImageFor,
  publishPhotos,
  collectPhotos,
};
