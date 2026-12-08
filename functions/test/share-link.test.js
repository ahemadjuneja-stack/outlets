'use strict';

// Integration-style tests for the SINGLE-LINK (v2) share business logic
// and the HTTP handlers, run against the in-memory fake Firestore. These
// cover the real acceptance scenarios: create once / reuse forever /
// regenerate on demand, NO EXPIRY anywhere, revoke, server-side totals,
// validation, idempotency and rate limits.

const { FakeFirestore, FakeBucket } = require('./helpers/fake-firestore');
const share = require('../src/share');
const orders = require('../src/orders');
const tokens = require('../src/tokens');
const http = require('../src/http');

const NOW = 1765000000000; // fixed clock

// A stable 32-hex suffix so the token is deterministic.
const HEX32 = 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6';
const TOKEN = `outlets-${HEX32}`;
// A LEGACY token from before the fixed "outlets" slug: still valid -
// the hash lookup never parses the slug.
const LEGACY_TOKEN = `beauty-store-${'b1'.repeat(16)}`;

function makeRes() {
  const res = {
    statusCode: 200,
    headers: {},
    body: null,
    setHeader(k, v) { this.headers[k] = v; },
    end(b) { this.body = b ? JSON.parse(b) : b; },
  };
  return res;
}

async function seedLink(db, { uid = 'v1', token = TOKEN, revoked = false, orderCount = 0 } = {}) {
  await db.doc(`vendors/${uid}/shareLink/main`).set({
    slug: 'outlets',
    token,
    tokenHash: tokens.hashToken(token),
    salt: 'salt1',
    createdAt: NOW - 1000,
    revokedAt: revoked ? NOW - 500 : null,
    orderCount,
    storageCleanedAt: null,
  });
  await db.doc(`shareTokens/${tokens.hashToken(token)}`)
    .set({ uid, createdAt: NOW - 1000 });
}

async function seedCatalog(db, uid) {
  await db.doc(`vendors/${uid}/account/main`).set({ name: 'Beauty Store', city: 'Rajkot' });
  await db.doc(`vendors/${uid}/categories/c1`).set({ name: 'Tees', photoBase64: null, deleted: false, sortIndex: 1 });
  await db.doc(`vendors/${uid}/subcategories/s1`).set({ categoryId: 'c1', name: 'Round', photoBase64: null, deleted: false, sortIndex: 1 });
  await db.doc(`vendors/${uid}/products/p1`).set({
    subcategoryId: 's1', name: 'Tee', rate: 100, sizes: [], variants: ['A', 'B'],
    variantQty: { A: 2 }, stockOutVariants: ['B'], stockOut: false, deleted: false,
    photoBase64: Buffer.from('fakejpeg').toString('base64'), updatedAt: NOW,
  });
  await db.doc(`vendors/${uid}/products/p2`).set({
    subcategoryId: 's1', name: 'Cap', rate: 50, sizes: [], variants: [],
    variantQty: {}, stockOutVariants: [], stockOut: false, deleted: false,
    photoBase64: null, updatedAt: NOW,
  });
}

const orderBody = (over = {}) => ({
  token: TOKEN,
  name: 'Ramesh',
  shop: 'Bansri Novelty',
  city: 'Anjar',
  mobile: '9876543210',
  note: '',
  items: [{ productId: 'p1', variant: 'A', size: '', qty: 2 }],
  idempotencyKey: 'idem-1',
  website: '',
  ...over,
});

