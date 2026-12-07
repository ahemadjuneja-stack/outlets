'use strict';

// Run with: npm run test:emulator
// (Firestore emulator only; no real Firebase project or credentials needed.)
//
// The payloads below are the EXACT shapes emitted by models.dart
// toRemoteMap() and written by SyncService, so a failure here means a
// real app write would be rejected in production.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertFails,
  assertSucceeds,
} = require('@firebase/rules-unit-testing');
const { serverTimestamp, Timestamp } = require('firebase/firestore');

const PROJECT_ID = 'outlet-rules-test';
const VENDOR = 'vendor-1';
const OTHER = 'vendor-2';
const ADMIN_UID = 'admin-uid';
const ADMIN_EMAIL = 'ahemadjuneja@gmail.com';
const RULES = fs.readFileSync(
  path.join(__dirname, '..', 'firestore.rules'),
  'utf8',
);

let env;

// ---------------------------------------------------------------- helpers

function as(uid, email) {
  return env.authenticatedContext(uid, {
    email,
    email_verified: true,
  });
}

const asUnverified = (uid, email) =>
  env.authenticatedContext(uid, { email, email_verified: false });

const trialAccount = () => {
  const now = Date.now();
  return {
    isActive: true,
    plan: 'trial',
    maxDevices: 2,
    expiryDate: now + 30 * 24 * 3600 * 1000,
    createdAt: now,
    updatedAt: now,
  };
};

// The EXACT batched write AuthProvider._ensureAccountDoc performs for a
// brand-new vendor: trialClaims/{lowercased email} + the trial account doc
// in ONE batch - the rules reject either write alone (getAfter both ways).
function trialBatch(db, uid, email) {
  const now = Date.now();
  const key = email.toLowerCase();
  const batch = db.batch();
  batch.set(db.doc(`trialClaims/${key}`), {
    email: key,
    uid,
    createdAt: now,
  });
  batch.set(db.doc(`vendors/${uid}/account/main`), trialAccount());
  return batch;
}

const owner = () => as(VENDOR, 'vendor1@example.com');
const otherVendor = () => as(OTHER, 'vendor2@example.com');
const admin = () => as(ADMIN_UID, ADMIN_EMAIL);
const anonymous = () => env.unauthenticatedContext();

const own = (p) => `vendors/${VENDOR}/${p}`;
const foreign = (p) => `vendors/${OTHER}/${p}`;

// Verbatim toRemoteMap() shapes (models.dart). `photoBase64: null`
// represents the Dart `null` that SyncService writes when there is no photo.
function categoryDoc(sortIndex = Date.now()) {
  return {
    name: 'Cotton Tees',
    photoBase64: null,
    sortIndex,
    deleted: false,
    updatedAt: Date.now(),
  };
}

function subcategoryDoc(sortIndex = Date.now()) {
  return {
    categoryId: 'cat_1764000000000_ab12cd',
    name: 'Round Neck',
    photoBase64: null,
    sortIndex,
    deleted: false,
    updatedAt: Date.now(),
  };
}

function productDoc(overrides = {}) {
  return {
    subcategoryId: 'sub_1764000000000_ab12cd',
    name: 'Cotton Tee',
    rate: 499.0,
    sizes: [],
    variants: ['Red'],
    variantQty: { Red: 1 },
    stockOutVariants: [],
    photoBase64: null,
    stockOut: false,
    deleted: false,
    updatedAt: Date.now(),
    ...overrides,
  };
}

function orderDoc(overrides = {}) {
  return {
    customerName: 'Sharma Shop',
    shopName: 'Sharma Shop',
    city: '',
    address: '',
    mobile: '',
    note: '',
    status: 'new',
    total: 499.0,
    itemsCount: 1,
    createdAt: Date.now(),
    updatedAt: Date.now(),
    ...overrides,
  };
}

function itemDoc(overrides = {}) {
  return {
    productId: 'prod_1764000000000_ab12cd',
    name: 'Cotton Tee',
    rate: 499.0,
    size: '',
    variant: 'Red',
    qty: 2,
    photoBase64: null,
    ...overrides,
  };
}

