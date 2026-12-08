'use strict';

// Share-link business logic - SINGLE-LINK MODEL (v3, instant).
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

const TOKEN_MAX_LEN = 120;
const MAX_PRODUCTS_PUBLISHED = 500;

/// Same-origin photo proxy URL (served by the catalogPhoto function
/// through the /api/photo Hosting rewrite - see firebase.json):
///   /api/photo?s=<salt>&f=cat_<id>.jpg
/// WHY a proxy instead of direct Storage URLs: the proxy serves the
/// photo through the Admin-SDK - Storage object first, and when that
/// file is missing it falls back to the vendor's OWN Firestore
/// photoBase64 (see src/photo.js). Photos therefore work regardless of
/// Storage rules / bucket naming and need NO upload work at link
/// creation - which is what makes createOrGetLink instant.
function photoProxyUrl(salt, kind, id) {
  return `/api/photo?s=${salt}&f=${kind}_${id}.jpg`;
}

/// The URL slug is FIXED "outlets" branding - never the vendor's shop
/// name. Links read   https://<host>/c/outlets-3f9c1e77...   and stay
/// professional and consistent for every vendor.
const LINK_SLUG = 'outlets';

/// The full customer token: "outlets-<32 hex chars>". The whole string
/// IS the token (its SHA-256 is the lookup key), so the customer page
/// and the server need no parsing.
function buildToken() {
  return `${LINK_SLUG}-${tokens.generateShareToken()}`;
}

/// Returns the vendor's SINGLE share-link document snapshot
/// (vendors/{uid}/shareLink/main), or null.
async function getLinkDoc(db, uid) {
  const snap = await db.doc(`vendors/${uid}/shareLink/main`).get();
  return snap.exists ? snap : null;
}

/// Creates the vendor's single catalog link - or REUSES the active one.
///
/// Semantics (v3 - INSTANT):
///   - No active link  -> create one IMMEDIATELY (one write + two index
///     writes). NO thumbnail re-encoding and NO Storage uploads happen
///     here anymore: the /api/photo proxy serves every photo straight
///     from the vendor's Firestore photoBase64 when the Storage object
///     is absent, so a brand-new link already renders all photos. This
///     removes the old "several minutes" delay (hundreds of sequential
///     sharp re-encodes + Storage writes) from the share flow.
///   - Active link and !regenerate -> REUSE it (same URL). Always one
///     plain get, nothing else.
///   - Active link and regenerate == true -> revoke semantics first
///     (old token + salt indexes deleted, old share/{salt}/ folder
///     deleted best-effort), then a fresh link is created.
///   - A revoked (inactive) link is always replaced by a fresh one.
///
/// Returns {token, slug, createdAt, reused, revokedAt}.
async function createOrGetLink({ db, bucket, uid, now, regenerate = false }) {
  const t = typeof now === 'function' ? now() : (now || 0);
  const existing = await getLinkDoc(db, uid);
  const data = existing ? existing.data() : null;

  // REUSE: an active link stays THE link unless regenerate is requested.
  // The photo proxy does not depend on any Storage state, so even a
  // sweep-cleaned salt needs no rebuild work here.
  if (data && data.revokedAt == null && !regenerate) {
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
    if (typeof data.salt === 'string' && data.salt) {
      try { await db.doc(`shareSalts/${data.salt}`).delete(); } catch (_) {}
    }
    if (bucket && typeof data.salt === 'string' && data.salt) {
      try {
        await deleteShareFiles(bucket, data.salt);
      } catch (_) {
        // Leftover files are harmless (the new salt never points at
        // them) - never let a Storage hiccup delay or fail the new link.
      }
    }
  }

  const slug = LINK_SLUG;
  const token = buildToken();
  const tokenHash = tokens.hashToken(token);
  const salt = tokens.generateSalt();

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
  // Salt index: salt -> uid. The /api/photo proxy uses it ONLY for the
  // Firestore photo fallback (it re-checks the link doc + salt match +
  // revokedAt before serving anything).
  await db.doc(`shareSalts/${salt}`).set({ uid, createdAt: t });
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
  // Concurrent chunks (16 at a time): a 500-file folder no longer takes
  // 500 sequential round trips.
  let failures = 0;
  const CHUNK = 16;
  for (let i = 0; i < files.length; i += CHUNK) {
    const results = await Promise.all(
      files.slice(i, i + CHUNK).map((f) =>
        f.delete().catch(() => {
          failures++;
        })),
    );
    void results;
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
        ? photoProxyUrl(salt, 'cat', d.id) : null,
    })),
    subcategories: (subs.docs || []).map((d) => ({
      id: d.id,
      categoryId: String(d.data().categoryId || ''),
      name: String(d.data().name || ''),
      photoUrl: d.data().photoBase64
        ? photoProxyUrl(salt, 'sub', d.id) : null,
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
        ? photoProxyUrl(salt, 'prod', d.id) : null,
    })),
  };
}



module.exports = {
  TOKEN_MAX_LEN,
  createOrGetLink,
  revokeLink,
  deleteShareFiles,
  cleanupShareStorage,
  findLinkByToken,
  linkState,
  linkError,
  buildCatalog,
  LINK_SLUG,
  buildToken,
  photoProxyUrl,
};
