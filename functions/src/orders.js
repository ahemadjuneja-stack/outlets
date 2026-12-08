'use strict';

// Inbound (customer) order submission business logic. Dependencies are
// injected ({db, now}) so everything is unit-testable with the
// in-memory fake Firestore.

const tokens = require('./tokens');
const validate = require('./validate');
const { computeTotals } = require('./totals');
const rateLimit = require('./rate-limit');

const LIMITS_SUBMIT_PER_IP = 8; // orders per 10 minutes per IP
const LIMITS_SUBMIT_PER_TOKEN = 20; // orders per 10 minutes per link
const LIMITS_CATALOG_PER_IP = 60; // catalog reads per 10 minutes per IP

/// Customer tokens look like "<shop-slug>-<32 hex chars>" (lowercase
/// ASCII + digits + hyphen, <= 120 chars). Anything else is 404 before
/// any Firestore read.
const TOKEN_RE = /^[A-Za-z0-9-]{8,120}$/;

/// Applies a rate limit counter (fire-and-forget persistence is done by
/// the caller through the returned next state). Returns true when the
/// request is allowed, false when over the limit.
async function checkRateLimit(db, kind, rawKey, now, max) {
  const key = tokens.rateLimitKey(`${kind}:${rawKey}`);
  const ref = db.doc(`shareRateLimits/${key}`);
  let snapData = null;
  try {
    const snap = await ref.get();
    snapData = snap.exists ? snap.data() : null;
  } catch (_) {
    snapData = null; // a broken counter must never take down the API
  }
  const decision = rateLimit.decide(snapData, now, max);
  if (decision.allowed) {
    try {
      await ref.set(decision.next);
    } catch (_) { /* best effort */ }
  }
  return decision.allowed;
}

async function rateLimitError(kind) {
  const err = new Error(
    kind === 'catalog'
      ? 'Too many requests. Please wait a few minutes and reload.'
      : 'Too many orders from this connection. Please wait a few minutes.',
  );
  err.httpStatus = 429;
  err.code = 'rate-limited';
  return err;
}

/// Catalog read for a token. Enforces the rate limit, resolves the
/// link and builds the public catalog. Throws coded errors for
/// 404 / 410 / 429 (the HTTP wrapper maps them to responses).
async function getCatalogForToken({ db, bucketName, token, ip, now }) {
  if (!(await checkRateLimit(db, 'catalog', ip, now, LIMITS_CATALOG_PER_IP))) {
    throw await rateLimitError('catalog');
  }
  if (!token || !TOKEN_RE.test(String(token))) {
    const err = new Error('Link not found.');
    err.httpStatus = 404;
    err.code = 'not-found';
    throw err;
  }
  const link = await require('./share').findLinkByToken(db, String(token));
  if (!link) {
    const err = new Error('Link not found.');
    err.httpStatus = 404;
    err.code = 'not-found';
    throw err;
  }
  const state = require('./share').linkState(link.data, now);
  if (state !== 'active') {
    throw require('./share').linkError(state);
  }
  return require('./share').buildCatalog({ db, bucketName, uid: link.uid, link });
}