// ------------------------------------------------------------------ setup

test.before(async () => {
  env = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: { rules: RULES },
  });
});

test.after(async () => {
  if (env) await env.cleanup();
});

test.beforeEach(async () => {
  await env.clearFirestore();
  // Catalog / order writes now require a verified email and an ACTIVE,
  // unexpired account doc. Seed the standard 30-day trial for vendor-1
  // EXACTLY the way the app does it now (one batched claim + trial write).
  const db = owner().firestore();
  await assertSucceeds(trialBatch(db, VENDOR, 'vendor1@example.com').commit());
});

// ------------------------------------------------------------------ tests

test('1a. category sortIndex = nowMs() is accepted (was capped at 1,000,000)', async () => {
  const now = Date.now();
  assert.ok(now > 1000000); // the value the old rule rejected
  await assertSucceeds(
    owner().firestore().doc(own('categories/c1')).set(categoryDoc(now)),
  );
});

test('1b. subcategory sortIndex = nowMs() is accepted', async () => {
  const now = Date.now();
  await assertSucceeds(
    owner().firestore().doc(own('subcategories/s1')).set(subcategoryDoc(now)),
  );
});

test('1c. sortIndex above maxTs() is still rejected', async () => {
  const future = 4102444800001;
  await assertFails(
    owner().firestore().doc(own('categories/c1')).set(categoryDoc(future)),
  );
  await assertFails(
    owner().firestore().doc(own('subcategories/s1')).set(subcategoryDoc(future)),
  );
});

test('2a. order with empty mobile is accepted (mobile is optional)', async () => {
  await assertSucceeds(
    owner().firestore().doc(own('orders/o1')).set(orderDoc({ mobile: '' })),
  );
});

test('2b. order with missing mobile key is accepted', async () => {
  const d = orderDoc();
  delete d.mobile;
  await assertSucceeds(owner().firestore().doc(own('orders/o1')).set(d));
});

test('2c. order with mobile longer than 20 chars is rejected', async () => {
  await assertFails(
    owner()
      .firestore()
      .doc(own('orders/o1'))
      .set(orderDoc({ mobile: '123456789012345678901' })),
  );
});

test('2d. a real mobile number is still accepted', async () => {
  await assertSucceeds(
    owner()
      .firestore()
      .doc(own('orders/o1'))
      .set(orderDoc({ mobile: '+91 98765 43210' })),
  );
});

test('3a. owner can delete a leftover order line item', async () => {
  const ref = owner().firestore().doc(own('orders/o1/items/i1'));
  await assertSucceeds(ref.set(itemDoc()));
  await assertSucceeds(ref.delete());
});

test('3b. admin can delete a line item', async () => {
  const ref = admin().firestore().doc(own('orders/o1/items/i1'));
  await assertSucceeds(ref.set(itemDoc()));
  await assertSucceeds(ref.delete());
});

test('3c. another vendor cannot delete a line item', async () => {
  await assertSucceeds(
    owner().firestore().doc(own('orders/o1/items/i1')).set(itemDoc()),
  );
  await assertFails(
    otherVendor().firestore().doc(own('orders/o1/items/i1')).delete(),
  );
});

test('3d. owner still CANNOT delete the order document itself', async () => {
  await assertSucceeds(owner().firestore().doc(own('orders/o1')).set(orderDoc()));
  await assertFails(owner().firestore().doc(own('orders/o1')).delete());
  await assertSucceeds(admin().firestore().doc(own('orders/o1')).delete());
});

test('3e. owner CAN hard-delete orders after requesting account deletion', async () => {
  await assertSucceeds(owner().firestore().doc(own('orders/o1')).set(orderDoc()));
  // Without the flag: still blocked.
  await assertFails(owner().firestore().doc(own('orders/o1')).delete());
  // Stamp the explicit deletion flag, then the owner may delete.
  await assertSucceeds(
    owner()
      .firestore()
      .doc(own('account/main'))
      .set({ deletionRequestedAt: Date.now() }, { merge: true }),
  );
  await assertSucceeds(owner().firestore().doc(own('orders/o1')).delete());
  // Another vendor still cannot delete this vendor's data.
  await assertSucceeds(owner().firestore().doc(own('orders/o2')).set(orderDoc()));
  await assertFails(otherVendor().firestore().doc(own('orders/o2')).delete());
});

