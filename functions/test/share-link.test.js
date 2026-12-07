'use strict';

// Integration-style tests for the share-link business logic and the
// HTTP handlers, run against the in-memory fake Firestore. These cover
// the real acceptance scenarios: token expiry, revoke, server-side
// totals, validation, idempotency and rate limits.

const { FakeFirestore, FakeBucket } = require('./helpers/fake-firestore');
const share = require('../src/share');
const orders = require('../src/orders');
const tokens = require('../src/tokens');
const http = require('../src/http');

const NOW = 1765000000000; // fixed clock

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

async function seedLink(db, { uid = 'v1', token = 'tok123', revoked = false, expired = false, orderCount = 0 } = {}) {
  const linkId = 'lnk_1';
  await db.doc(`vendors/${uid}/shareLinks/${linkId}`).set({
    salt: 'salt1',
    tokenHash: tokens.hashToken(token),
    createdAt: NOW - 1000,
    expiresAt: expired ? NOW - 1 : NOW + 12 * 3600 * 1000,
    revokedAt: revoked ? NOW - 500 : null,
    orderCount,
  });
  return linkId;
}

async function seedCatalog(db, uid) {
  await db.doc(`vendors/${uid}/account/main`).set({ name: 'Bansri Novelty', city: 'Anjar' });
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
  token: 'tok123',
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

describe('share links', () => {
  test('createLink stores ONLY the token hash (never the raw token)', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedCatalog(db, 'v1');
    const link = await share.createLink({ db, bucket, uid: 'v1', now: NOW });
    expect(link.token).toMatch(/^[0-9a-f]{32}$/);
    expect(link.expiresAtMs).toBe(NOW + 24 * 3600 * 1000);

    const stored = db.docs.get(`vendors/v1/shareLinks/${link.linkId}`);
    expect(stored.tokenHash).toBe(tokens.hashToken(link.token));
    expect(stored.tokenHash).not.toBe(link.token);
    expect(JSON.stringify(stored)).not.toContain(link.token); // raw token nowhere
    expect(stored.orderCount).toBe(0);
    expect(stored.revokedAt).toBeNull();
  });

  test('createLink publishes thumbnails to an unguessable Storage path', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedCatalog(db, 'v1');
    const link = await share.createLink({ db, bucket, uid: 'v1', now: NOW });
    const key = [...bucket.files.keys()].find((k) => k.includes('prod_p1.jpg'));
    expect(key).toMatch(/^share\/[0-9a-f]{32}\/prod_p1\.jpg$/);
    // p2 has no photo -> nothing published for it.
    expect([...bucket.files.keys()].some((k) => k.includes('prod_p2'))).toBe(false);
  });

  test('findLinkByToken resolves a token across vendors via hash only', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    const found = await share.findLinkByToken(db, 'tok123');
    expect(found.uid).toBe('v1');
    expect(found.linkId).toBe('lnk_1');
    expect(await share.findLinkByToken(db, 'wrong')).toBeNull();
  });

  test('linkState: active / expired / revoked', () => {
    const future = { revokedAt: null, expiresAt: NOW + 1 };
    const past = { revokedAt: null, expiresAt: NOW };
    const revoked = { revokedAt: NOW - 1, expiresAt: NOW + 1 };
    expect(share.linkState(future, NOW)).toBe('active');
    expect(share.linkState(past, NOW)).toBe('expired');
    expect(share.linkState(revoked, NOW)).toBe('revoked');
    expect(share.linkState(null, NOW)).toBe('expired');
  });

  test('revokeLink sets revokedAt once (second revoke is a no-op)', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await share.revokeLink({ db, uid: 'v1', linkId: 'lnk_1', now: NOW });
    const first = db.docs.get('vendors/v1/shareLinks/lnk_1').revokedAt;
    expect(first).toBe(NOW);
    await share.revokeLink({ db, uid: 'v1', linkId: 'lnk_1', now: NOW + 100 });
    expect(db.docs.get('vendors/v1/shareLinks/lnk_1').revokedAt).toBe(first);
  });

  test('revokeLink of ANOTHER vendor\'s link fails', async () => {
    const db = new FakeFirestore();
    await seedLink(db, { uid: 'v1' });
    await expect(
      share.revokeLink({ db, uid: 'v2', linkId: 'lnk_1', now: NOW }),
    ).rejects.toThrow('Link not found');
  });

  test('buildCatalog exposes ONLY public fields', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    const link = await share.findLinkByToken(db, 'tok123');
    const catalog = await share.buildCatalog({
      db, bucketName: 'my-bucket', uid: 'v1', link,
    });
    expect(catalog.business.name).toBe('Bansri Novelty');
    expect(catalog.categories[0].name).toBe('Tees');
    const p = catalog.products.find((x) => x.id === 'p1');
    expect(p.name).toBe('Tee');
    expect(p.rate).toBe(100);
    expect(p.variants).toEqual(['A', 'B']);
    expect(p.stockOutVariants).toEqual(['B']);
    expect(p.photoUrl).toContain('https://firebasestorage.googleapis.com/v0/b/my-bucket/o/');
    expect(p.photoUrl).toContain('alt=media');
    // base64 photos never leave; there is no photoBase64 key at all.
    const json = JSON.stringify(catalog);
    expect(json).not.toContain('photoBase64');
    expect(json).not.toContain('fakejpeg');
    expect(json).not.toContain('updatedAt'); // internal fields stay out
  });
});