/// Customer checkout submission. Idempotent via the client-generated
/// idempotency key. Writes
/// vendors/{uid}/inboundOrders/{id} with status 'new' inside ONE
/// transaction that also re-checks the link state and increments
/// orderCount.
async function submitCustomerOrder({ db, token, body, ip, now }) {
  // Honeypot: a hidden field real browsers never fill. Bots get a
  // silent success so they do not learn anything from the response.
  const honeypot = body && typeof body.website === 'string' ? body.website.trim() : '';
  if (honeypot !== '') {
    return { honeypot: true, orderNumber: null };
  }

  if (!(await checkRateLimit(db, 'submit-ip', ip, now, LIMITS_SUBMIT_PER_IP))) {
    throw await rateLimitError('order');
  }
  const tokenStr = String(token || '');
  if (!(await checkRateLimit(db, 'submit-token', tokenStr, now, LIMITS_SUBMIT_PER_TOKEN))) {
    throw await rateLimitError('order');
  }

  const checkout = validate.validateCheckout(body);
  if (!checkout.ok) {
    const err = new Error(checkout.message);
    err.httpStatus = 400;
    err.code = 'invalid';
    err.field = checkout.field;
    throw err;
  }
  const items = validate.validateItems(body && body.items);
  if (!items.ok) {
    const err = new Error(items.message);
    err.httpStatus = 400;
    err.code = 'invalid';
    err.field = items.field;
    throw err;
  }
  const idem = validate.validateIdempotencyKey(body && body.idempotencyKey);
  if (!idem.ok) {
    const err = new Error(idem.message);
    err.httpStatus = 400;
    err.code = 'invalid';
    err.field = idem.field;
    throw err;
  }

  // Resolve the link and run both rate-limit counters IN PARALLEL (the
  // old code awaited them one by one - two extra round trips of latency
  // on every order placement).
  const share = require('./share');
  const tokenOk = TOKEN_RE.test(tokenStr);
  const [ipAllowed, tokenAllowed, link] = await Promise.all([
    checkRateLimit(db, 'submit-ip', ip, now, LIMITS_SUBMIT_PER_IP),
    checkRateLimit(db, 'submit-token', tokenStr, now, LIMITS_SUBMIT_PER_TOKEN),
    (async () => {
      if (!tokenOk) return null;
      return share.findLinkByToken(db, tokenStr);
    })(),
  ]);
  if (!ipAllowed) throw await rateLimitError('order');
  if (!tokenAllowed) throw await rateLimitError('order');
  if (!tokenOk) {
    const err = new Error('Link not found.');
    err.httpStatus = 404;
    err.code = 'not-found';
    throw err;
  }
  if (!link) {
    const err = new Error('Link not found.');
    err.httpStatus = 404;
    err.code = 'not-found';
    throw err;
  }
  const state = share.linkState(link.data, now);
  if (state !== 'active') {
    throw share.linkError(state);
  }

  // Server-side rates: read the vendor's OWN product documents, and the
  // idempotent-replay check IN THE SAME parallel batch (the transaction
  // below still re-checks the duplicate, this read only lets the replay
  // answer with the ORIGINAL order number).
  const inboundRef = db.doc(`vendors/${link.uid}/inboundOrders/${
    tokens.inboundDocId(link.linkId, idem.value)
  }`);
  const [productSnaps, existing] = await Promise.all([
    Promise.all(
      items.value.map((it) => db.doc(`vendors/${link.uid}/products/${it.productId}`).get()),
    ),
    inboundRef.get(),
  ]);
  const productsById = new Map();
  for (const s of productSnaps) {
    if (s.exists) productsById.set(s.id, s.data());
  }
  const totals = computeTotals(items.value, productsById);
  if (!totals.ok) {
    const err = new Error(totals.message);
    err.httpStatus = 400;
    err.code = 'invalid';
    err.field = 'items';
    throw err;
  }
  if (existing.exists) {
    // Idempotent replay: return the SAME order number, no new order.
    return { orderNumber: existing.data().orderNumber };
  }

  const orderNumber = tokens.inboundOrderNumber(new Date(now));
  const orderDoc = {
    orderNumber,
    customerName: checkout.value.name,
    shopName: checkout.value.shop,
    city: checkout.value.city,
    address: checkout.value.address,
    mobile: checkout.value.mobile,
    note: checkout.value.note,
    status: 'new',
    total: totals.total,
    itemsCount: totals.itemsCount,
    createdAt: now,
    linkId: link.linkId,
    items: totals.lines,
  };

  const linkRef = db.doc(`vendors/${link.uid}/shareLink/${link.linkId}`);

  await db.runTransaction(async (tx) => {
    const linkSnap = await tx.get(linkRef);
    if (!linkSnap.exists) {
      const err = new Error('Link not found.');
      err.httpStatus = 404;
      err.code = 'not-found';
      throw err;
    }
    const s = share.linkState(linkSnap.data(), now);
    if (s !== 'active') {
      throw share.linkError(s);
    }
    const dup = await tx.get(inboundRef);
    if (dup.exists) return; // another submit with the same key won
    tx.set(inboundRef, orderDoc);
    tx.update(linkRef, { orderCount: (linkSnap.data().orderCount || 0) + 1 });
  });

  return { orderNumber };
}

module.exports = {
  LIMITS_SUBMIT_PER_IP,
  LIMITS_SUBMIT_PER_TOKEN,
  LIMITS_CATALOG_PER_IP,
  getCatalogForToken,
  submitCustomerOrder,
};
