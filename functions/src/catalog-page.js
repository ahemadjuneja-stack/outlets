'use strict';

// catalogPage - dynamic HTML serving for /c/<token> links.
//
// WHY: WhatsApp and other chat apps render a link preview from the
// Open Graph tags in the page HTML. The catalog is a static SPA whose
// tags cannot vary per vendor, so Hosting rewrites /c/** to THIS
// function, which returns the very same SPA shell with per-vendor OG
// tags injected:
//   og:title       -> the vendor's business name
//   og:description -> professional invite copy
//   og:image       -> the vendor's first category photo (public Storage
//                     thumbnail published with the link)
// The page itself has NO login and NO popups - a human gets the exact
// same catalog app; only the <head> gains meta tags.
//
// The shell is fetched ONCE from the project's own Hosting domain and
// cached in memory (60s) - a single source of truth, no template
// duplication that could drift from customer-web/index.html.

const tokens = require('./tokens');

const SHELL_CACHE_MS = 60 * 1000;
let _shellCache = { html: null, at: 0 };

/// Test hook: the in-memory shell cache would leak between unit tests.
function resetShellCacheForTest() {
  _shellCache = { html: null, at: 0 };
}

function ogMetaTags(og) {
  return [
    `<meta property="og:title" content="${esc(og.title)}">`,
    `<meta property="og:description" content="${esc(og.description)}">`,
    `<meta property="og:type" content="website">`,
    `<meta property="og:url" content="${esc(og.url)}">`,
    og.image ? `<meta property="og:image" content="${esc(og.image)}">` : '',
    `<meta name="twitter:card" content="summary_large_image">`,
    `<meta name="twitter:title" content="${esc(og.title)}">`,
    `<meta name="twitter:description" content="${esc(og.description)}">`,
    og.image ? `<meta name="twitter:image" content="${esc(og.image)}">` : '',
  ].filter(Boolean).join('\n  ');
}

function esc(s) {
  return String(s || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

/// Injects the OG tags into the SPA shell: the tags go right before
/// </head> (after the static defaults, so the dynamic values win).
function inject(html, og) {
  const tags = ogMetaTags(og);
  if (html.includes('</head>')) {
    return html.replace('</head>', `  ${tags}\n</head>`);
  }
  return html;
}

/// Minimal fallback page when the Hosting shell cannot be fetched:
/// still carries the OG tags (the preview matters more than the shell),
/// and immediately routes the human into the static SPA.
function fallbackShell(og) {
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>${esc(og.title)}</title>
  ${ogMetaTags(og)}
  <meta http-equiv="refresh" content="0;url=${esc(og.fallbackUrl)}">
</head>
<body>
  <p style="font-family:sans-serif;padding:24px">Opening the catalog&hellip;</p>
</body>
</html>`;
}

async function fetchShell(hostingBase) {
  const nowMs = Date.now();
  if (_shellCache.html && nowMs - _shellCache.at < SHELL_CACHE_MS) {
    return _shellCache.html;
  }
  const res = await fetch(`${hostingBase}/index.html`, { redirect: 'follow' });
  if (!res.ok) throw new Error(`shell fetch ${res.status}`);
  const html = await res.text();
  _shellCache = { html, at: nowMs };
  return html;
}

/// Resolves the OG data for a token. Everything is best-effort: any
/// failure falls back to the generic OUTLET branding - a broken lookup
/// must never stop the PAGE itself from loading.
async function resolveOg({ db, bucketName, token, pageUrl, hostingBase }) {
  const generic = {
    title: 'Catalog - OUTLET',
    description: 'Browse our full catalog and place your order online. No login needed.',
    image: null,
    url: pageUrl,
    fallbackUrl: `${hostingBase}/index.html#/c/${encodeURIComponent(token)}`,
  };
  if (!token) return generic;
  try {
    const hash = tokens.hashToken(token);
    const idx = await db.doc(`shareTokens/${hash}`).get();
    if (!idx.exists) return generic;
    const uid = idx.data().uid;
    const link = await db.doc(`vendors/${uid}/shareLink/main`).get();
    if (!link.exists || link.data().tokenHash !== hash || link.data().revokedAt != null) {
      return generic;
    }
    const account = await db.doc(`vendors/${uid}/account/main`).get();
    const name = account.exists ? String(account.data().name || '') : '';
    const city = account.exists ? String(account.data().city || '') : '';
    const title = name || 'Catalog - OUTLET';
    const description = city
      ? `${title}, ${city} - browse our full catalog and place your order online. No login needed.`
      : `${title} - browse our full catalog and place your order online. No login needed.`;
    let image = null;
    try {
      const cats = await db.collection(`vendors/${uid}/categories`)
        .where('deleted', '==', false).limit(5).get();
      for (const d of cats.docs || []) {
        if (d.data().photoBase64) {
          const objectPath = encodeURIComponent(
            `share/${link.data().salt}/cat_${d.id}.jpg`);
          image = `https://firebasestorage.googleapis.com/v0/b/${bucketName}/o/${objectPath}?alt=media`;
          break;
        }
      }
    } catch (_) { /* og:image is optional */ }
    return { title, description, image, url: pageUrl, fallbackUrl: pageUrl };
  } catch (_) {
    return generic;
  }
}

/// Token from a /c/<token> request path.
function tokenFromPath(pathname) {
  const m = String(pathname || '').match(/\/c\/([A-Za-z0-9-]+)/);
  return m ? m[1] : '';
}

function makeCatalogPageHandler({ db, bucketName, hostingBase }) {
  return async (req, res) => {
    try {
      const token = tokenFromPath(req.url || req.path || '');
      const pageUrl = `${hostingBase}${req.url || '/'}`;
      const og = await resolveOg({ db, bucketName, token, pageUrl, hostingBase });
      let html;
      try {
        html = inject(await fetchShell(hostingBase), og);
      } catch (_) {
        html = fallbackShell(og);
      }
      res.statusCode = 200;
      res.setHeader('Content-Type', 'text/html; charset=utf-8');
      res.setHeader('Cache-Control', 'public, max-age=300');
      return res.end(html);
    } catch (_) {
      res.statusCode = 200;
      res.setHeader('Content-Type', 'text/html; charset=utf-8');
      return res.end(fallbackShell({
        title: 'Catalog - OUTLET',
        description: 'Browse our catalog and place your order online.',
        image: null,
        url: hostingBase,
        fallbackUrl: hostingBase,
      }));
    }
  };
}

module.exports = {
  makeCatalogPageHandler,
  inject,
  ogMetaTags,
  tokenFromPath,
  resolveOg,
  fallbackShell,
  resetShellCacheForTest,
};
