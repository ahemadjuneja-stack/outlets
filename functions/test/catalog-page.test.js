'use strict';

// Tests for the /c/<token> page serving (Open Graph injection) - the
// WhatsApp preview. Branding is consistently OUTLET (never the shop
// name): og:title = "Catalog - OUTLET", og:image = the first category
// photo via the same-origin /api/photo proxy. The PAGE itself is the
// same SPA shell; only the <head> gains meta tags. Everything is
// best-effort: a broken lookup degrades to the generic OUTLET
// branding, never an error page.

const { FakeFirestore } = require('./helpers/fake-firestore');
const catalogPage = require('../src/catalog-page');
const tokens = require('../src/tokens');

const TOKEN = `outlets-${'a1'.repeat(16)}`;
const SHELL = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <title>Outlet Catalog</title>
</head>
<body>
  <div id="app"></div>
</body>
</html>`;

function makeRes() {
  const res = {
    statusCode: 200,
    headers: {},
    body: null,
    text: null,
    setHeader(k, v) { this.headers[k] = v; },
    end(b) {
      if (typeof b === 'string') this.text = b;
      else if (b) this.text = b.toString();
    },
  };
  return res;
}

async function seedActiveVendor(db, {
  name = 'Beauty Store',
  city = 'Rajkot',
  revoked = false,
  withPhoto = true,
} = {}) {
  await db.doc(`shareTokens/${tokens.hashToken(TOKEN)}`).set({ uid: 'v1', createdAt: 1 });
  await db.doc('vendors/v1/shareLink/main').set({
    slug: 'outlets', token: TOKEN,
    tokenHash: tokens.hashToken(TOKEN), salt: 'salt1',
    createdAt: 1, revokedAt: revoked ? 2 : null, orderCount: 0,
  });
  await db.doc('vendors/v1/account/main').set({ name, city });
  if (withPhoto) {
    await db.doc('vendors/v1/categories/c1')
      .set({ name: 'Cosmetic', photoBase64: 'aGVsbG8=', deleted: false });
  }
}

describe('catalogPage (Open Graph injection)', () => {
  test('OUTLET branding: og:title is "Catalog - OUTLET", never the shop name', async () => {
    const db = new FakeFirestore();
    await seedActiveVendor(db, {});

    const og = await catalogPage.resolveOg({
      db, bucketName: 'b', token: TOKEN,
      pageUrl: 'https://proj.web.app/c/TOKEN', hostingBase: 'https://proj.web.app',
    });
    expect(og.title).toBe('Catalog - OUTLET');
    expect(og.description).toBe(
      'Browse our full catalog and place your order online. No login needed.');
    // The shop name / city NEVER leaks into the preview.
    expect(JSON.stringify(og)).not.toContain('Beauty Store');
    expect(JSON.stringify(og)).not.toContain('Rajkot');
  });

  test('og:image is the first category photo through the same-origin proxy', async () => {
    const db = new FakeFirestore();
    await seedActiveVendor(db, {});

    const og = await catalogPage.resolveOg({
      db, bucketName: 'b', token: TOKEN,
      pageUrl: 'https://proj.web.app/c/TOKEN', hostingBase: 'https://proj.web.app',
    });
    expect(og.image).toBe('https://proj.web.app/api/photo?s=salt1&f=cat_c1.jpg');
  });

  test('unknown token -> generic OUTLET branding (page still loads)', async () => {
    const db = new FakeFirestore();
    const og = await catalogPage.resolveOg({
      db, bucketName: 'b', token: 'nobody-knows-this-token-0000',
      pageUrl: 'https://proj.web.app/c/x', hostingBase: 'https://proj.web.app',
    });
    expect(og.title).toBe('Catalog - OUTLET');
    expect(og.image).toBeNull();
  });

  test('a revoked link falls back to generic branding', async () => {
    const db = new FakeFirestore();
    await seedActiveVendor(db, { revoked: true });
    const og = await catalogPage.resolveOg({
      db, bucketName: 'b', token: TOKEN,
      pageUrl: 'https://proj.web.app/c/TOKEN', hostingBase: 'https://proj.web.app',
    });
    expect(og.title).toBe('Catalog - OUTLET');
  });

  test('inject() puts the OG tags in <head> and HTML-escapes values', () => {
    const html = catalogPage.inject(SHELL, {
      title: 'Sharma & Sons <Best>',
      description: 'Browse & order',
      image: null,
      url: 'https://proj.web.app/c/x',
      fallbackUrl: 'https://proj.web.app',
    });
    expect(html).toContain('<meta property="og:title" content="Sharma &amp; Sons &lt;Best&gt;">');
    expect(html).toContain('og:description');
    expect(html).toContain('</head>');
    expect(html.indexOf('og:title')).toBeLessThan(html.indexOf('</head>'));
  });

  test('tokenFromPath parses slug tokens out of /c/<token>', () => {
    expect(catalogPage.tokenFromPath('/c/bansri-novelty-abc123')).toBe('bansri-novelty-abc123');
    expect(catalogPage.tokenFromPath('/c/')).toBe('');
    expect(catalogPage.tokenFromPath('/')).toBe('');
  });

  test('the full handler responds 200 text/html and injects tags into the shell', async () => {
    const db = new FakeFirestore();
    await seedActiveVendor(db, {});
    catalogPage.resetShellCacheForTest();
    // Stub the shell fetch: no network in unit tests.
    const origFetch = global.fetch;
    global.fetch = async () => ({ ok: true, text: async () => SHELL });
    try {
      const handler = catalogPage.makeCatalogPageHandler({
        db, bucketName: 'b', hostingBase: 'https://proj.web.app',
      });
      const res = makeRes();
      await handler({ url: `/c/${TOKEN}`, headers: {} }, res);
      expect(res.statusCode).toBe(200);
      expect(res.headers['Content-Type']).toContain('text/html');
      expect(res.text).toContain('og:title" content="Catalog - OUTLET"');
      expect(res.text).toContain('og:image" content="https://proj.web.app/api/photo?s=salt1&amp;f=cat_c1.jpg"');
    } finally {
      global.fetch = origFetch;
    }
  });

  test('a shell fetch failure serves the OG-carrying fallback page', async () => {
    const db = new FakeFirestore();
    await seedActiveVendor(db, {});
    catalogPage.resetShellCacheForTest();
    const origFetch = global.fetch;
    global.fetch = async () => { throw new Error('down'); };
    try {
      const handler = catalogPage.makeCatalogPageHandler({
        db, bucketName: 'b', hostingBase: 'https://proj.web.app',
      });
      const res = makeRes();
      await handler({ url: `/c/${TOKEN}`, headers: {} }, res);
      expect(res.statusCode).toBe(200);
      expect(res.text).toContain('og:title" content="Catalog - OUTLET"');
      expect(res.text).toContain('http-equiv="refresh"');
    } finally {
      global.fetch = origFetch;
    }
  });
});