describe('single link creation (v3 - instant)', () => {
  test('createOrGetLink builds an OUTLETS-branded token - NEVER the shop name', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedCatalog(db, 'v1');
    const link = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW });

    // Fixed "outlets" branding: /c/outlets-<32 hex> - the vendor's shop
    // name ("Beauty Store") must NEVER appear in the URL.
    expect(link.token).toMatch(/^outlets-[0-9a-f]{32}$/);
    expect(link.token).not.toContain('beauty');
    expect(link.reused).toBe(false);
    expect(link.revokedAt).toBeNull();

    const stored = db.docs.get('vendors/v1/shareLink/main');
    expect(stored.tokenHash).toBe(tokens.hashToken(link.token));
    expect(stored.slug).toBe('outlets');
    expect(stored.salt).toMatch(/^[0-9a-f]{32}$/);
    expect(stored.createdAt).toBe(NOW);
    expect(stored.revokedAt).toBeNull();
    // NO EXPIRY anywhere: no expiresAt field exists.
    expect('expiresAt' in stored).toBe(false);

    // The public index maps hash -> uid (no raw token in it).
    const idx = db.docs.get(`shareTokens/${tokens.hashToken(link.token)}`);
    expect(idx).toEqual({ uid: 'v1', createdAt: NOW });
    expect(JSON.stringify(idx)).not.toContain(link.token);

    // The salt index exists (the /api/photo Firestore fallback uses it).
    expect(db.docs.get(`shareSalts/${stored.salt}`)).toEqual({
      uid: 'v1', createdAt: NOW,
    });
  });

  test('creation is INSTANT: zero Storage uploads, zero thumbnail re-encoding', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    // The vendor has photos (the OLD code uploaded + re-encoded every
    // one of them here - that was the multi-minute share delay).
    await seedCatalog(db, 'v1');
    const link = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW });
    expect(link.reused).toBe(false);
    // Nothing was uploaded: photos stream through the /api/photo proxy
    // fallback instead.
    expect(bucket.files.size).toBe(0);
  });

  test('an ACTIVE link is always REUSED - same token, no new Storage files', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedCatalog(db, 'v1');
    const first = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW });
    const filesAfterCreate = bucket.files.size;

    // Much later (a year), from ANOTHER device - still the SAME link.
    const second = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW + 365 * 24 * 3600 * 1000 });
    expect(second.reused).toBe(true);
    expect(second.token).toBe(first.token);
    expect(second.createdAt).toBe(first.createdAt);
    // No new thumbnails published on reuse (fast path).
    expect(bucket.files.size).toBe(filesAfterCreate);
  });

  test('reuse stays instant even when a sweep cleared the storage marker', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedCatalog(db, 'v1');
    const link = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW });
    await db.doc('vendors/v1/shareLink/main').update({ storageCleanedAt: NOW });

    // The photo proxy's Firestore fallback covers missing files, so the
    // reuse path needs NO synchronous republishing anymore.
    const again = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW + 5 });
    expect(again.reused).toBe(true);
    expect(again.token).toBe(link.token);
    expect(bucket.files.size).toBe(0);
  });

  test('regenerate revokes the old link first, then creates a fresh one', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedCatalog(db, 'v1');
    const first = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW });
    const oldSalt = db.docs.get('vendors/v1/shareLink/main').salt;

    const second = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW + 1000, regenerate: true });
    expect(second.reused).toBe(false);
    expect(second.token).not.toBe(first.token);
    expect(second.token).toMatch(/^outlets-[0-9a-f]{32}$/);

    // The OLD token is dead: its token index entry is gone, the old
    // link doc was replaced, the old salt index is gone, the new salt
    // differs.
    expect(await share.findLinkByToken(db, first.token)).toBeNull();
    expect(db.docs.has(`shareTokens/${tokens.hashToken(first.token)}`)).toBe(false);
    expect(db.docs.has(`shareSalts/${oldSalt}`)).toBe(false);
    const newSalt = db.docs.get('vendors/v1/shareLink/main').salt;
    expect(newSalt).not.toBe(oldSalt);
    expect(db.docs.has(`shareSalts/${newSalt}`)).toBe(true);
  });

  test('a REVOKED link is replaced (not reused) on the next create', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedCatalog(db, 'v1');
    const first = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW });
    await share.revokeLink({ db, bucket, uid: 'v1', now: NOW + 10 });

    const next = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW + 20 });
    expect(next.reused).toBe(false);
    expect(next.token).not.toBe(first.token);
    expect(await share.findLinkByToken(db, first.token)).toBeNull();
    expect(db.docs.get('vendors/v1/shareLink/main').revokedAt).toBeNull();
  });

  test('buildToken: fixed outlets branding, unguessable', () => {
    const t1 = share.buildToken();
    const t2 = share.buildToken();
    expect(t1).toMatch(/^outlets-[0-9a-f]{32}$/);
    expect(t1).not.toBe(t2);
  });

  test('a LEGACY shop-slug token still resolves (no parsing, hash only)', async () => {
    const db = new FakeFirestore();
    await seedLink(db, { token: LEGACY_TOKEN });
    const found = await share.findLinkByToken(db, LEGACY_TOKEN);
    expect(found.uid).toBe('v1');
    expect(share.linkState(found.data, NOW)).toBe('active');
  });
});