test('3f. account deletion unlocks catalog hard-deletes for the owner', async () => {
  await assertSucceeds(
    owner().firestore().doc(own('categories/c1')).set(categoryDoc()),
  );
  await assertFails(owner().firestore().doc(own('categories/c1')).delete());
  await assertSucceeds(
    owner()
      .firestore()
      .doc(own('account/main'))
      .set({ deletionRequestedAt: Date.now() }, { merge: true }),
  );
  await assertSucceeds(owner().firestore().doc(own('categories/c1')).delete());
  // The owner can delete the account doc last.
  await assertSucceeds(owner().firestore().doc(own('account/main')).delete());
});

test('4a. cross-vendor reads are denied', async () => {
  await assertSucceeds(
    owner().firestore().doc(own('categories/c1')).set(categoryDoc()),
  );
  await assertSucceeds(owner().firestore().doc(own('orders/o1')).set(orderDoc()));

  await assertFails(otherVendor().firestore().doc(own('categories/c1')).get());
  await assertFails(otherVendor().firestore().doc(own('orders/o1')).get());
  await assertFails(
    otherVendor().firestore().doc(own('orders/o1/items/i1')).get(),
  );
  await assertFails(otherVendor().firestore().doc(own('account/main')).get());
  await assertFails(
    otherVendor().firestore().collection(own('products')).get(),
  );
});

test('4b. cross-vendor writes are denied', async () => {
  await assertFails(
    otherVendor().firestore().doc(own('categories/c1')).set(categoryDoc()),
  );
  await assertFails(
    otherVendor().firestore().doc(own('subcategories/s1')).set(subcategoryDoc()),
  );
  await assertFails(
    otherVendor().firestore().doc(own('products/p1')).set(productDoc()),
  );
  await assertFails(
    otherVendor().firestore().doc(own('orders/o1')).set(orderDoc()),
  );
  await assertFails(
    otherVendor().firestore().doc(own('orders/o1/items/i1')).set(itemDoc()),
  );
  await assertFails(
    otherVendor()
      .firestore()
      .doc(own('account/main'))
      .set({ isActive: true, plan: 'trial' }),
  );
  await assertFails(
    otherVendor().firestore().doc(own('devices/d1')).set({
      platform: 'android',
      lastSeen: Date.now(),
    }),
  );
});

test('4c. unauthenticated access is denied', async () => {
  await assertFails(anonymous().firestore().doc(own('categories/c1')).get());
  await assertFails(
    anonymous().firestore().doc(own('categories/c1')).set(categoryDoc()),
  );
  await assertFails(anonymous().firestore().doc('app_config/current').get());
});

test('4d. unverified admin email does NOT get admin rights', async () => {
  const fakeAdmin = env.authenticatedContext('fake-admin', {
    email: ADMIN_EMAIL,
    email_verified: false,
  });
  await assertFails(
    fakeAdmin.firestore().doc(own('categories/c1')).set(categoryDoc()),
  );
  await assertFails(
    fakeAdmin.firestore().doc(own('orders/o1')).delete(),
  );
});

test('5. verbatim toRemoteMap() payloads are accepted for every entity', async () => {
  const db = owner().firestore();
  await assertSucceeds(db.doc(own('categories/c1')).set(categoryDoc()));
  await assertSucceeds(db.doc(own('subcategories/s1')).set(subcategoryDoc()));
  await assertSucceeds(db.doc(own('products/p1')).set(productDoc()));
  await assertSucceeds(db.doc(own('orders/o1')).set(orderDoc()));
  await assertSucceeds(db.doc(own('orders/o1/items/i1')).set(itemDoc()));
});

