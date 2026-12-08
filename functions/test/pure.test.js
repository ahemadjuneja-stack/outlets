'use strict';

// Unit tests for the pure helpers: tokens, validation, totals and the
// rate-limit window logic.

const {
  generateShareToken,
  hashToken,
  inboundDocId,
  inboundOrderNumber,
  rateLimitKey,
} = require('../src/tokens');
const {
  validateCheckout,
  validateItems,
  validateIdempotencyKey,
  MOBILE_RE,
} = require('../src/validate');
const { computeTotals } = require('../src/totals');
const { decide } = require('../src/rate-limit');

describe('tokens', () => {
  test('share token is 128-bit random hex (32 chars), unique per call', () => {
    const a = generateShareToken();
    const b = generateShareToken();
    expect(a).toMatch(/^[0-9a-f]{32}$/);
    expect(b).toMatch(/^[0-9a-f]{32}$/);
    expect(a).not.toBe(b);
  });

  test('hashToken is a SHA-256 hex digest and differs from the token', () => {
    const t = generateShareToken();
    const h = hashToken(t);
    expect(h).toMatch(/^[0-9a-f]{64}$/);
    expect(h).not.toBe(t);
    expect(hashToken(t)).toBe(h); // deterministic
    expect(hashToken('abc')).not.toBe(hashToken('abd'));
  });

  test('inboundDocId is deterministic per (linkId, idempotencyKey)', () => {
    const a = inboundDocId('lnk_1', 'idem-1');
    expect(a).toBe(inboundDocId('lnk_1', 'idem-1'));
    expect(a).not.toBe(inboundDocId('lnk_1', 'idem-2'));
    expect(a).not.toBe(inboundDocId('lnk_2', 'idem-1'));
    expect(a.startsWith('inb_')).toBe(true);
  });

  test('inboundOrderNumber shape: INB + 12 digits', () => {
    const n = inboundOrderNumber(new Date('2026-12-07T11:04:00Z'), 1234);
    expect(n).toBe('INB26120711041234');
  });

  test('rateLimitKey hashes the raw value (raw IP never stored)', () => {
    expect(rateLimitKey('1.2.3.4')).toMatch(/^[0-9a-f]{64}$/);
    expect(rateLimitKey('1.2.3.4')).not.toBe('1.2.3.4');
  });
});

describe('validateCheckout', () => {
  const ok = (v) => expect(validateCheckout(v).ok).toBe(true);

  test('accepts a complete valid form', () => {
    const r = validateCheckout({
      name: ' Ramesh ', shop: 'Novelty', city: 'Anjar',
      address: 'Main bazaar, shop 12',
      mobile: '9876543210', note: 'send in evening',
    });
    expect(r.ok).toBe(true);
    expect(r.value.name).toBe('Ramesh'); // trimmed
    expect(r.value.address).toBe('Main bazaar, shop 12');
    expect(r.value.mobile).toBe('9876543210');
  });

  test('FAST CHECKOUT: shop / city are the only REQUIRED fields', () => {
    // The web form's default: City + Shop name only - no name, no
    // mobile, no address, no note.
    const r = validateCheckout({ shop: ' Novelty ', city: 'Anjar' });
    expect(r.ok).toBe(true);
    expect(r.value.name).toBe('Novelty'); // name falls back to the shop
    expect(r.value.mobile).toBe('');
    expect(r.value.address).toBe('');
    expect(r.value.note).toBe('');
  });

  test('rejects missing shop / city', () => {
    const base = { shop: 'Novelty', city: 'Anjar' };
    for (const key of ['shop', 'city']) {
      const bad = { ...base, [key]: '   ' };
      const r = validateCheckout(bad);
      expect(r.ok).toBe(false);
      expect(r.field).toBe(key);
    }
  });

  test('mobile is optional but must be exactly 10 digits when given', () => {
    const base = { shop: 'S', city: 'C' };
    ok({ ...base, mobile: '' });
    ok({ ...base, mobile: '9876543210' });
    for (const bad of ['98765', '98765432101', 'abcdefghij', '98765432a0']) {
      expect(validateCheckout({ ...base, mobile: bad }).ok).toBe(false);
    }
    expect(MOBILE_RE.test('9876543210')).toBe(true);
  });

  test('over-length fields are rejected (not silently truncated)', () => {
    const base = { name: 'R', shop: 'S', city: 'C', mobile: '9876543210' };
    expect(validateCheckout({ ...base, note: 'x'.repeat(501) }).ok).toBe(false);
    expect(validateCheckout({ ...base, name: 'x'.repeat(121) }).ok).toBe(false);
    expect(validateCheckout({ ...base, address: 'x'.repeat(201) }).ok).toBe(false);
    const tooLongShop = validateCheckout({ shop: 'x'.repeat(121), city: 'C' });
    expect(tooLongShop.ok).toBe(false);
    expect(tooLongShop.field).toBe('shop');
  });
});