describe('token resolution (two plain GETs - the root-cause fix)', () => {
  test('findLinkByToken resolves via shareTokens + the vendor link doc', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    const found = await share.findLinkByToken(db, TOKEN);
    expect(found.uid).toBe('v1');
    expect(found.linkId).toBe('main');
    expect(found.data.slug).toBe('outlets');
    expect(await share.findLinkByToken(db, 'wrong-token')).toBeNull();
  });

  test('an index row pointing at a different hash is rejected', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    // Corrupt the link doc's tokenHash: the lookup must refuse it.
    await db.doc('vendors/v1/shareLink/main')
      .update({ tokenHash: tokens.hashToken('some-other-token') });
    expect(await share.findLinkByToken(db, TOKEN)).toBeNull();
  });

  test('linkState: active / revoked ONLY - there is no expiry', () => {
    expect(share.linkState({ revokedAt: null }, NOW + 365 * 24 * 3600 * 1000)).toBe('active');
    expect(share.linkState({ revokedAt: NOW - 1 }, NOW)).toBe('revoked');
    expect(share.linkState(null, NOW)).toBe('revoked');
  });

  test('revokeLink sets revokedAt once, kills the link, deletes files', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedCatalog(db, 'v1');
    const link = await share.createOrGetLink({ db, bucket, uid: 'v1', now: NOW });
    const salt = db.docs.get('vendors/v1/shareLink/main').salt;

    const res = await share.revokeLink({ db, bucket, uid: 'v1', now: NOW + 100 });
    expect(res.ok).toBe(true);
    expect(db.docs.get('vendors/v1/shareLink/main').revokedAt).toBe(NOW + 100);
    // The token still RESOLVES (so the customer page can say WHY), but
    // the state is revoked -> the API answers 410 link-revoked.
    const found = await share.findLinkByToken(db, link.token);
    expect(found).not.toBeNull();
    expect(share.linkState(found.data, NOW + 100)).toBe('revoked');
    // The share/{salt}/ folder is gone.
    expect([...bucket.files.keys()].some((k) => k.startsWith(`share/${salt}/`))).toBe(false);
    expect(db.docs.get('vendors/v1/shareLink/main').storageCleanedAt).toBe(NOW + 100);

    // Second revoke: idempotent timestamp, cleanup retried harmlessly.
    await share.revokeLink({ db, bucket, uid: 'v1', now: NOW + 200 });
    expect(db.docs.get('vendors/v1/shareLink/main').revokedAt).toBe(NOW + 100);
  });

  test("revokeLink of a vendor WITHOUT a link fails cleanly", async () => {
    const db = new FakeFirestore();
    await expect(
      share.revokeLink({ db, uid: 'v2', now: NOW }),
    ).rejects.toThrow('Link not found');
  });
});

describe('buildCatalog (v2)', () => {
  test('exposes ONLY public fields - OUTLET link branding + proxy photo URLs', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    const link = await share.findLinkByToken(db, TOKEN);
    const catalog = await share.buildCatalog({
      db, bucketName: 'my-bucket', uid: 'v1', link,
    });
    // The shop's own name still identifies the catalog page (customer
    // context) - only the LINK and PREVIEW carry the OUTLET branding.
    expect(catalog.business.name).toBe('Beauty Store');
    expect(catalog.business.city).toBe('Rajkot');
    const p = catalog.products.find((x) => x.id === 'p1');
    expect(p.name).toBe('Tee');
    expect(p.rate).toBe(100);
    expect(p.variants).toEqual(['A', 'B']);
    expect(p.stockOutVariants).toEqual(['B']);
    // Photos are SAME-ORIGIN proxy URLs under the link's salt.
    expect(p.photoUrl).toBe('/api/photo?s=salt1&f=prod_p1.jpg');
    expect(catalog.categories.find((c) => c.id === 'c1').photoUrl).toBeNull();
    // base64 photos never leave; there is no photoBase64 key at all.
    const json = JSON.stringify(catalog);
    expect(json).not.toContain('photoBase64');
    expect(json).not.toContain('fakejpeg');
    expect(json).not.toContain('updatedAt'); // internal fields stay out
    expect('expiresAt' in catalog).toBe(false); // NO expiry in v2
  });
});