test('6a. syncedAt server timestamp is accepted, a forged Timestamp is rejected', async () => {
  const db = owner().firestore();
  await assertSucceeds(
    db
      .doc(own('categories/c1'))
      .set({ ...categoryDoc(), syncedAt: serverTimestamp() }),
  );
  await assertFails(
    db
      .doc(own('categories/c2'))
      .set({ ...categoryDoc(), syncedAt: Timestamp.fromMillis(123) }),
  );
  await assertSucceeds(
    db
      .doc(own('orders/o1'))
      .set({ ...orderDoc(), syncedAt: serverTimestamp() }),
  );
  await assertFails(
    db
      .doc(own('orders/o2'))
      .set({ ...orderDoc(), syncedAt: Timestamp.fromMillis(123) }),
  );
});

test('6b. legacy documents without syncedAt are still accepted', async () => {
  // Existing installs push rows that predate the field - the rules
  // treat a missing syncedAt as valid and the one-time full re-pull
  // picks them up.
  const db = owner().firestore();
  await assertSucceeds(db.doc(own('products/p1')).set(productDoc()));
  await assertSucceeds(
    db.doc(own('orders/o1/items/i1')).set(itemDoc()),
  );
});

test('7. offline device A order reaches device B via the syncedAt cursor', async () => {
  // Both contexts are the SAME vendor (two phones on one account).
  const dbA = owner().firestore();
  const dbB = owner().firestore();

  // B is online first and creates a newer order by CLIENT clock.
  const later = Timestamp.now();
  await assertSucceeds(
    dbB.doc(own('orders/oB')).set({
      ...orderDoc({
        customerName: 'B Shop',
        shopName: 'B Shop',
        createdAt: later.toMillis(),
        updatedAt: later.toMillis(),
      }),
      syncedAt: serverTimestamp(),
    }),
  );
  await assertSucceeds(
    dbB
      .doc(own('orders/oB/items/0'))
      .set({ ...itemDoc(), syncedAt: serverTimestamp() }),
  );

  // B pulls using the SERVER cursor.
  let cursor = 0;
  let snap = await dbB
    .collection(own('orders'))
    .where('syncedAt', '>', Timestamp.fromMillis(cursor))
    .get();
  for (const d of snap.docs) {
    const t = d.data().syncedAt;
    if (t && t.toMillis() > cursor) cursor = t.toMillis();
  }
  assert.ok(cursor > 0, 'B must have a server-time cursor');

  // A was offline and had created an order with an OLDER client clock.
  // Coming online now, it uploads with a NEW server timestamp.
  const oldClient = later.toMillis() - 60 * 60 * 1000;
  await assertSucceeds(
    dbA.doc(own('orders/oA')).set({
      ...orderDoc({
        customerName: 'A Shop',
        shopName: 'A Shop',
        createdAt: oldClient,
        updatedAt: oldClient,
      }),
      syncedAt: serverTimestamp(),
    }),
  );
  await assertSucceeds(
    dbA
      .doc(own('orders/oA/items/0'))
      .set({ ...itemDoc(), syncedAt: serverTimestamp() }),
  );

  // B pulls again from its syncedAt cursor: A's order is newer on the
  // SERVER even though its client updatedAt is older than B's.
  snap = await dbB
    .collection(own('orders'))
    .where('syncedAt', '>', Timestamp.fromMillis(cursor))
    .get();
  assert.ok(
    snap.docs.some((d) => d.id === 'oA'),
    'B must receive A offline order',
  );
});

test('6. other field caps reject out-of-range values', async () => {
  const db = owner().firestore();
  await assertFails(
    db.doc(own('categories/c1')).set(categoryDoc({ name: 'x'.repeat(81) })),
  );
  await assertFails(
    db.doc(own('products/p1')).set(productDoc({ rate: 1000000001 })),
  );
  await assertFails(
    db.doc(own('products/p1')).set(
      productDoc({
        variants: Array.from({ length: 51 }, (_, i) => `v${i}`),
      }),
    ),
  );
  await assertFails(
    db.doc(own('orders/o1/items/i1')).set(itemDoc({ qty: 100001 })),
  );
  await assertFails(
    db.doc(own('orders/o1')).set(orderDoc({ status: 'shipped' })),
  );
});