describe('getCatalog (through the HTTP handler)', () => {
  const handler = (db) => http.makeGetCatalogHandler({ db, bucketName: 'b', now: () => NOW });

  async function call(db, body = { token: 'tok123' }, ip = '9.9.9.9') {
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
    expect(res.body.business.name).toBe('Bansri Novelty');
  });

  test('expired token -> 410 link-expired', async () => {
    const db = new FakeFirestore();
    await seedLink(db, { expired: true });
    const res = await call(db);
    expect(res.statusCode).toBe(410);
    expect(res.body.error.code).toBe('link-expired');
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
    const res = await call(db, { token: 'nope' });
    expect(res.statusCode).toBe(404);
    expect(res.body.error.code).toBe('not-found');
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

    const orderId = tokens.inboundDocId('lnk_1', 'idem-1');
    const doc = db.docs.get(`vendors/v1/inboundOrders/${orderId}`);
    expect(doc.status).toBe('new');
    expect(doc.customerName).toBe('Ramesh');
    expect(doc.mobile).toBe('9876543210');
    expect(doc.total).toBe(200); // SERVER-computed: 100 x 2
    expect(doc.itemsCount).toBe(1);
    expect(doc.items[0]).toMatchObject({ productId: 'p1', name: 'Tee', rate: 100, qty: 2 });
    expect(db.docs.get('vendors/v1/shareLinks/lnk_1').orderCount).toBe(1);
  });

  test('total is computed from SERVER product rates - client total is ignored', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    // A hostile client sends total: 1 to try to pay less.
    const res = await call(db, orderBody({ total: 1 }));
    const orderId = tokens.inboundDocId('lnk_1', 'idem-1');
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
    expect(db.docs.get('vendors/v1/shareLinks/lnk_1').orderCount).toBe(1);
  });

  test('honeypot field filled -> silent success, NOTHING written', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');
    const res = await call(db, orderBody({ website: 'http://spam.example' }));
    expect(res.statusCode).toBe(200);
    expect(res.body).toEqual({ ok: true });
    expect([...db.docs.keys()].some((k) => k.startsWith('vendors/v1/inboundOrders/'))).toBe(false);
    expect(db.docs.get('vendors/v1/shareLinks/lnk_1').orderCount).toBe(0);
  });

  test('invalid input -> clear 400 messages per field', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await seedCatalog(db, 'v1');

    const noName = await call(db, orderBody({ name: '' }));
    expect(noName.statusCode).toBe(400);
    expect(noName.body.error.field).toBe('name');

    const badMobile = await call(db, orderBody({ mobile: '12345' }));
    expect(badMobile.statusCode).toBe(400);
    expect(badMobile.body.error.field).toBe('mobile');
    expect(badMobile.body.error.message).toContain('10-digit');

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

  test('expired link -> 410 and no order written', async () => {
    const db = new FakeFirestore();
    await seedLink(db, { expired: true });
    await seedCatalog(db, 'v1');
    const res = await call(db, orderBody());
    expect(res.statusCode).toBe(410);
    expect(res.body.error.code).toBe('link-expired');
    expect([...db.docs.keys()].some((k) => k.startsWith('vendors/v1/inboundOrders/'))).toBe(false);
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