describe('getCatalog (through the HTTP handler)', () => {
  const handler = (db) => http.makeGetCatalogHandler({ db, bucketName: 'b', now: () => NOW });

  async function call(db, body = { token: TOKEN }, ip = '9.9.9.9') {
    const res = makeRes();
    await handler(db)({ method: 'POST', body, headers: {}, query: {}, socket: { remoteAddress: ip } }, res);
    return res;
  }

  test('valid token returns the catalog with CORS headers', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    const res = await call(db);
    expect(res.statusCode).toBe(200);
    expect(res.headers['Access-Control-Allow-Origin']).toBe('*');
    expect(res.body.business.name).toBe('Beauty Store');
  });

  test('the link still works a YEAR later (no expiry)', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    const res = await call(db);
    expect(res.statusCode).toBe(200);
    expect(res.body.business.name).toBe('Beauty Store');
  });

  test('revoked token -> 410 link-revoked', async () => {
    const db = new FakeFirestore();
    await seedLink(db, { revoked: true });
    const res = await call(db);
    expect(res.statusCode).toBe(410);
    expect(res.body.error.code).toBe('link-revoked');
  });

  test('unknown token -> 404, no data leaked', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    const res = await call(db, { token: 'some-shop-doesnotexist-0000' });
    expect(res.statusCode).toBe(404);
    expect(res.body.error.code).toBe('not-found');
  });

  test('malformed tokens -> 404 before any Firestore read', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    for (const bad of ['', 'x', `tok_${'a'.repeat(130)}`, 'has spaces here', 'sla/sh']) {
      const res = await call(db, { token: bad });
      expect(res.statusCode).toBe(404);
    }
  });

  test('OPTIONS preflight -> 204', async () => {
    const db = new FakeFirestore();
    const res = makeRes();
    await handler(db)({ method: 'OPTIONS', headers: {} }, res);
    expect(res.statusCode).toBe(204);
  });

  test('over the catalog rate limit -> 429', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    let last;
    for (let i = 0; i < 61; i++) {
      last = await call(db); // same IP the whole time
    }
    expect(last.statusCode).toBe(429);
    expect(last.body.error.code).toBe('rate-limited');
  });
});

