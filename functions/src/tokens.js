'use strict';

// Pure token / id helpers. No Firebase imports - fully unit-testable.

const crypto = require('crypto');

/// A share token is 128 bits of crypto-random data, hex-encoded
/// (32 characters). The RAW token only ever exists in the URL the
/// customer receives - Firestore stores only its SHA-256 hash.
function generateShareToken() {
  return crypto.randomBytes(16).toString('hex');
}

/// SHA-256 hex of a token. This is the ONLY value in the public
/// shareTokens index (and verified again in the vendor's shareLink doc)
/// - a database read can never leak working links.
function hashToken(token) {
  return crypto.createHash('sha256').update(String(token)).digest('hex');
}

/// Random per-link salt for the Storage thumbnail folder
/// (share/{salt}/...): the folder path is unguessable, so public-read
/// storage rules cannot be enumerated.
function generateSalt() {
  return crypto.randomBytes(16).toString('hex');
}

function generateLinkId() {
  return 'lnk_' + crypto.randomBytes(9).toString('hex');
}

/// Deterministic inbound order document id from (linkId, idempotency
/// key): a customer re-submitting with the same key maps to the SAME
/// document, which is what makes submitOrder idempotent.
function inboundDocId(linkId, idempotencyKey) {
  return 'inb_' + crypto
    .createHash('sha256')
    .update(`${String(linkId)}|${String(idempotencyKey)}`)
    .digest('hex')
    .slice(0, 32);
}

/// Rate-limit key: raw IPs are never stored, only their SHA-256 hash.
function rateLimitKey(raw) {
  return crypto.createHash('sha256').update(String(raw)).digest('hex');
}

/// INB order number, same shape as the app's ORD numbers:
/// INB + yyMMddHHmm + 4 random digits (UTC).
function inboundOrderNumber(date, randomFourDigits) {
  const d = date instanceof Date ? date : new Date(date);
  const p = (n) => String(n).padStart(2, '0');
  const stamp = `${String(d.getUTCFullYear()).slice(2)}${p(d.getUTCMonth() + 1)}` +
    `${p(d.getUTCDate())}${p(d.getUTCHours())}${p(d.getUTCMinutes())}`;
  const rand = randomFourDigits !== undefined
    ? randomFourDigits
    : Math.floor(Math.random() * 9000) + 1000;
  return `INB${stamp}${rand}`;
}

module.exports = {
  generateShareToken,
  hashToken,
  generateSalt,
  generateLinkId,
  inboundDocId,
  rateLimitKey,
  inboundOrderNumber,
};