test('8. writes need a verified email and an active, unexpired account', async () => {
  const db = owner().firestore();
  // Only admin may change isActive / expiryDate; the owner update rule
  // allows profile fields only.
  const acc = admin().firestore().doc('vendors/vendor-1/account/main');
  await assertSucceeds(db.doc(own('categories/c1')).set(categoryDoc()));

  // Inactive account: writes fail, READS still work (offline data kept).
  await assertSucceeds(acc.update({ isActive: false }));
  await assertFails(db.doc(own('categories/c2')).set(categoryDoc()));
  await assertSucceeds(db.doc(own('categories/c1')).get());

  await assertSucceeds(acc.update({ isActive: true }));
  await assertSucceeds(db.doc(own('categories/c3')).set(categoryDoc()));

  // Expired account: order writes fail.
  await assertSucceeds(acc.update({ expiryDate: Date.now() - 1 }));
  await assertFails(db.doc(own('orders/o1')).set(orderDoc()));
  await assertSucceeds(acc.update({ expiryDate: Date.now() + 86400000 }));
  await assertSucceeds(db.doc(own('orders/o1')).set(orderDoc()));

  // Unverified email: no writes even with an active account.
  const unverified = asUnverified(VENDOR, 'vendor1@example.com');
  await assertFails(
    unverified.firestore().doc(own('categories/c4')).set(categoryDoc()),
  );
});

test('9. admin collectionGroup("account") read works, vendors cannot', async () => {
  // vendor-3 registers the same way the app does (batched claim + trial).
  await assertSucceeds(
    trialBatch(
      as('vendor-3', 'vendor3@example.com').firestore(),
      'vendor-3',
      'vendor3@example.com',
    ).commit(),
  );
  await assertSucceeds(admin().firestore().collectionGroup('account').get());
  await assertFails(otherVendor().firestore().collectionGroup('account').get());
});

// ============================ one trial per Google email ============================
// The abuse this block kills: delete the account (and even the whole
// Firebase user), sign back in with the SAME Google email (a fresh uid)
// and mint another free 30-day trial - or unblock an admin-blocked
// vendor the same way.

test('10a. a brand-new vendor gets exactly ONE trial (batched claim + account)', async () => {
  await assertSucceeds(
    trialBatch(
      as('fresh-uid', 'fresh@example.com').firestore(),
      'fresh-uid',
      'fresh@example.com',
    ).commit(),
  );
  // Mixed-case login email: the claim is keyed by the LOWERCASED email,
  // exactly like the app does (email.toLowerCase()).
  await assertSucceeds(
    trialBatch(
      as('case-uid', 'MixedCase@Example.com').firestore(),
      'case-uid',
      'MixedCase@Example.com',
    ).commit(),
  );
});

test('10b. trial doc without the claim (or claim without the trial) is rejected', async () => {
  const db = as('solo-uid', 'solo@example.com').firestore();
  // account/main create alone: denied - the rules require the claim to
  // be minted in the SAME batch (getAfter).
  await assertFails(db.doc('vendors/solo-uid/account/main').set(trialAccount()));
  // claim create alone (no account in the batch, none existing): denied.
  await assertFails(
    db.doc('trialClaims/solo@example.com').set({
      email: 'solo@example.com',
      uid: 'solo-uid',
      createdAt: Date.now(),
    }),
  );
});

test('11. TRIAL RESET DENY: same email + new Firebase user gets NO second trial', async () => {
  const db = owner().firestore();
  // The normal, ALLOWED full deletion first (Play Store requirement).
  await assertSucceeds(db.doc(own('orders/o1')).set(orderDoc()));
  await assertSucceeds(
    db.doc(own('account/main')).set(
      { deletionRequestedAt: Date.now() },
      { merge: true },
    ),
  );
  await assertSucceeds(db.doc(own('orders/o1')).delete());
  await assertSucceeds(db.doc(own('account/main')).delete());

  // The claim SURVIVES the deletion (it is outside vendors/{uid}) and
  // can be READ back by the owner...
  await assertSucceeds(db.doc('trialClaims/vendor1@example.com').get());
  // ...but never updated or deleted - not by the old user...
  await assertFails(db.doc('trialClaims/vendor1@example.com').delete());
  await assertFails(
    db.doc('trialClaims/vendor1@example.com').update({ uid: 'vendor-1-new' }),
  );

  // user.delete() + re-sign-in with the SAME Google email => NEW uid.
  const reborn = as('vendor-1-new', 'vendor1@example.com');
  await assertFails(
    trialBatch(reborn.firestore(), 'vendor-1-new', 'vendor1@example.com').commit(),
  );
  // The SAME-uid reset (delete just the account doc, keep the user) is
  // dead too: the claim already existed before the batch.
  await assertFails(
    trialBatch(owner().firestore(), VENDOR, 'vendor1@example.com').commit(),
  );
});