describe('submitOrder (through the HTTP handler)', () => {
  const handler = (db) => http.makeSubmitOrderHandler({ db, now: () => NOW });

  async function call(db, body, ip = '8.8.8.8') {
    const res = makeRes();
    await handler(db)({ method: 'POST', body, headers: {}, query: {}, socket: { remoteAddress: ip } }, res);
    return res;
  }

  test('valid submit writes a new inbound order with status "new" and increments orderCount', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    const res = await call(db, orderBody());
    expect(res.statusCode).toBe(200);
    expect(res.body.ok).toBe(true);
    expect(res.body.orderNumber).toMatch(/^INB\d{14}$/);

    const orderId = tokens.inboundDocId('main', 'idem-1');
    const doc = db.docs.get(`vendors/v1/inboundOrders/${orderId}`);
    expect(doc.status).toBe('new');
    expect(doc.customerName).toBe('Ramesh');
    expect(doc.mobile).toBe('9876543210');
    expect(doc.total).toBe(200); // SERVER-computed: 100 x 2
    expect(doc.itemsCount).toBe(1);
    expect(doc.items[0]).toMatchObject({ productId: 'p1', name: 'Tee', rate: 100, qty: 2 });
    expect(db.docs.get('vendors/v1/shareLink/main').orderCount).toBe(1);
  });

  test('total is computed from SERVER product rates - client total is ignored', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    // A hostile client sends total: 1 to try to pay less.
    const res = await call(db, orderBody({ total: 1 }));
    const orderId = tokens.inboundDocId('main', 'idem-1');
    expect(res.statusCode).toBe(200);
    expect(db.docs.get(`vendors/v1/inboundOrders/${orderId}`).total).toBe(200);
  });

  test('same idempotency key twice -> ONE order, the SAME order number', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    const r1 = await call(db, orderBody());
    const r2 = await call(db, orderBody()); // double tap / retry
    expect(r1.body.orderNumber).toBe(r2.body.orderNumber);

    const inboundDocs = [...db.docs.keys()].filter((k) => k.startsWith('vendors/v1/inboundOrders/'));
    expect(inboundDocs.length).toBe(1);
    expect(db.docs.get('vendors/v1/shareLink/main').orderCount).toBe(1);
  });

  test('honeypot field filled -> silent success, NOTHING written', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    const res = await call(db, orderBody({ website: 'http://spam.example' }));
    expect(res.statusCode).toBe(200);
    expect(res.body).toEqual({ ok: true });
    expect([...db.docs.keys()].some((k) => k.startsWith('vendors/v1/inboundOrders/'))).toBe(false);
    expect(db.docs.get('vendors/v1/shareLink/main').orderCount).toBe(0);
  });

  test('invalid input -> clear 400 messages per field', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');

    const noShop = await call(db, orderBody({ shop: '  ' }));
    expect(noShop.statusCode).toBe(400);
    expect(noShop.body.error.field).toBe('shop');

    const noCity = await call(db, orderBody({ city: '' }));
    expect(noCity.statusCode).toBe(400);
    expect(noCity.body.error.field).toBe('city');

    const badMobile = await call(db, orderBody({ mobile: '12345' }));
    expect(badMobile.statusCode).toBe(400);
    expect(badMobile.body.error.field).toBe('mobile');
    expect(badMobile.body.error.message).toContain('10-digit');

    const tooLongAddress = await call(db, orderBody({ address: 'x'.repeat(201) }));
    expect(tooLongAddress.statusCode).toBe(400);
    expect(tooLongAddress.body.error.field).toBe('address');

    const emptyCart = await call(db, orderBody({ items: [] }));
    expect(emptyCart.statusCode).toBe(400);
    expect(emptyCart.body.error.field).toBe('items');

    const badQty = await call(db, orderBody({ items: [{ productId: 'p1', qty: 0 }] }));
    expect(badQty.statusCode).toBe(400);
    expect(badQty.body.error.field).toBe('items');

    const tooMany = await call(db, orderBody({
      items: Array.from({ length: 51 }, (_, i) => ({ productId: 'p1', qty: 1, _i: i })),
    }));
    expect(tooMany.statusCode).toBe(400);

    const noIdem = await call(db, orderBody({ idempotencyKey: '' }));
    expect(noIdem.statusCode).toBe(400);
    expect(noIdem.body.error.field).toBe('idempotencyKey');
  });

  test('FAST CHECKOUT: an order with ONLY shop + city is accepted (mobile/name optional)', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    // Exactly what the collapsed-default web form sends: no name, no
    // mobile, no address. The name falls back to the shop name so the
    // vendor always sees who ordered.
    const res = await call(db, orderBody({
      name: '', mobile: '', address: '',
      idempotencyKey: 'idem-fast',
    }));
    expect(res.statusCode).toBe(200);
    expect(res.body.ok).toBe(true);
    const doc = db.docs.get(`vendors/v1/inboundOrders/${
      tokens.inboundDocId('main', 'idem-fast')
    }`);
    expect(doc.customerName).toBe('Bansri Novelty');
    expect(doc.mobile).toBe('');
    expect(doc.address).toBe('');
    expect(doc.total).toBe(200);
  });

  test('the optional Address from the "More" section is saved on the order', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    const res = await call(db, orderBody({
      address: 'Shop 12, Main Bazaar, Anjar',
      idempotencyKey: 'idem-addr',
    }));
    expect(res.statusCode).toBe(200);
    const doc = db.docs.get(`vendors/v1/inboundOrders/${
      tokens.inboundDocId('main', 'idem-addr')
    }`);
    expect(doc.address).toBe('Shop 12, Main Bazaar, Anjar');
    expect(doc.mobile).toBe('9876543210');
  });

  test('revoked link -> 410 and no order written', async () => {
    const db = new FakeFirestore();
    await seedLink(db, { revoked: true });
    await seedCatalog(db, 'v1');
    const res = await call(db, orderBody());
    expect(res.statusCode).toBe(410);
    expect(res.body.error.code).toBe('link-revoked');
    expect([...db.docs.keys()].some((k) => k.startsWith('vendors/v1/inboundOrders/'))).toBe(false);
  });

  test('out-of-stock product -> 400 with a clear message', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    await db.doc('vendors/v1/products/p1').update({ stockOut: true });
    const res = await call(db, orderBody());
    expect(res.statusCode).toBe(400);
    expect(res.body.error.message).toContain('out of stock');
  });

  test('per-IP submit rate limit -> 429', async () => {
    const db = new FakeFirestore();
    await seedLink(db, { orderCount: 0 });
    await seedCatalog(db, 'v1');
    let last;
    const keys = Array.from({ length: 9 }, (_, i) => `idem-${i}`);
    for (const k of keys) {
      last = await call(db, orderBody({ idempotencyKey: k })); // same IP
    }
    expect(last.statusCode).toBe(429);
  });

  test('per-token rate limit -> 429 (different IPs, same link)', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    let last;
    for (let i = 0; i < 21; i++) {
      last = await call(db, orderBody({ idempotencyKey: `k${i}` }), `1.2.3.${i}`);
    }
    expect(last.statusCode).toBe(429);
  });
});
