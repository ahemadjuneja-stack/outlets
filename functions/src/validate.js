'use strict';

// Pure validation for the customer checkout form and cart lines.
// Mirrors the field limits enforced by firestore.rules so an accepted
// order can always be imported into the vendor app without truncation.
//
// FAST CHECKOUT (v3): the web form shows ONLY City + Shop name by
// default; everything else lives in an optional "More" section. So:
//   - name   -> optional; falls back to the shop name (the vendor can
//              still identify the customer, orders never lack a name)
//   - mobile -> optional; when given it must be 10 digits
//   - address-> optional free text
//   - shop / city stay REQUIRED.

const LIMITS = Object.freeze({
  name: 120,
  shop: 120,
  city: 80,
  address: 200,
  mobile: 20,
  note: 500,
  productId: 64,
  size: 80,
  variant: 80,
  idempotencyKey: 100,
  maxLines: 50,
  maxQty: 999,
});

/// 10-digit Indian mobile number (the web form asks for exactly this).
const MOBILE_RE = /^\d{10}$/;

function str(v) {
  return typeof v === 'string' ? v.trim() : '';
}

function fail(field, message) {
  return { ok: false, field, message };
}

/// Validates the checkout form: { name, shop, city, address, mobile,
/// note }. shop / city are required; name is optional (falls back to
/// the shop name); address is optional free text; mobile is optional
/// but MUST be exactly 10 digits when given; note is optional. Returns
/// {ok:true, value} with trimmed, length-safe values.
function validateCheckout(body) {
  const b = body || {};
  const shop = str(b.shop);
  const city = str(b.city);
  const name = str(b.name) || shop; // optional -> default to the shop
  const address = str(b.address);
  const mobile = str(b.mobile);
  const note = str(b.note);

  if (!shop) return fail('shop', 'Please enter your shop name.');
  if (shop.length > LIMITS.shop) return fail('shop', 'Shop name is too long.');
  if (!city) return fail('city', 'Please enter your city.');
  if (city.length > LIMITS.city) return fail('city', 'City name is too long.');
  if (name.length > LIMITS.name) return fail('name', 'Name is too long.');
  if (address.length > LIMITS.address) {
    return fail('address', 'Address is too long.');
  }
  if (mobile !== '' && !MOBILE_RE.test(mobile)) {
    return fail('mobile', 'Please enter a valid 10-digit mobile number.');
  }
  if (note.length > LIMITS.note) return fail('note', 'Note is too long.');

  return {
    ok: true,
    value: { name, shop, city, address, mobile, note },
  };
}

/// Validates and NORMALIZES the cart lines:
/// - 1..50 lines, qty an integer 1..999
/// - productId/size/variant length-capped strings
/// - identical lines (same product + size + variant) are MERGED so the
///   stored order never carries duplicate line items.
/// Returns {ok:true, value:[{productId, size, variant, qty}]}.
function validateItems(rawItems) {
  if (!Array.isArray(rawItems) || rawItems.length === 0) {
    return fail('items', 'Your cart is empty.');
  }
  if (rawItems.length > LIMITS.maxLines) {
    return fail('items', `An order can have at most ${LIMITS.maxLines} lines.`);
  }

  const merged = new Map();
  for (const line of rawItems) {
    const l = line || {};
    const productId = str(l.productId);
    if (!productId) return fail('items', 'A cart line is missing its product.');
    if (productId.length > LIMITS.productId) {
      return fail('items', 'Invalid product in the cart.');
    }
    const size = str(l.size);
    if (size.length > LIMITS.size) return fail('items', 'Size is too long.');
    const variant = str(l.variant);
    if (variant.length > LIMITS.variant) {
      return fail('items', 'Variant is too long.');
    }
    const qty = l.qty;
    if (!Number.isInteger(qty) || qty < 1 || qty > LIMITS.maxQty) {
      return fail('items', 'Quantity must be a whole number between 1 and 999.');
    }
    const key = `${productId}\u0000${size}\u0000${variant}`;
    const existing = merged.get(key);
    if (existing) {
      existing.qty += qty;
    } else {
      merged.set(key, { productId, size, variant, qty });
    }
  }

  const items = [...merged.values()];
  for (const it of items) {
    if (it.qty > LIMITS.maxQty) {
      return fail('items', `Quantity per line can be at most ${LIMITS.maxQty}.`);
    }
  }
  return { ok: true, value: items };
}

/// The idempotency key is REQUIRED: the web client generates one
/// (crypto.randomUUID) per checkout draft and sends it on every submit,
/// so a double tap can never create two orders.
function validateIdempotencyKey(raw) {
  const key = str(raw);
  if (!key) return fail('idempotencyKey', 'Please reload the page and try again.');
  if (key.length > LIMITS.idempotencyKey) {
    return fail('idempotencyKey', 'Please reload the page and try again.');
  }
  return { ok: true, value: key };
}

module.exports = { LIMITS, MOBILE_RE, validateCheckout, validateItems, validateIdempotencyKey };
