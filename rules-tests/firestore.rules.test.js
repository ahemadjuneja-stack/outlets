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
  // unexpired account doc. Seed the standard 30-day trial for vendor-1.
  await owner().firestore().doc('vendors/vendor-1/account/main').set(trialAccount());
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
  await as('vendor-3', 'vendor3@example.com')
    .firestore()
    .doc('vendors/vendor-3/account/main')
    .set(trialAccount());
  await assertSucceeds(admin().firestore().collectionGroup('account').get());
  await assertFails(otherVendor().firestore().collectionGroup('account').get());
});