describe('validateItems', () => {
  test('empty cart is rejected', () => {
    const r = validateItems([]);
    expect(r.ok).toBe(false);
    expect(r.field).toBe('items');
  });

  test('more than 50 lines is rejected', () => {
    const lines = [];
    for (let i = 0; i < 51; i++) lines.push({ productId: `p${i}`, qty: 1 });
    expect(validateItems(lines).ok).toBe(false);
  });

  test('qty must be an integer between 1 and 999', () => {
    const line = { productId: 'p1' };
    for (const bad of [0, -1, 1.5, '3', 1000, null, undefined]) {
      expect(validateItems([{ ...line, qty: bad }]).ok).toBe(false);
    }
    expect(validateItems([{ ...line, qty: 1 }]).ok).toBe(true);
    expect(validateItems([{ ...line, qty: 999 }]).ok).toBe(true);
  });

  test('identical lines are merged', () => {
    const r = validateItems([
      { productId: 'p1', size: 'S', variant: 'A', qty: 2 },
      { productId: 'p1', size: 'S', variant: 'A', qty: 3 },
      { productId: 'p1', size: 'M', variant: 'A', qty: 1 },
    ]);
    expect(r.ok).toBe(true);
    expect(r.value.length).toBe(2);
    expect(r.value[0].qty).toBe(5);
  });

  test('merged qty above 999 is rejected', () => {
    const r = validateItems([
      { productId: 'p1', qty: 600 },
      { productId: 'p1', qty: 600 },
    ]);
    expect(r.ok).toBe(false);
  });
});

describe('validateIdempotencyKey', () => {
  test('missing or over-long keys are rejected', () => {
    expect(validateIdempotencyKey(undefined).ok).toBe(false);
    expect(validateIdempotencyKey('   ').ok).toBe(false);
    expect(validateIdempotencyKey('x'.repeat(101)).ok).toBe(false);
    expect(validateIdempotencyKey('uuid-123').ok).toBe(true);
  });
});

describe('computeTotals (server-side total)', () => {
  const products = new Map([
    ['p1', { name: 'Tee', rate: 120.5, variants: ['A', 'B'], sizes: [], stockOut: false, deleted: false }],
    ['p2', { name: 'Cap', rate: 60, variants: [], sizes: [], stockOut: false, deleted: false }],
    ['p3', { name: 'Old', rate: 10, variants: [], sizes: [], stockOut: false, deleted: true }],
    ['p4', { name: 'Gone', rate: 10, variants: [], sizes: [], stockOut: true, deleted: false }],
  ]);

  test('total comes from SERVER product rates, not client input', () => {
    // Client claims nothing - server computes from its own product map.
    const r = computeTotals([
      { productId: 'p1', variant: 'A', size: '', qty: 2 },
      { productId: 'p2', variant: '', size: '', qty: 3 },
    ], products);
    expect(r.ok).toBe(true);
    expect(r.total).toBeCloseTo(120.5 * 2 + 60 * 3);
    expect(r.itemsCount).toBe(2);
    expect(r.lines[0].name).toBe('Tee');
  });

  test('float dust is rounded to 2 decimals', () => {
    const r = computeTotals([
      { productId: 'p1', variant: 'A', size: '', qty: 3 },
    ], products);
    expect(r.total).toBeCloseTo(361.5);
  });

  test('deleted and out-of-stock products are rejected with a message', () => {
    for (const pid of ['p3', 'p4']) {
      const r = computeTotals([{ productId: pid, variant: '', size: '', qty: 1 }], products);
      expect(r.ok).toBe(false);
      expect(r.message).toMatch(/no longer available|out of stock/);
    }
  });

  test('unknown product is rejected', () => {
    const r = computeTotals([{ productId: 'nope', variant: '', size: '', qty: 1 }], products);
    expect(r.ok).toBe(false);
  });

  test('unknown variant of a product that uses variants is rejected', () => {
    const r = computeTotals([{ productId: 'p1', variant: 'Z', size: '', qty: 1 }], products);
    expect(r.ok).toBe(false);
    expect(r.message).toContain('unknown variant');
  });
});

describe('rate-limit window', () => {
  const windowMs = 10 * 60 * 1000;

  test('under the limit: counts up inside one window', () => {
    const now = 1000000;
    expect(decide({ count: 0, windowStart: now }, now + 1000, 3).allowed).toBe(true);
    expect(decide({ count: 2, windowStart: now }, now + 1000, 3).allowed).toBe(true);
    const d = decide({ count: 2, windowStart: now }, now + 1000, 3);
    expect(d.next.count).toBe(3);
  });

  test('at the limit: denied and the counter stops growing', () => {
    const now = 1000000;
    const d = decide({ count: 3, windowStart: now }, now + 1000, 3);
    expect(d.allowed).toBe(false);
    expect(d.next.count).toBe(3);
  });

  test('an expired window resets the counter', () => {
    const now = 1000000;
    const d = decide({ count: 3, windowStart: now }, now + windowMs + 1, 3);
    expect(d.allowed).toBe(true);
    expect(d.next.count).toBe(1);
    expect(d.next.windowStart).toBe(now + windowMs + 1);
  });

  test('a missing doc starts a fresh window', () => {
    const d = decide(null, 5, 3);
    expect(d.allowed).toBe(true);
    expect(d.next).toEqual({ count: 1, windowStart: 5 });
  });
});
