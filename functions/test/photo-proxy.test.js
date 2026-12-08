'use strict';

// Tests for the same-origin /api/photo thumbnail proxy (the fix for
// blank/black thumbnails on the customer web catalog). v3 serving
// paths: the published Storage object first, then a Firestore fallback
// (the vendor's own photoBase64, guarded by the salt index + the ACTIVE
// link state) - strict input validation, clean 404s, cacheable
// responses.

const { FakeBucket, FakeFirestore } = require('./helpers/fake-firestore');
const photo = require('../src/photo');

function makeRes() {
  const res = {
    statusCode: 200,
    headers: {},
    text: '',
    ended: false,
    setHeader(k, v) { this.headers[k] = v; },
    write(c) { this.text += c.toString(); },
    end(c) {
      if (c) this.text += c.toString();
      this.ended = true;
    },
  };
  return res;
}

const SALT = 'a'.repeat(32);

function seedBucket() {
  const bucket = new FakeBucket('my-bucket');
  bucket.files.set('share/'.concat(SALT, '/cat_c1.jpg'), Buffer.from('jpeg-bytes-cat'));
  bucket.files.set('share/'.concat(SALT, '/prod_p9.jpg'), Buffer.from('jpeg-bytes-prod'));
  return bucket;
}

const B64 = Buffer.from('fallback-jpeg-bytes').toString('base64');

/// Seeds a vendor with an ACTIVE link whose salt is SALT and a product
/// doc carrying a photoBase64 - the Firestore fallback's source.
async function seedDb({ revoked = false, wrongSalt = false, withProduct = true } = {}) {
  const db = new FakeFirestore();
  await db.doc('shareSalts/'.concat(SALT)).set({ uid: 'v1', createdAt: 1 });
  await db.doc('vendors/v1/shareLink/main').set({
    slug: 'outlets',
    token: 'outlets-abc12345',
    tokenHash: 'hash',
    salt: wrongSalt ? 'b'.repeat(32) : SALT,
    createdAt: 1,
    revokedAt: revoked ? 2 : null,
    storageCleanedAt: null,
  });
  if (withProduct) {
    await db.doc('vendors/v1/products/p1').set({ name: 'Tee', photoBase64: B64, deleted: false });
    await db.doc('vendors/v1/categories/c1').set({ name: 'Tees', photoBase64: B64, deleted: false });
    await db.doc('vendors/v1/subcategories/s1').set({ name: 'Round', photoBase64: null, deleted: false });
  }
  return db;
}