test('12. BLOCKED RESET DENY: a blocked vendor cannot unblock via delete + re-register', async () => {
  const db = owner().firestore();
  // Admin blocks the vendor.
  await assertSucceeds(
    admin().firestore().doc('vendors/vendor-1/account/main').update({
      isActive: false,
    }),
  );
  // The blocked vendor may still DELETE their own data (Play Store
  // requirement) - including the blocked account doc itself.
  await assertSucceeds(
    db.doc(own('account/main')).set(
      { deletionRequestedAt: Date.now() },
      { merge: true },
    ),
  );
  await assertSucceeds(db.doc(own('account/main')).delete());

  // But re-registering (same email, new uid) mints NO new active trial:
  const reborn = as('vendor-1-new', 'vendor1@example.com');
  await assertFails(
    trialBatch(reborn.firestore(), 'vendor-1-new', 'vendor1@example.com').commit(),
  );
});

test('13. NORMAL DELETE ALLOW: a vendor can still delete their own account fully', async () => {
  const db = owner().firestore();
  await assertSucceeds(db.doc(own('categories/c1')).set(categoryDoc()));
  await assertSucceeds(db.doc(own('orders/o1')).set(orderDoc()));
  await assertSucceeds(db.doc(own('orders/o1/items/i1')).set(itemDoc()));

  // Without the explicit deletion flag nothing is hard-deletable...
  await assertFails(db.doc(own('categories/c1')).delete());
  await assertFails(db.doc(own('orders/o1')).delete());

  // ...with the flag, the owner deletes everything, account/main last.
  await assertSucceeds(
    db.doc(own('account/main')).set(
      { deletionRequestedAt: Date.now() },
      { merge: true },
    ),
  );
  await assertSucceeds(db.doc(own('orders/o1/items/i1')).delete());
  await assertSucceeds(db.doc(own('orders/o1')).delete());
  await assertSucceeds(db.doc(own('categories/c1')).delete());
  await assertSucceeds(db.doc(own('devices/d1')).delete());
  await assertSucceeds(db.doc(own('account/main')).delete());
});

test('14. claim records are private, cross-email writes are denied', async () => {
  const other = otherVendor().firestore();
  // Claiming for SOMEONE ELSE'S email: denied (the claim id must match
  // the writer's own token email).
  await assertFails(
    other.doc('trialClaims/vendor1@example.com').set({
      email: 'vendor1@example.com',
      uid: OTHER,
      createdAt: Date.now(),
    }),
  );
  // The owner reads their own claim; nobody else reads it; admin can.
  await assertSucceeds(
    owner().firestore().doc('trialClaims/vendor1@example.com').get(),
  );
  await assertFails(other.doc('trialClaims/vendor1@example.com').get());
  await assertSucceeds(
    admin().firestore().doc('trialClaims/vendor1@example.com').get(),
  );
});

test('15. OLD VENDORS NOT BLOCKED: existing accounts without a claim keep working (and get backfilled)', async () => {
  // A vendor registered BEFORE the claim rule: account/main exists, no
  // claim doc. Seeded with rules disabled (like production data).
  await env.withSecurityRulesDisabled((ctx) =>
    ctx
      .firestore()
      .doc('vendors/legacy-vendor/account/main')
      .set(trialAccount()),
  );
  const legacy = as('legacy-vendor', 'legacy@example.com');
  const db = legacy.firestore();

  // (a) The new rule does NOT block the existing vendor: normal catalog
  // writes still work exactly as before.
  await assertSucceeds(
    db.doc('vendors/legacy-vendor/categories/c9').set(categoryDoc()),
  );

  // (b) The one-time BACKFILL: creating the claim for an EXISTING account
  // is allowed (a single record write, no new trial is minted by it).
  await assertSucceeds(
    db.doc('trialClaims/legacy@example.com').set({
      email: 'legacy@example.com',
      uid: 'legacy-vendor',
      createdAt: Date.now(),
    }),
  );

  // (c) After the backfill there is no second trial for that email
  // either - delete + re-register is dead for old vendors too.
  await assertFails(
    trialBatch(
      as('legacy-vendor-new', 'legacy@example.com').firestore(),
      'legacy-vendor-new',
      'legacy@example.com',
    ).commit(),
  );
});


