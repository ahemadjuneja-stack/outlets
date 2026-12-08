'use strict';

// Tests for the same-origin /api/photo thumbnail proxy (the fix for
// blank/black thumbnails on the customer web catalog). The proxy
// streams share/{salt}/{file} objects through the SAME Admin-SDK
// bucket object that published them - strict input validation, clean
// 404s, cacheable responses.

const { FakeBucket } = require('./helpers/fake-firestore');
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

function seedBucket() {
  const bucket = new FakeBucket('my-bucket');
  bucket.files.set('share/'.concat('a'.repeat(32), '/cat_c1.jpg'), Buffer.from('jpeg-bytes-cat'));
  bucket.files.set('share/'.concat('a'.repeat(32), '/prod_p9.jpg'), Buffer.from('jpeg-bytes-prod'));
  return bucket;
}

const SALT = 'a'.repeat(32);

describe('catalogPhoto proxy', () => {
  const handler = (bucket) => photo.makeCatalogPhotoHandler({ bucket });

  test('streams a published photo with image/jpeg + cache headers', async () => {
    const res = makeRes();
    await handler(seedBucket())({
      method: 'GET', query: { s: SALT, f: 'cat_c1.jpg' }, headers: {},
    }, res);
    expect(res.statusCode).toBe(200);
    expect(res.headers['Content-Type']).toBe('image/jpeg');
    expect(res.headers['Cache-Control']).toContain('public');
    expect(res.text).toBe('jpeg-bytes-cat');
    expect(res.ended).toBe(true);
  });

  test('a photo deleted by a revoke -> clean 404', async () => {
    const bucket = seedBucket();
    bucket.files.delete(`share/${SALT}/cat_c1.jpg`);
    const res = makeRes();
    await handler(bucket)({
      method: 'GET', query: { s: SALT, f: 'cat_c1.jpg' }, headers: {},
    }, res);
    expect(res.statusCode).toBe(404);
  });

  test('bad salt / bad file names -> 404 BEFORE any bucket read', async () => {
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
      await handler(bucket)({ method: 'GET', query: q, headers: {} }, res);
      expect(res.statusCode).toBe(404);
      expect(res.text).toBe('Not found');
    }
  });

  test('POST is rejected with 405 (GET only)', async () => {
    const res = makeRes();
    await handler(seedBucket())({
      method: 'POST', query: { s: SALT, f: 'cat_c1.jpg' }, headers: {},
    }, res);
    expect(res.statusCode).toBe(405);
  });

  test('OPTIONS preflight -> 204', async () => {
    const res = makeRes();
    await handler(seedBucket())({ method: 'OPTIONS', headers: {} }, res);
    expect(res.statusCode).toBe(204);
  });
});