describe('catalogPhoto proxy', () => {
  const handler = (bucket, db) => photo.makeCatalogPhotoHandler({ bucket, db });

  test('streams a published photo with image/jpeg + cache headers', async () => {
    const res = makeRes();
    const bucket = seedBucket();
    await handler(bucket, await seedDb())({
      method: 'GET', query: { s: SALT, f: 'cat_c1.jpg' }, headers: {},
    }, res);
    expect(res.statusCode).toBe(200);
    expect(res.headers['Content-Type']).toBe('image/jpeg');
    expect(res.headers['Cache-Control']).toContain('public');
    expect(res.text).toBe('jpeg-bytes-cat');
    expect(res.ended).toBe(true);
  });

  test('Firestore FALLBACK serves the vendor photoBase64 when no Storage file exists', async () => {
    // A freshly created v3 link uploads NOTHING - the photos still
    // render through the fallback.
    const res = makeRes();
    const bucket = new FakeBucket('my-bucket');
    await handler(bucket, await seedDb())({
      method: 'GET', query: { s: SALT, f: 'prod_p1.jpg' }, headers: {},
    }, res);
    expect(res.statusCode).toBe(200);
    expect(res.headers['Content-Type']).toBe('image/jpeg');
    expect(res.text).toBe('fallback-jpeg-bytes');
  });

  test('fallback also covers categories; docs without photoBase64 404', async () => {
    const bucket = new FakeBucket('my-bucket');
    const db = await seedDb();
    const okRes = makeRes();
    await handler(bucket, db)({
      method: 'GET', query: { s: SALT, f: 'cat_c1.jpg' }, headers: {},
    }, okRes);
    expect(okRes.statusCode).toBe(200);
    expect(okRes.text).toBe('fallback-jpeg-bytes');

    // The subcategory has no photo -> clean 404 (the web page shows its
    // own placeholder).
    const res = makeRes();
    await handler(bucket, db)({
      method: 'GET', query: { s: SALT, f: 'sub_s1.jpg' }, headers: {},
    }, res);
    expect(res.statusCode).toBe(404);
  });

  test('a REVOKED link loses its photos (fallback refuses revoked links)', async () => {
    const res = makeRes();
    const bucket = new FakeBucket('my-bucket');
    await handler(new FakeBucket('b'), await seedDb({ revoked: true }))({
      method: 'GET', query: { s: SALT, f: 'prod_p1.jpg' }, headers: {},
    }, res);
    expect(res.statusCode).toBe(404);
  });

  test('a salt that does not match the link doc is refused', async () => {
    const res = makeRes();
    await handler(new FakeBucket('b'), await seedDb({ wrongSalt: true }))({
      method: 'GET', query: { s: SALT, f: 'prod_p1.jpg' }, headers: {},
    }, res);
    expect(res.statusCode).toBe(404);
  });

  test('unknown salt / missing product doc -> 404', async () => {
    const bucket = new FakeBucket('my-bucket');
    const db = await seedDb();

    const unknownSalt = makeRes();
    await handler(bucket, db)({
      method: 'GET', query: { s: 'f'.repeat(32), f: 'prod_p1.jpg' }, headers: {},
    }, unknownSalt);
    expect(unknownSalt.statusCode).toBe(404);

    const missingDoc = makeRes();
    await handler(bucket, db)({
      method: 'GET', query: { s: SALT, f: 'prod_missing.jpg' }, headers: {},
    }, missingDoc);
    expect(missingDoc.statusCode).toBe(404);
  });

  test('a photo deleted by a revoke -> clean 404 (no db fallback for it)', async () => {
    const bucket = seedBucket();
    const db = new FakeFirestore(); // no shareSalts entry at all
    bucket.files.delete(`share/${SALT}/cat_c1.jpg`);
    const res = makeRes();
    await handler(bucket, db)({
      method: 'GET', query: { s: SALT, f: 'cat_c1.jpg' }, headers: {},
    }, res);
    expect(res.statusCode).toBe(404);
  });

  test('bad salt / bad file names -> 404 BEFORE any bucket/db read', async () => {
    const bucket = seedBucket();
    for (const q of [
      { s: '', f: 'cat_c1.jpg' },
      { s: 'short', f: 'cat_c1.jpg' },
      { s: '../etc', f: 'cat_c1.jpg' },
      { s: SALT, f: '' },
      { s: SALT, f: 'cat_c1.png' },
      { s: SALT, f: 'evil_../../x.jpg' },
      { s: SALT, f: 'other_c1.jpg' },
      { s: SALT, f: 'cat_c1.jpg/extra' },
    ]) {
      const res = makeRes();
      await handler(bucket, await seedDb())({ method: 'GET', query: q, headers: {} }, res);
      expect(res.statusCode).toBe(404);
      expect(res.text).toBe('Not found');
    }
  });

  test('POST is rejected with 405 (GET only)', async () => {
    const res = makeRes();
    await handler(seedBucket(), await seedDb())({
      method: 'POST', query: { s: SALT, f: 'cat_c1.jpg' }, headers: {},
    }, res);
    expect(res.statusCode).toBe(405);
  });

  test('OPTIONS preflight -> 204', async () => {
    const res = makeRes();
    await handler(seedBucket(), await seedDb())({ method: 'OPTIONS', headers: {} }, res);
    expect(res.statusCode).toBe(204);
  });
});