// ===================================================================
// The vendor's SINGLE catalog link + inbound orders (customer web)
//
// Documents under shareLink/, shareTokens/, shareCleanupQueue/ and
// inboundOrders/ are created by Cloud Functions ONLY (Admin SDK,
// bypassing rules). Revocation, other-vendor link access and the
// server-side total are enforced in the FUNCTIONS and unit-tested in
// functions/test/*.test.js; these emulator tests cover what the RULES
// enforce: no client create/write for the link, owner-only reads, no
// customer access to the token index / cleanup queue, and the narrow
// status-only update for inbound orders.
// ===================================================================

function shareLinkDoc(overrides = {}) {
  return {
    slug: 'bansri-novelty',
    token: 'bansri-novelty-' + 'a'.repeat(32),
    salt: 'a'.repeat(32),
    tokenHash: 'b'.repeat(64),
    createdAt: Date.now(),
    revokedAt: null, // NO expiresAt - the link does not expire
    orderCount: 0,
    storageCleanedAt: null,
    ...overrides,
  };
}

function inboundDoc(overrides = {}) {
  return {
    orderNumber: 'INB26120711041234',
    customerName: 'Ramesh',
    shopName: 'Novelty Stores',
    city: 'Anjar',
    mobile: '9876543210',
    note: '',
    status: 'new',
    total: 200,
    itemsCount: 1,
    createdAt: Date.now(),
    linkId: 'lnk_1',
    items: [{ productId: 'p1', name: 'Tee', rate: 100, size: '', variant: 'A', qty: 2 }],
    ...overrides,
  };
}

// Seeding bypasses rules the same way the deployed Cloud Functions do.
async function seedWithRulesDisabled(path, data) {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc(path).set(data);
  });
}

test('10a. NO client (not even the owner) can create the share link', async () => {
  await assertFails(
    owner().firestore().doc(own('shareLink/main')).set(shareLinkDoc()),
  );
  await assertFails(
    otherVendor().firestore().doc(foreign('shareLink/main')).set(shareLinkDoc()),
  );
  await assertFails(
    anonymous().firestore().doc(own('shareLink/main')).set(shareLinkDoc()),
  );
});

test('10b. ONLY the owner can READ their single share link', async () => {
  await seedWithRulesDisabled(own('shareLink/main'), shareLinkDoc());
  await assertSucceeds(owner().firestore().doc(own('shareLink/main')).get());
  await assertFails(otherVendor().firestore().doc(own('shareLink/main')).get());
  await assertFails(anonymous().firestore().doc(own('shareLink/main')).get());
  await assertSucceeds(admin().firestore().doc(own('shareLink/main')).get());
});

test('10c. owner CANNOT update or delete the share link (revoke is function-only)', async () => {
  await seedWithRulesDisabled(own('shareLink/main'), shareLinkDoc());
  await assertFails(
    owner().firestore().doc(own('shareLink/main')).update({ revokedAt: Date.now() }),
  );
  await assertFails(owner().firestore().doc(own('shareLink/main')).delete());
});

test('10d. no client can touch a foreign vendor\'s share link', async () => {
  await seedWithRulesDisabled(foreign('shareLink/main'), shareLinkDoc());
  await assertFails(owner().firestore().doc(foreign('shareLink/main')).get());
  await assertFails(
    owner().firestore().doc(foreign('shareLink/main')).update({ revokedAt: 1 }),
  );
});

test('10e. the public token index (shareTokens) is untouchable by ANY client', async () => {
  // The customer resolves their URL through the FUNCTIONS, never by
  // reading Firestore directly - not even a read is allowed here.
  await seedWithRulesDisabled('shareTokens/' + 'b'.repeat(64), { uid: 'vendor1', createdAt: 1 });
  await assertFails(
    anonymous().firestore().doc('shareTokens/' + 'b'.repeat(64)).get(),
  );
  await assertFails(
    owner().firestore().doc('shareTokens/' + 'b'.repeat(64)).get(),
  );
  await assertFails(
    anonymous().firestore().doc('shareTokens/' + 'c'.repeat(64)).set({ uid: 'x' }),
  );
  await assertFails(
    admin().firestore().doc('shareTokens/' + 'c'.repeat(64)).set({ uid: 'x' }),
  );
});

test('10f. the Storage-cleanup queue (shareCleanupQueue) is untouchable by ANY client', async () => {
  await assertFails(
    anonymous().firestore().doc('shareCleanupQueue/salt1').set({ uid: 'x', salt: 'salt1' }),
  );
  await assertFails(
    owner().firestore().doc('shareCleanupQueue/salt1').set({ uid: 'x', salt: 'salt1' }),
  );
  await seedWithRulesDisabled('shareCleanupQueue/salt1', { uid: 'v', salt: 'salt1', queuedAt: 1 });
  await assertFails(
    anonymous().firestore().doc('shareCleanupQueue/salt1').get(),
  );
  await assertFails(
    owner().firestore().doc('shareCleanupQueue/salt1').delete(),
  );
});

test('11a. NO client can create an inbound order (functions only)', async () => {
  await assertFails(
    owner().firestore().doc(own('inboundOrders/inb_1')).set(inboundDoc()),
  );
  await assertFails(
    anonymous().firestore().doc(own('inboundOrders/inb_1')).set(inboundDoc()),
  );
});

test('11b. owner can read inbound orders, others cannot', async () => {
  await seedWithRulesDisabled(own('inboundOrders/inb_1'), inboundDoc());
  await assertSucceeds(owner().firestore().doc(own('inboundOrders/inb_1')).get());
  await assertFails(otherVendor().firestore().doc(own('inboundOrders/inb_1')).get());
  await assertFails(anonymous().firestore().doc(own('inboundOrders/inb_1')).get());
});

test('11c. owner CAN accept an inbound order (status + handledAt only)', async () => {
  await seedWithRulesDisabled(own('inboundOrders/inb_1'), inboundDoc());
  await assertSucceeds(
    owner()
      .firestore()
      .doc(own('inboundOrders/inb_1'))
      .update({ status: 'accepted', handledAt: Date.now() }),
  );
});

test('11d. owner CAN reject an inbound order', async () => {
  await seedWithRulesDisabled(own('inboundOrders/inb_1'), inboundDoc());
  await assertSucceeds(
    owner()
      .firestore()
      .doc(own('inboundOrders/inb_1'))
      .update({ status: 'rejected', handledAt: Date.now() }),
  );
});

test('11e. owner CANNOT change anything but status/handledAt (total is function-set)', async () => {
  await seedWithRulesDisabled(own('inboundOrders/inb_1'), inboundDoc());
  await assertFails(
    owner().firestore().doc(own('inboundOrders/inb_1')).update({ total: 1 }),
  );
  await assertFails(
    owner()
      .firestore()
      .doc(own('inboundOrders/inb_1'))
      .update({ status: 'accepted', customerName: 'forged' }),
  );
  await assertFails(
    owner().firestore().doc(own('inboundOrders/inb_1')).update({ status: 'packed' }),
  );
  await assertFails(owner().firestore().doc(own('inboundOrders/inb_1')).delete());
});

test('12. share rate-limit counters are untouchable by any client', async () => {
  await assertFails(owner().firestore().doc('shareRateLimits/k1').set({ count: 1 }));
  await assertFails(anonymous().firestore().doc('shareRateLimits/k1').set({ count: 1 }));
  await assertFails(
    admin().firestore().doc('shareRateLimits/k1').set({ count: 1, windowStart: 1 }),
  );
});
